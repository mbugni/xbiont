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


function x::plasma_setup_process_active() {
    pgrep -u plasma-setup > /dev/null 2>&1 && return 0
    pgrep -f 'plasma-setup-bootutil|plasma-setup-auth-helper' > /dev/null 2>&1
}

function x::cleanup_plasma_setup() {
    [ "$X_SYSTEM_LIFECYCLE" = 'installed' ] || return 0
    x::is_package_installed 'plasma-setup' || return 0
    [ -f /etc/plasma-setup-done ] \
        || { x::log_info 'plasma-setup has not completed; keeping it for now'; return 0; }

    if ! x::system_has_regular_user; then
        x::log_warn 'plasma-setup completed without a regular user; keeping it for setup recovery'
        return 0
    fi

    local flag_time current_time
    if ! flag_time=$(stat -c %Y /etc/plasma-setup-done 2>/dev/null); then
        x::log_warn 'Unable to read plasma-setup completion timestamp; keeping it for now'
        return 0
    fi
    current_time=$(date +%s)
    if [ $((current_time - flag_time)) -lt 86400 ]; then
        x::log_info 'plasma-setup completion is younger than 24 hours; keeping it for now'
        return 0
    fi

    if x::plasma_setup_process_active; then
        x::log_info 'plasma-setup is still active; keeping it for now'
        return 0
    fi

    x::log_info 'Removing plasma-setup after completed personal setup'
    systemctl disable plasma-setup.service 2>/dev/null
    x::remove_with_low_priority plasma-setup
    if [ $? -eq 0 ]; then
        rm -rf /usr/share/xbiont/plasma-setup
        rm -f /etc/plasmalogin.conf.d/99-plasma-setup.conf
        rm -f /etc/sddm.conf.d/99-plasma-setup.conf
    else
        x::log_error 'plasma-setup cleanup failed'
    fi
}

x::cleanup_plasma_setup

[ "$X_SYSTEM_RUNTIME" = 'physical' ] || exit 0

if x::is_package_installed 'qemu-guest-agent'; then
    x::log_info 'Removing virtualization agents...'
    x::remove_with_low_priority qemu-guest-agent spice-vdagent
    [ $? -eq 0 ] || x::log_error 'Virtualization agents cleanup failed'
fi
