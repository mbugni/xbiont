#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# functions: common calls

function x::export_with_default() {
    local var_name=$1
    local default_value=$2

    # Check if the variable is not set or empty
    if [[ -z "${!var_name}" ]]; then
        # Use 'printf -v' to assign the value dynamically to the variable name
        printf -v "$var_name" "%s" "$default_value"
    fi

    export "$var_name"
}

function x::export_with_value() {
    local var_name=$1
    local value=$2

    printf -v "$var_name" "%s" "$value"
    export "$var_name"
}

function x::log_format() {
    local level_name=$1
    shift

    echo "[${level_name} $(date +'%Y-%m-%d %H:%M:%S')] $@"

    if [ "$level_name" = 'ERROR' ]; then
        echo "environment:"
        env | sed 's/^/· /'
        echo "stack:"
        for ((i=2; i<${#FUNCNAME[@]}; i++)); do
            echo "· ${FUNCNAME[$i]} (${BASH_SOURCE[$i]}:${BASH_LINENO[$((i-1))]})"
        done
    fi
}

function x::log_info() {
    x::log_format 'INFO' "$@"
}

function x::log_warn() {
    x::log_format 'WARN' "$@"
}

function x::log_error() {
    x::log_format 'ERROR' "$@"
}

function x::system_has_regular_user() {
    local uid_min uid_max
    uid_min=$(awk '$1 == "UID_MIN" { print $2; exit }' /etc/login.defs 2>/dev/null)
    uid_max=$(awk '$1 == "UID_MAX" { print $2; exit }' /etc/login.defs 2>/dev/null)
    uid_min=${uid_min:-1000}
    uid_max=${uid_max:-65000}
    getent passwd | awk -F: -v min="$uid_min" -v max="$uid_max" '
        $3 >= min && $3 <= max && $1 != "liveuser" && $1 != "plasma-setup" { found=1; exit }
        END { exit !found }
    '
}

# Short distribution code used in image names and labels (e.g. fc45,
# deb13, c10s). An explicitly preset X_DISTRO_CODE — like the
# image-template distro configuration — always wins; otherwise the code
# is derived from the os-release ID and major version.
function x::distro_code() {
    if [ -n "${X_DISTRO_CODE}" ]; then
        echo "$X_DISTRO_CODE"
        return
    fi
    case "${X_DISTRO_ID}-${X_DISTRO_VERSION%%.*}" in
    fedora-*) echo "fc${X_DISTRO_VERSION%%.*}" ;;
    debian-*) echo "deb${X_DISTRO_VERSION%%.*}" ;;
    centos-*) echo "c${X_DISTRO_VERSION%%.*}s" ;;
    *) echo "${X_DISTRO_ID:-linux}${X_DISTRO_VERSION:+_${X_DISTRO_VERSION%%.*}}" ;;
    esac
}

function x::execute_activations() {
    for script in "$@"; do
        local script_path="${X_ACTIONABLE_DIR}/${script}"
        [ -x "$script_path" ] || continue

        # Execute the activation in a separate sub-shell
        (
            source "${X_CORE_DIR}/module/variables.sh"
            source "${X_CORE_DIR}/module/functions.sh"

            for module_script in "${X_ACTIONABLE_DIR}/module"/*.sh; do
                if [ -x "$module_script" ]; then
                    source "$module_script"
                fi
            done

            source "$script_path"
            local exit_code=$?
            if [ ${exit_code} -ne 0 ]; then
                x::log_warn "${script} exited with code ${exit_code}"
                exit $exit_code
            fi
        )
    done
}
