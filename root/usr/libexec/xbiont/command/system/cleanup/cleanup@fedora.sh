#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# system-cleanup/cleanup@fedora: remove unnecessary stuff, if present

function x::remove_with_low_priority() {
    ionice -c 2 -n 5 nice -n 15 dnf remove --assumeyes --cacheonly --disablerepo='*' "$@"
}

function x::is_package_installed() {
    rpm -q "$1" &> /dev/null
}

live_boot_packages=()
x::is_package_installed 'dracut-live' && live_boot_packages+=('dracut-live')
x::is_package_installed 'dracut-squash' && live_boot_packages+=('dracut-squash')
if [ ${#live_boot_packages[@]} -gt 0 ]; then
    x::log_info 'Removing live boot support...'
    x::remove_with_low_priority "${live_boot_packages[@]}" \
        || x::log_error 'Live boot support cleanup failed'
fi


[ "$X_SYSTEM_RUNTIME" = 'physical' ] || exit 0

if x::is_package_installed 'qemu-guest-agent'; then
    x::log_info 'Removing virtualization agents...'
    x::remove_with_low_priority qemu-guest-agent spice-vdagent
    [ $? -eq 0 ] || x::log_error 'Virtualization agents cleanup failed'
fi
