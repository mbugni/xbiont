# Development and verification

This document collects contributor-oriented checks and debugging procedures. Use the smallest check that exercises the changed behavior, then broaden it when the change crosses component boundaries.

## Static checks

Shell syntax:

```bash
{
  printf '%s\n' root/usr/bin/xbiont
  find root/usr/libexec/xbiont -type f -name '*.sh' -print
} | xargs -r -n1 bash -n
```

XML syntax:

```bash
python3 - <<'PY'
import xml.etree.ElementTree as ET
from pathlib import Path
bad = []
files = list(Path('root').rglob('*.xml'))
for path in files:
    try:
        ET.parse(path)
    except Exception as exc:
        bad.append(f'{path}: {exc}')
print(f'XML OK ({len(files)} files)' if not bad else '\n'.join(bad))
raise SystemExit(1 if bad else 0)
PY
```

Python syntax:

```bash
python3 -m py_compile \
  root/usr/libexec/xbiont/tool/installer/module/wizard_backend.py \
  root/usr/libexec/xbiont/tool/installer/module/wizard_graphical.py
```

Patch hygiene:

```bash
git diff --check
```

## Installer regression tests

The installer regression suite is currently a local, git-ignored test tree. When it is present, run:

```bash
python3 -m unittest -v test.tool.installer.test_installer
```

The tests use an isolated temporary tree, command stubs, and explicitly selected dry-run execution. The full suite can take over a minute because dry-run commands intentionally sleep; do not use a short timeout. PyQt-dependent tests are skipped automatically when Qt/PyQt is unavailable.

## Template generation smoke test

Generate a Fedora 45 template in a disposable directory without touching the repository or a real build directory:

```bash
source_dir=$PWD
tmp_dir=$(mktemp -d)
(
  cd "$tmp_dir" &&
  "$source_dir/root/usr/bin/xbiont" image template \
    X_DISTRO_ID=fedora X_DISTRO_VERSION=45
)
test -s "$tmp_dir/image/template/kiwi-ng/config.xml"
```

Remove `$tmp_dir` after inspecting the result. Change `X_DISTRO_ID`, `X_DISTRO_VERSION`, or seat variables when the change affects another distribution or profile.

Full image builds are integration tests, not routine edit-time checks. Run them when template composition, package selection, boot setup, or lifecycle behavior changes.

## Runtime inspection

For boot behavior, inspect both the system journal and the relevant user journal. Plasma user-service failures are often absent from `system.journal` alone.

Useful starting points are:

```bash
journalctl -b --no-pager \
  -u xbiont-system-setup.service \
  -u xbiont-system-cleanup.service \
  -u xbiont-zram-setup.service
```

For user-session units, inspect the journal for the affected user rather than assuming the system journal contains the failure. Installer troubleshooting artifacts are preserved in the target under `/var/log/xbiont/` after installation.

## Documentation checks

After documentation edits, verify at least:

- internal Markdown file links and anchors;
- tables against the implementation they summarize;
- trailing whitespace;
- `git diff --check`.

Do not duplicate large tables or procedures. Update the canonical document identified in `AGENTS.md` and link to it from elsewhere.

## Known legacy gaps

These behaviors are known cleanup targets, not examples to copy:

- plasma-setup package cleanup does not yet restore moved upstream module directories before RPM removal, producing harmless but noisy package-removal warnings;
- cleanup does not yet track image-owned package provenance, so a later deliberate user reinstall of a removable package can be interpreted as installation residue; ownership should be explicit before expanding cleanup scope;
- zram setup is not fully idempotent when manually rerun while the zram device is active.
