#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# zram/setup/module/functions: zram state predicates owned by the setup
# request and explicitly sourced by other zram requests. Completion is
# never trusted: each predicate inspects authoritative kernel/sysfs
# state so callers can verify the real device state before claiming a
# transition.

# Whether /dev/zram0 is currently in the swap table
function x::zram_active() {
    swapon --show=NAME --noheadings 2>/dev/null | grep -q '^/dev/zram0'
}

# Whether /dev/zram0 has been configured (size/algorithm applied)
function x::zram_configured() {
    [ "$(cat /sys/block/zram0/initstate 2>/dev/null || true)" = 1 ]
}

# Whether /dev/zram0 is back in its initial state or absent
function x::zram_reset() {
    [ ! -b /dev/zram0 ] || ! x::zram_configured
}
