#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# tool/installer/wizard@request: dispatch a noninteractive backend request

set -eE -o pipefail
trap 'x::install_on_error' ERR
case "${X_INSTALL_REQUEST:-}" in
partition|boot|summary|install) step=$X_INSTALL_REQUEST ;;
*) x::install_error invalid_request "Unknown wizard request"; exit 1 ;;
esac
request=$(cat)
jq -e '
    type == "object"
    and ((keys - ["target","boot_mode","user"]) | length == 0)
    and (.target // "" | type == "string") and (.boot_mode // "" | type == "string")
    and (.user == null or (
        (.user | type == "object")
        and ((.user | keys - ["full_name","username","password_b64"]) | length == 0)
        and (.user | .full_name // "" | type == "string")
        and (.user | .username // "" | type == "string")
        and (.user | .password_b64 // "" | type == "string")))
' <<< "$request" >/dev/null
case "$X_INSTALL_EXECUTION" in
dryrun) ;;
physical)
    if ! x::install_physical_allowed; then
        x::install_error invalid_mode "Physical installation is supported only on Fedora 45"
        exit 1
    fi
    ;;
*)
    x::install_error invalid_mode "Unknown execution mode '$X_INSTALL_EXECUTION'"
    exit 1
    ;;
esac
export X_INSTALL_PARTITION_NAME=$(jq -r '.target // "" | ltrimstr("/dev/")' <<< "$request")
export X_INSTALL_BOOT_TYPE=$(jq -r '.boot_mode // ""' <<< "$request")

# Account fields for the configured requests (summary, install), validated
# before any authorization is requested. The password is base64-encoded in
# the request and decoded into a non-exported local: it never travels as a
# command argument or environment variable, so it cannot appear in the
# pkexec journal record, in 'env' dumps emitted by x::log_error, in command
# events, or in the installation provenance preserved in the target.
# A missing account is an error in physical mode; dry-run substitutes a
# placeholder so the whole pipeline — account creation included — stays
# exercisable without real user data.
if [ "$step" = summary ] || [ "$step" = install ]; then
    if ! jq -e '.user' <<< "$request" > /dev/null; then
        if [ "$X_INSTALL_EXECUTION" != dryrun ]; then
            x::install_error invalid_account "The main user account is required"
            exit 1
        fi
        X_INSTALL_USER_FULL_NAME='Preview User'
        X_INSTALL_USER_NAME='preview'
        install_user_password='preview'
    else
        X_INSTALL_USER_FULL_NAME=$(jq -r '.user.full_name // ""' <<< "$request")
        X_INSTALL_USER_NAME=$(jq -r '.user.username // ""' <<< "$request")
        install_user_password_b64=$(jq -r '.user.password_b64 // ""' <<< "$request")
        if [ -z "$install_user_password_b64" ] \
            || ! install_user_password=$(base64 -d <<< "$install_user_password_b64" 2>/dev/null) \
            || [ -z "$install_user_password" ] \
            || [[ "$install_user_password" == *$'\n'* ]]; then
            x::install_error invalid_account "A password is required for the main user"
            exit 1
        fi
        unset install_user_password_b64
        case "$X_INSTALL_USER_NAME" in
            root|liveuser|plasma-setup|nobody)
                x::install_error invalid_account "The username '$X_INSTALL_USER_NAME' is reserved"
                exit 1 ;;
        esac
        if [[ ! "$X_INSTALL_USER_NAME" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
            x::install_error invalid_account "Invalid username '$X_INSTALL_USER_NAME'"
            exit 1
        fi
        if [ -z "$X_INSTALL_USER_FULL_NAME" ] \
            || [[ "$X_INSTALL_USER_FULL_NAME" == *:* || "$X_INSTALL_USER_FULL_NAME" == *$'\n'* ]]; then
            x::install_error invalid_account "Invalid full name for the main user"
            exit 1
        fi
    fi
    export X_INSTALL_USER_NAME X_INSTALL_USER_FULL_NAME
fi

# The frontend stays unprivileged, so privileged steps re-execute through
# pkexec. The request is validated above, before any authorization is
# requested, and X_INSTALL_ELEVATED marks the privileged re-entry to
# avoid recursion. install always requires privileges; summary requires
# them only on live systems — where the polkit rule makes pkexec silent
# — so the live image can be mounted and measured exactly. A denied or
# unavailable elevation for summary falls back to unprivileged preview.
needs_elevation=0
if [ "$step" = install ]; then
    needs_elevation=1
elif [ "$step" = summary ] && [ "${X_SYSTEM_LIFECYCLE:-}" = live ]; then
    needs_elevation=1
fi
if [ "$needs_elevation" = 1 ] && [ "${X_INSTALL_ELEVATED:-}" != "1" ] && [ "$(id -u)" -ne 0 ]; then
    if ! command -v pkexec > /dev/null; then
        if [ "$step" = install ]; then
            x::install_error elevation_unavailable "pkexec is required to authorize the installation"
            exit 1
        fi
        needs_elevation=0
    fi
fi
if [ "$needs_elevation" = 1 ] && [ "${X_INSTALL_ELEVATED:-}" != "1" ] && [ "$(id -u)" -ne 0 ]; then
    x::install_log "Requesting authorization..."
    pkexec "$X_PULSE_DIR/xbiont" run installer \
        X_ACTIONABLE_LOG_MODE=split X_INSTALL_REQUEST="$step" X_INSTALL_ELEVATED=1 \
        X_INSTALL_EXECUTION="$X_INSTALL_EXECUTION" <<< "$request" \
        || elevation_status=$?
    case "${elevation_status:-0}" in
    0) exit 0 ;;
    126|127)
        if [ "$step" = install ]; then
            if [ "$elevation_status" = 126 ]; then
                x::install_error authorization_denied "Installation authorization was denied or cancelled"
                exit 126
            fi
            x::install_error elevation_failed "Unable to obtain the required authorization"
            exit 127
        fi
        # summary: fall through to the unprivileged run
        ;;
    *) exit "$elevation_status" ;;
    esac
fi

source "$X_ACTIONABLE_DIR/wizard@$step.sh"
