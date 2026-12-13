import base64
import os
import re
import sys
from pathlib import Path

from qtpy import QtCore, QtGui, QtWidgets


# The module directory is not on sys.path when this file is loaded through
# importlib (e.g. by tests), so it is added explicitly
sys.path.insert(0, str(Path(__file__).resolve().parent))
from wizard_backend import Backend


# Review list row styles: background color encodes the nature of the
# message — verified facts, warnings and notices — while the symbol
# column uses brighter shades of the same hues
REVIEW_CHECK = ("#d4edda", "#2e7d32", "✓")
REVIEW_WARNING = ("#fff3cd", "#e65100", "⚠")
REVIEW_INFO = ("#dbeafe", "#1565c0", "🛈")


class ReviewTextDelegate(QtWidgets.QStyledItemDelegate):
    """Paints word-wrapped text; QTableWidgetItem cannot wrap on its own."""

    def paint(self, painter, option, index):
        option = QtWidgets.QStyleOptionViewItem(option)
        self.initStyleOption(option, index)
        text = option.text
        option.text = ""
        painter.save()
        background = index.data(QtCore.Qt.ItemDataRole.BackgroundRole)
        if isinstance(background, QtGui.QBrush):
            painter.fillRect(option.rect, background)
        elif background is not None:
            painter.fillRect(option.rect, QtGui.QBrush(background))
        foreground = index.data(QtCore.Qt.ItemDataRole.ForegroundRole)
        painter.setPen(foreground if isinstance(foreground, QtGui.QColor) else option.palette.color(QtGui.QPalette.ColorRole.Text))
        rect = option.rect.adjusted(6, 2, -6, -2)
        painter.drawText(rect, QtCore.Qt.AlignmentFlag.AlignLeft | QtCore.Qt.AlignmentFlag.AlignVCenter | QtCore.Qt.TextFlag.TextWordWrap, text)
        painter.restore()


class Installer(QtWidgets.QWizard):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("System Installer")
        self.resize(700, 500)
        self.setOption(QtWidgets.QWizard.WizardOption.NoBackButtonOnLastPage)
        # Cancel is only offered before the commit page: from the
        # installation page on, the only exit is Finish
        self.setOption(QtWidgets.QWizard.WizardOption.NoCancelButtonOnLastPage)
        self.setButtonLayout([
            QtWidgets.QWizard.WizardButton.BackButton,
            QtWidgets.QWizard.WizardButton.Stretch,
            QtWidgets.QWizard.WizardButton.NextButton,
            QtWidgets.QWizard.WizardButton.CommitButton,
            QtWidgets.QWizard.WizardButton.FinishButton,
            QtWidgets.QWizard.WizardButton.CancelButton,
        ])
        self.running = False
        self.scan_process = None
        self.process = None

        target_page, layout = self.create_page("Installation target", "Select the device that will host the installed system.")
        self.targets = QtWidgets.QTreeWidget()
        self.targets.setHeaderLabels(["Target", "Size", "Type", "Description"])
        self.targets.setRootIsDecorated(False)
        self.targets.setSelectionMode(QtWidgets.QAbstractItemView.SelectionMode.SingleSelection)
        self.targets.itemSelectionChanged.connect(target_page.completeChanged.emit)
        self.targets.itemSelectionChanged.connect(self.invalidate_plan)
        target_page.isComplete = lambda: bool(self.targets.selectedItems())
        layout.addWidget(self.targets)
        self.scan_status = QtWidgets.QLabel("Looking for devices…")
        layout.addWidget(self.scan_status)
        refresh = QtWidgets.QPushButton("Refresh devices")
        refresh.clicked.connect(self.scan)
        layout.addWidget(refresh)

        _, layout = self.create_page("Boot configuration", "Choose how the installed system starts.")
        self.boot_mode = QtWidgets.QButtonGroup(self)
        self.boot = QtWidgets.QButtonGroup(self)
        boot_group = QtWidgets.QGroupBox("Bootloader")
        boot_layout = QtWidgets.QVBoxLayout(boot_group)
        boot_layout.setSpacing(12)
        self.boot_layout = boot_layout
        self.boot_manual = QtWidgets.QRadioButton("Configure boot mode manually")
        self.boot_manual.setEnabled(False)
        self.boot_manual.toggled.connect(self.manual_boot_toggled)
        self.boot_mode.addButton(self.boot_manual)
        boot_layout.addWidget(self.boot_manual)
        self.boot_advanced = QtWidgets.QWidget()
        self.boot_advanced_layout = QtWidgets.QVBoxLayout(self.boot_advanced)
        self.boot_advanced_layout.setContentsMargins(24, 0, 0, 0)
        self.boot_advanced_layout.setSpacing(12)
        self.boot_advanced.setVisible(False)
        boot_layout.addWidget(self.boot_advanced)
        boot_page = self.page(1)
        boot_page.isComplete = self.boot_page_complete
        self.boot_mode.buttonToggled.connect(lambda *_: boot_page.completeChanged.emit())
        self.boot_mode.buttonToggled.connect(lambda *_: self.invalidate_plan())
        self.boot.buttonToggled.connect(lambda *_: boot_page.completeChanged.emit())
        self.boot.buttonToggled.connect(lambda *_: self.invalidate_plan())
        layout.addWidget(boot_group)
        layout.addStretch()

        self.dryrun = os.environ.get("X_INSTALL_EXECUTION") == "dryrun"
        account_subtitle = "Create the main user of the installed system."
        if self.dryrun:
            account_subtitle += " Leave all fields empty to preview the installation with a placeholder account."
        self.account_page, layout = self.create_page("User account", account_subtitle)
        account_form = QtWidgets.QFormLayout()
        self.full_name = QtWidgets.QLineEdit()
        account_form.addRow("Full name", self.full_name)
        self.username = QtWidgets.QLineEdit()
        self.username.setMaxLength(32)
        account_form.addRow("Username", self.username)
        self.password = QtWidgets.QLineEdit()
        self.password.setEchoMode(QtWidgets.QLineEdit.EchoMode.Password)
        # The reveal controls let the user verify what was typed with the
        # current keyboard layout; the same layout is propagated to the
        # installed system, so what is visible here is what the greeter gets
        self.reveal_action = self.add_password_reveal(self.password)
        account_form.addRow("Password", self.password)
        self.password_confirm = QtWidgets.QLineEdit()
        self.password_confirm.setEchoMode(QtWidgets.QLineEdit.EchoMode.Password)
        self.reveal_confirm_action = self.add_password_reveal(self.password_confirm)
        account_form.addRow("Confirm password", self.password_confirm)
        layout.addLayout(account_form)
        layout.addStretch()
        # The suggested username keeps updating until the field is edited
        self.username_custom = False
        self.username.textEdited.connect(lambda *_: setattr(self, "username_custom", True))
        self.full_name.textChanged.connect(self.suggest_username)
        self.account_page.isComplete = self.account_page_complete
        for field in (self.full_name, self.username, self.password, self.password_confirm):
            field.textChanged.connect(lambda *_: self.account_page.completeChanged.emit())
            field.textChanged.connect(lambda *_: self.invalidate_plan())

        self.review_page, layout = self.create_page("Review installation", "Confirm the choices below before continuing.")
        self.review_warning = QtWidgets.QLabel()
        self.review_warning.setTextFormat(QtCore.Qt.TextFormat.PlainText)
        self.review_warning.setWordWrap(True)
        layout.addWidget(self.review_warning)
        # Two columns: a narrow one for the status symbol and one for the
        # message text; each row's background encodes the message nature
        self.review_list = QtWidgets.QTableWidget(0, 2)
        self.review_list.horizontalHeader().setVisible(False)
        self.review_list.verticalHeader().setVisible(False)
        self.review_list.setShowGrid(False)
        self.review_list.setColumnWidth(0, 30)
        self.review_list.horizontalHeader().setSectionResizeMode(1, QtWidgets.QHeaderView.ResizeMode.Stretch)
        self.review_list.setEditTriggers(QtWidgets.QAbstractItemView.EditTrigger.NoEditTriggers)
        self.review_list.setSelectionBehavior(QtWidgets.QAbstractItemView.SelectionBehavior.SelectRows)
        self.review_list.horizontalHeader().sectionResized.connect(self.relayout_review_rows)
        self.review_list.setItemDelegateForColumn(1, ReviewTextDelegate(self.review_list))
        layout.addWidget(self.review_list)
        layout.addStretch()
        self.review_page.setCommitPage(True)
        self.setButtonText(QtWidgets.QWizard.WizardButton.CommitButton, "Start installation")
        self.button(QtWidgets.QWizard.WizardButton.FinishButton).setIcon(
            self.style().standardIcon(QtWidgets.QStyle.StandardPixmap.SP_DialogApplyButton)
        )

        self.progress_page, layout = self.create_page("Installation", "Administrator authorization is required to continue.")
        self.status = QtWidgets.QLabel("Ready")
        self.status.setWordWrap(True)
        layout.addWidget(self.status)
        self.progress = QtWidgets.QProgressBar()
        layout.addWidget(self.progress)
        self.details_toggle = QtWidgets.QToolButton()
        self.details_toggle.setText("Show installation log")
        self.details_toggle.setCheckable(True)
        self.details_toggle.setToolButtonStyle(QtCore.Qt.ToolButtonStyle.ToolButtonTextBesideIcon)
        self.details_toggle.setArrowType(QtCore.Qt.ArrowType.RightArrow)
        layout.addWidget(self.details_toggle)
        self.details = QtWidgets.QPlainTextEdit()
        self.details.setReadOnly(True)
        self.details.setPlaceholderText("Command log")
        self.details.setVisible(False)
        self.details_toggle.toggled.connect(self.details.setVisible)
        self.details_toggle.toggled.connect(lambda expanded: self.details_toggle.setArrowType(QtCore.Qt.ArrowType.DownArrow if expanded else QtCore.Qt.ArrowType.RightArrow))
        self.details_toggle.toggled.connect(lambda expanded: self.details_toggle.setText("Hide installation log" if expanded else "Show installation log"))
        layout.addWidget(self.details)
        self.progress_page.isComplete = lambda: not self.running
        self.plan = None
        self.plan_generation = 0
        self.review_page.isComplete = lambda: self.plan is not None
        self.currentIdChanged.connect(self.enter_page)
        self.scan()
        self.boot_request = Backend(self, "boot", {})
        self.boot_request.message.connect(self.boot_options)
        self.boot_request.diagnostic.connect(self.log_text)
        self.boot_request.finished.connect(lambda ok: self.scan_status.setText("Boot discovery failed; see diagnostics.") if not ok else None)
        self.boot_request.start()

    def create_page(self, title, subtitle):
        page = QtWidgets.QWizardPage()
        page.setTitle(title)
        page.setSubTitle(subtitle)
        layout = QtWidgets.QVBoxLayout(page)
        self.addPage(page)
        return page, layout

    def scan(self):
        if self.scan_process and self.scan_process.process.state() != QtCore.QProcess.ProcessState.NotRunning:
            return
        self.targets.clear()
        self.scan_status.setText("Looking for devices…")
        self.scan_process = Backend(self, "partition", {})
        self.scan_process.message.connect(self.scanned)
        self.scan_process.diagnostic.connect(self.log_text)
        self.scan_process.finished.connect(lambda ok: self.scan_status.setText("Device discovery failed; see diagnostics.") if not ok else None)
        self.scan_process.start()

    def scanned(self, event):
        if event["type"] != "targets":
            return
        try:
            for device in event["targets"]:
                size = f"{int(device['size_bytes']) / (1024 ** 3):.1f} GiB"
                kind = device["kind"]
                symbol = {"disk": "🖴", "part": "◰"}.get(kind, "•")
                kind_label = {"disk": "Disk", "part": "Partition"}.get(kind, kind)
                filesystem = device.get("filesystem")
                type_label = "disk" if kind == "disk" else (filesystem or "") if kind == "part" else ""
                item = QtWidgets.QTreeWidgetItem([f"{symbol} {device['path']}", size, type_label, device["description"]])
                item.setData(0, QtCore.Qt.ItemDataRole.UserRole, device["path"])
                item.setToolTip(0, f"{kind_label} target: {device['path']}")
                self.targets.addTopLevelItem(item)
            self.targets.resizeColumnToContents(0)
            self.scan_status.setText("Select a disk (🖴) or an unmounted partition (◰)." if self.targets.topLevelItemCount() else "No eligible devices found.")
        except (ValueError, KeyError, TypeError) as error:
            self.scan_status.setText(f"Unable to read device information: {error}")

    def manual_boot_toggled(self, expanded):
        self.boot_advanced.setVisible(expanded)

    def boot_page_complete(self):
        if not hasattr(self, "boot_automatic"):
            return False
        return self.boot_automatic.isChecked() or (
            self.boot_manual.isChecked() and self.boot.checkedButton() is not None
        )

    def suggest_username(self, text):
        if not self.username_custom:
            self.username.setText(re.sub(r"[^a-z0-9_-]", "", text.lower().replace(" ", "")))

    def account_fields_empty(self):
        return not any((
            self.full_name.text(),
            self.username.text(),
            self.password.text(),
            self.password_confirm.text(),
        ))

    def account_page_complete(self):
        # Mirrors the backend validation in wizard@request.sh: a valid,
        # non-reserved username, a full name, and matching passwords.
        # A dry-run preview may skip the account entirely: the backend
        # substitutes a placeholder; partial input must be complete anyway
        if self.dryrun and self.account_fields_empty():
            return True
        username = self.username.text()
        return (
            bool(self.full_name.text().strip())
            and re.fullmatch(r"[a-z_][a-z0-9_-]{0,31}", username) is not None
            and username not in ("root", "liveuser", "plasma-setup", "nobody")
            and bool(self.password.text())
            and self.password.text() == self.password_confirm.text()
        )

    def add_password_reveal(self, field):
        # Theme icons are not guaranteed (minimal images, non-KDE
        # sessions): the action falls back to its text label when none
        # resolves
        action = QtGui.QAction("Show password", self)
        for icon_name in ("view-reveal", "view-visible", "visibility"):
            icon = QtGui.QIcon.fromTheme(icon_name)
            if not icon.isNull():
                action.setIcon(icon)
                break
        action.setCheckable(True)
        action.toggled.connect(lambda revealed: self.reveal_password(field, action, revealed))
        field.addAction(action, QtWidgets.QLineEdit.ActionPosition.TrailingPosition)
        return action

    def reveal_password(self, field, action, revealed):
        mode = QtWidgets.QLineEdit.EchoMode.Normal if revealed else QtWidgets.QLineEdit.EchoMode.Password
        field.setEchoMode(mode)
        action.setText("Hide password" if revealed else "Show password")

    def boot_options(self, event):
        if event["type"] != "boot":
            return
        firmware = "UEFI" if event["default"] == "UEFI" else "legacy BIOS"
        self.boot_manual.setEnabled(True)
        self.boot_automatic = QtWidgets.QRadioButton(f"Automatic — match this system's firmware ({firmware})")
        self.boot_automatic.setProperty("boot_mode", event["default"])
        self.boot_mode.addButton(self.boot_automatic)
        self.boot_layout.insertWidget(0, self.boot_automatic)
        self.boot_automatic.setChecked(True)
        for option in event["options"]:
            button = QtWidgets.QRadioButton(option["label"])
            button.setProperty("boot_mode", option["id"])
            self.boot.addButton(button)
            self.boot_advanced_layout.addWidget(button)

    def invalidate_plan(self):
        # The summary request is asynchronous; a generation counter drops
        # late replies that would show a plan for a stale selection
        if hasattr(self, "plan_generation"):
            self.plan_generation += 1
            self.plan = None
            self.review_page.completeChanged.emit()

    def selections(self):
        target_item = self.targets.selectedItems()[0]
        target = target_item.data(0, QtCore.Qt.ItemDataRole.UserRole) or target_item.text(0)
        boot = self.boot_automatic if self.boot_automatic.isChecked() else self.boot.checkedButton()
        # The password is base64-encoded for transport: the field is
        # consumed by chpasswd on stdin and must never appear as a command
        # argument, where it would be logged. An untouched account page in
        # dry-run mode sends no account at all: the backend uses a
        # placeholder
        selections = {"target": target, "boot_mode": boot.property("boot_mode")}
        if not (self.dryrun and self.account_fields_empty()):
            selections["user"] = {
                "full_name": self.full_name.text().strip(),
                "username": self.username.text(),
                "password_b64": base64.b64encode(self.password.text().encode()).decode(),
            }
        return selections

    def request_plan(self):
        self.invalidate_plan()
        generation = self.plan_generation
        self.review_warning.setText("Validating selections…")
        self.review_request = Backend(self, "summary", self.selections())
        self.review_request.message.connect(lambda event: self.show_plan(event, generation))
        self.review_request.diagnostic.connect(self.log_text)
        self.review_request.finished.connect(lambda ok: self.review_failed(generation) if not ok else None)
        self.review_request.start()

    def log_text(self, text):
        # Diagnostics go to the details pane and to stderr so they also
        # land in the run log produced by the xbiont launcher. The backend
        # log already records every command it runs, so no event-derived
        # echo is needed in the pane
        self.details.insertPlainText(text)
        sys.stderr.write(text)
        sys.stderr.flush()

    def enter_page(self, _page_id):
        page = self.currentPage()
        if page is self.review_page:
            self.request_plan()
        elif page is self.progress_page:
            self.start_preview()
        else:
            self.invalidate_plan()

    def review_failed(self, generation):
        if generation == self.plan_generation:
            self.plan = None
            self.review_warning.setText("Validation failed. Go back and refresh your choices; see diagnostics.")
            self.review_page.completeChanged.emit()

    def show_plan(self, event, generation):
        if generation != self.plan_generation:
            return
        if event["type"] == "error":
            self.review_warning.setText(event["message"])
            return
        if event["type"] != "plan":
            return
        self.plan = event
        physical_execution = event.get("execution") == "physical"
        self.fill_review_list(event, physical_execution)
        self.review_warning.setText("")
        self.review_page.completeChanged.emit()

    def review_row(self, style, text, warning=None):
        background, foreground, symbol = style
        if warning:
            # A field carrying warnings takes the warning style, with the
            # details appended inline instead of adding a separate row
            background, foreground, symbol = REVIEW_WARNING
            text = f"{text} ({warning})"
        brush = QtGui.QBrush(QtGui.QColor(background))
        row = self.review_list.rowCount()
        self.review_list.insertRow(row)
        symbol_item = QtWidgets.QTableWidgetItem(symbol)
        symbol_item.setTextAlignment(QtCore.Qt.AlignmentFlag.AlignCenter)
        symbol_item.setForeground(QtGui.QColor(foreground))
        symbol_item.setBackground(brush)
        symbol_item.setFlags(QtCore.Qt.ItemFlag.ItemIsEnabled)
        text_item = QtWidgets.QTableWidgetItem(text)
        text_item.setBackground(brush)
        text_item.setFlags(QtCore.Qt.ItemFlag.ItemIsEnabled | QtCore.Qt.ItemFlag.ItemIsSelectable)
        self.review_list.setItem(row, 0, symbol_item)
        self.review_list.setItem(row, 1, text_item)
        self.review_list.setRowHeight(row, self.review_text_height(text))

    def review_text_height(self, text):
        # QTableWidgetItem has no word wrap: size the row for the wrapped
        # text at the current text-column width
        width = max(self.review_list.columnWidth(1), 1)
        metrics = self.review_list.fontMetrics()
        return metrics.boundingRect(QtCore.QRect(0, 0, width, 10000), QtCore.Qt.TextFlag.TextWordWrap, text).height() + 8

    def relayout_review_rows(self, *_):
        for row in range(self.review_list.rowCount()):
            item = self.review_list.item(row, 1)
            if item is not None:
                self.review_list.setRowHeight(row, self.review_text_height(item.text()))

    def clear_review_list(self):
        self.review_list.setRowCount(0)

    def fill_review_list(self, event, physical_execution):
        self.clear_review_list()
        self.review_row(REVIEW_WARNING if event.get("data_loss", True) else REVIEW_INFO, event["warning"])
        # Warnings are merged into the row of the field they refer to
        warnings_by_field = {}
        for warning in event["warnings"]:
            warnings_by_field.setdefault(warning.get("field", "general"), []).append(warning["message"])

        def field_warning(field):
            messages = warnings_by_field.pop(field, [])
            return "; ".join(messages) if messages else None

        target = event["target"]
        # The description carries the logical identity (filesystem label,
        # partition label or disk model) so the destination is recognizable
        description = f"{target['description']}, " if target.get("description") else ""
        self.review_row(REVIEW_CHECK, f"Target: {target['path']} ({description}{target['size_bytes'] / (1024 ** 3):.1f} GiB)", field_warning("target"))
        # The layout is only informative for whole-disk targets; for a
        # partition it just restates the target and warning rows
        if target.get("kind") == "disk":
            self.review_row(REVIEW_CHECK, f"Layout: {event['layout']}", field_warning("layout"))
        self.review_row(REVIEW_CHECK, f"Boot mode: {event['boot_mode']}", field_warning("boot_mode"))
        self.review_row(REVIEW_CHECK, f"Account: {event['account']}", field_warning("account"))
        for field, messages in warnings_by_field.items():
            self.review_row(REVIEW_WARNING, f"{field}: {'; '.join(messages)}")
        if physical_execution:
            notice = "Administrator authorization is required to continue."
        else:
            notice = "Dry-run preview only. No installation changes will be made, but administrator authorization is required to continue."
        self.review_row(REVIEW_INFO, notice)

    def start_preview(self):
        self.running = True
        self.progress_page.completeChanged.emit()
        self.completed = False
        self.execution = self.plan["execution"]
        physical = self.execution == "physical"
        subtitle = "The installation will modify the selected device." if physical else "Commands are recorded, not executed."
        self.progress_page.setSubTitle(subtitle)
        self.process = Backend(self, "install", {**self.selections(), "target": self.plan["target"]["path"], "boot_mode": self.plan["boot_mode"]})
        self.process.message.connect(self.read_progress)
        self.process.diagnostic.connect(self.log_text)
        self.process.finished.connect(self.finished_preview)
        self.process.start()

    def read_progress(self, event):
        if event["type"] == "progress":
            self.progress.setValue(event["percent"])
            self.status.setText(event["message"])
        # 'command' events are machine records only — the stderr log
        # already lists every command; 'error' messages arrive through
        # the Backend's diagnostic signal
        elif event["type"] == "completed":
            self.completed = event.get("success") is True and event.get("execution") in ("dryrun", "physical")

    def finished_preview(self, success):
        self.running = False
        # A clean process exit is not enough: success also requires the
        # backend's explicit 'completed' event
        success = success and self.completed
        if getattr(self, "execution", "physical") == "physical":
            self.status.setText("Installation completed." if success else "Installation failed. Review the command log for details.")
        else:
            self.status.setText("Dry run completed. No installation changes were made." if success else "Preview failed. Review the command log for details.")
        if success:
            self.progress.setValue(100)
        self.progress_page.completeChanged.emit()

    def reject(self):
        if not self.running:
            super().reject()


if __name__ == "__main__":
    QtGui.QGuiApplication.setApplicationName("image-install")
    QtGui.QGuiApplication.setApplicationDisplayName("System Installer")
    desktop_file = "image-install.desktop"
    applications_locations = QtCore.QStandardPaths.standardLocations(QtCore.QStandardPaths.StandardLocation.ApplicationsLocation)
    if any((Path(location) / desktop_file).exists() for location in applications_locations):
        QtGui.QGuiApplication.setDesktopFileName("image-install")
    app = QtWidgets.QApplication(sys.argv)
    wizard = Installer()
    wizard.show()
    sys.exit(app.exec())
