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
jq -e 'type == "object" and ((keys - ["target","boot_mode","execution"]) | length == 0) and all(.[]; type == "string")' <<< "$request" >/dev/null
export X_INSTALL_EXECUTION=$(jq -r '.execution // "dryrun"' <<< "$request")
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
        X_ACTIONABLE_LOG_MODE=split X_INSTALL_REQUEST="$step" X_INSTALL_ELEVATED=1 <<< "$request" \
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
