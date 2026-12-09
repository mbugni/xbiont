#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni

x::export_with_default 'X_INSTALL_EXECUTION' "physical"
# The execution mode is selected when the installer starts and must not be
# reassigned by requests, steps, or the graphical interface. The installer
# performs real changes by default; dryrun is an explicit diagnostic mode
readonly X_INSTALL_EXECUTION
x::export_with_default 'X_INSTALL_TARGET_ROOT' "/mnt/target"
x::export_with_default 'X_INSTALL_LIVE_IMAGE' "/dev/mapper/live-base"
x::export_with_default 'X_INSTALL_LIVE_SOURCE' "/run/install-source"
x::export_with_default 'X_INSTALL_PERCENTAGE_MIN' "0"
x::export_with_default 'X_INSTALL_PERCENTAGE_MAX' "100"
x::export_with_default 'X_INSTALL_ESP_SIZE' "268435456"
x::export_with_default 'X_INSTALL_SIZE_MARGIN' "10"
x::export_with_default 'X_INSTALL_ROOT_UUID' "UNKNOWN"
x::export_with_default 'X_INSTALL_ESP_UUID' "UNKNOWN"

# Predefined filesystems: ext4 for Debian, xfs for Fedora/CentOS
# Boot options enabling the graphical splash: 'rhgb quiet' on Fedora,
# 'quiet splash' on Debian (Anaconda/Calamares conventions)
case "$X_DISTRO_ID" in
debian)
    x::export_with_default 'X_INSTALL_FS_TYPE' "ext4"
    x::export_with_default 'X_INSTALL_BOOT_OPTIONS' "quiet splash" ;;
*)
    x::export_with_default 'X_INSTALL_FS_TYPE' "xfs"
    x::export_with_default 'X_INSTALL_BOOT_OPTIONS' "rhgb quiet" ;;
esac
