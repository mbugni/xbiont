#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
#
# tool/installer/install@account: create the main user in the target system

x::install_progress $X_INSTALL_PERCENTAGE_MIN "Creating the main user account..."

# The sudo-capable group follows the distribution convention
case "$X_DISTRO_ID" in
debian) admin_group=sudo ;;
*) admin_group=wheel ;;
esac

x::install_exec useradd --root "$X_INSTALL_TARGET_ROOT" \
    --comment "$X_INSTALL_USER_FULL_NAME" \
    --shell /usr/bin/bash \
    --create-home --groups "$admin_group" \
    "$X_INSTALL_USER_NAME"

# The password is fed to chpasswd on stdin: it never appears as a command
# argument, so it cannot reach command events, logs, or the installation
# provenance preserved in the target
x::install_set_password "$X_INSTALL_USER_NAME" "$install_user_password"

x::install_progress $X_INSTALL_PERCENTAGE_MAX "Main user account created."
