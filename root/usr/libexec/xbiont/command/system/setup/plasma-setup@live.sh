#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# system-setup/plasma-setup@live: run regional setup before liveuser login

if ! x::plasma_setup_available; then
    x::plasma_setup_clear_autologin
    exit 0
fi
if [ -f /etc/plasma-setup-done ]; then
    x::plasma_setup_clear_autologin
    exit 0
fi

x::log_info 'Converging plasma-setup modules for live regional setup'
x::plasma_setup_converge_modules language keyboard time finished || {
    x::log_error 'Unable to converge plasma-setup modules for live setup'
    exit 1
}

x::log_info 'Requesting plasma-setup autologin'
x::plasma_setup_request_autologin || {
    x::log_error 'Unable to configure plasma-setup autologin'
    exit 1
}
