#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# zram/reset/action@run: reset zram

source "${X_ACTIONABLE_DIR}/../setup/module/functions.sh"

x::log_info "Resetting zram..."

# Verify the real state instead of trusting completion markers: reset
# fails EBUSY while udev is still reprobing the device after swapoff,
# so retry bounded times and claim deactivation only when the device
# is really out of the swap table and back in its initial state.
for attempt in 1 2 3; do
    { ! x::zram_active && x::zram_reset; } && break
    if x::zram_active; then
        swapoff /dev/zram0 || true
        udevadm settle 2>/dev/null || true
    else
        zramctl --reset /dev/zram0 || true
    fi
    sleep 1
done

if { ! x::zram_active && x::zram_reset; }; then
    echo "/dev/zram0 deactivated"
else
    x::log_warn "/dev/zram0 could not be deactivated; it is still active or busy"
    exit 1
fi
