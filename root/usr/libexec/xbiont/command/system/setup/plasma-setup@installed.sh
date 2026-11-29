#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# system-setup/plasma-setup@installed: run personal setup before first login

if ! x::plasma_setup_available; then
    x::plasma_setup_clear_autologin
    exit 0
fi

x::log_info 'Converging plasma-setup modules for installed personal setup'
x::plasma_setup_converge_modules account finished || {
    x::log_error 'Unable to converge plasma-setup modules for installed setup'
    exit 1
}

if x::system_has_regular_user; then
    if [ ! -f /etc/plasma-setup-done ]; then
        x::log_info 'A regular user already exists; marking plasma-setup personal setup as complete'
        printf '%s\n' 'Plasma Setup completion inferred by XBiont: a regular user already exists' > /etc/plasma-setup-done \
            && chmod 0644 /etc/plasma-setup-done \
            || x::log_warn 'Unable to create plasma-setup completion flag'
    fi
    x::plasma_setup_clear_autologin
    exit 0
fi

if [ -f /etc/plasma-setup-done ]; then
    x::log_warn 'plasma-setup is marked complete but no regular user exists; retrying account creation'
    rm -f /etc/plasma-setup-done
fi

x::log_info 'Requesting plasma-setup autologin'
x::plasma_setup_request_autologin || {
    x::log_error 'Unable to configure plasma-setup autologin'
    exit 1
}
