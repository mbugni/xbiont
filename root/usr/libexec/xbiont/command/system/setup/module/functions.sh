#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# system-setup/module-functions: common system setup functions

function x::plasma_setup_available() {
    [ -x /usr/libexec/plasma-setup-bootutil ] && [ -d /usr/share/plasma/packages ]
}

# Keep only the requested plasma-setup wizard modules visible. Every other
# upstream module is moved outside KPackage discovery into an XBiont backup.
function x::plasma_setup_converge_modules() {
    local package_root='/usr/share/plasma/packages'
    local backup_root='/usr/share/xbiont/plasma-setup/upstream-backup'
    local module_path module_name module_suffix required_module is_required

    [ -d "$package_root" ] || return 0
    mkdir -p "$backup_root" || return 1

    for module_path in "$package_root"/org.kde.plasmasetup.*; do
        [ -d "$module_path" ] || continue
        module_name="${module_path##*/}"
        case "$module_name" in
            org.kde.plasmasetup.*) ;;
            *) continue ;;
        esac
        module_suffix="${module_name#org.kde.plasmasetup.}"
        is_required=false
        for required_module in "$@"; do
            if [ "$module_suffix" = "$required_module" ]; then
                is_required=true
                break
            fi
        done
        if [ "$is_required" = false ]; then
            if [ -d "$backup_root/$module_name" ]; then
                rm -rf -- "$backup_root/$module_name" || return 1
            fi
            mv "$module_path" "$backup_root/$module_name" || return 1
        fi
    done

    for required_module in "$@"; do
        module_name="org.kde.plasmasetup.$required_module"
        if [ -d "$package_root/$module_name" ] && [ -d "$backup_root/$module_name" ]; then
            rm -rf -- "$backup_root/$module_name" || return 1
        fi
        if [ ! -d "$package_root/$module_name" ] && [ -d "$backup_root/$module_name" ]; then
            mv "$backup_root/$module_name" "$package_root/$module_name" || return 1
        fi
        if [ ! -d "$package_root/$module_name" ]; then
            x::log_warn "plasma-setup module is missing: $module_name"
        fi
    done
}

function x::plasma_setup_clear_autologin() {
    rm -f /etc/plasmalogin.conf.d/99-plasma-setup.conf
    rm -f /etc/sddm.conf.d/99-plasma-setup.conf
}

function x::plasma_setup_disable_relogin() {
    local config_file
    for config_file in \
        /etc/plasmalogin.conf.d/99-plasma-setup.conf \
        /etc/sddm.conf.d/99-plasma-setup.conf; do
        if [ ! -f "$config_file" ]; then
            continue
        fi
        if grep -q '^Relogin=' "$config_file"; then
            sed -i 's/^Relogin=.*/Relogin=false/' "$config_file"
        else
            echo 'Relogin=false' >> "$config_file"
        fi
    done
}

# bootutil always exits 0, even when writing the autologin configuration
# fails. Verify the drop-in for the active display manager after invoking it.
function x::plasma_setup_request_autologin() {
    /usr/libexec/plasma-setup-bootutil || return 1
    x::plasma_setup_disable_relogin

    local display_manager expected_config
    display_manager=$(systemctl show --property=Id --value display-manager.service 2>/dev/null)
    case "$display_manager" in
        plasmalogin.service)
            expected_config=/etc/plasmalogin.conf.d/99-plasma-setup.conf
            ;;
        sddm.service)
            expected_config=/etc/sddm.conf.d/99-plasma-setup.conf
            ;;
        *)
            expected_config=''
            ;;
    esac

    if [ -n "$expected_config" ]; then
        [ -f "$expected_config" ] && return 0
        x::log_warn "plasma-setup bootutil did not create $expected_config"
        return 1
    fi

    if [ -f /etc/plasmalogin.conf.d/99-plasma-setup.conf ] || [ -f /etc/sddm.conf.d/99-plasma-setup.conf ]; then
        return 0
    fi
    x::log_warn 'plasma-setup bootutil did not create a display-manager autologin drop-in'
    return 1
}
