#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# tool/installer/install@configuration: configure the target system

x::install_progress $X_INSTALL_PERCENTAGE_MIN "Generating fstab..."

# Rewrite /etc/fstab deterministically from the captured layout
install_fstab="# /etc/fstab — written by the xbiont installer
UUID=$X_INSTALL_ROOT_UUID / $X_INSTALL_FS_TYPE defaults 0 0"
if [ "$X_INSTALL_BOOT_TYPE" = "UEFI" ] && [ -n "$(x::install_esp_partition)" ]; then
    install_fstab="$install_fstab
UUID=$X_INSTALL_ESP_UUID /boot/efi vfat uid=0,gid=0,fmask=0177,dmask=0077 0 2"
fi
x::install_exec mkdir -p "$X_INSTALL_TARGET_ROOT/etc"
x::install_write_file "$X_INSTALL_TARGET_ROOT/etc/fstab" <<< "$install_fstab"

x::install_progress $(( (X_INSTALL_PERCENTAGE_MIN + X_INSTALL_PERCENTAGE_MAX) / 2 )) \
    "Copying regional settings..."

# Copy the regional settings from the running live system (Phase 1),
# not from the squashfs image: locale, keyboard, timezone
[ -f /etc/locale.conf ] && \
    x::install_exec cp /etc/locale.conf "$X_INSTALL_TARGET_ROOT/etc/locale.conf"
[ -f /etc/vconsole.conf ] && \
    x::install_exec cp /etc/vconsole.conf "$X_INSTALL_TARGET_ROOT/etc/vconsole.conf"
if [ -f /etc/X11/xorg.conf.d/00-keyboard.conf ]; then
    x::install_exec mkdir -p "$X_INSTALL_TARGET_ROOT/etc/X11/xorg.conf.d"
    x::install_exec cp /etc/X11/xorg.conf.d/00-keyboard.conf "$X_INSTALL_TARGET_ROOT/etc/X11/xorg.conf.d/00-keyboard.conf"
fi
if [ -f /etc/default/keyboard ]; then
    x::install_exec mkdir -p "$X_INSTALL_TARGET_ROOT/etc/default"
    x::install_exec cp /etc/default/keyboard "$X_INSTALL_TARGET_ROOT/etc/default/keyboard"
fi
if [ -f /etc/default/locale ]; then
    x::install_exec mkdir -p "$X_INSTALL_TARGET_ROOT/etc/default"
    x::install_exec cp /etc/default/locale "$X_INSTALL_TARGET_ROOT/etc/default/locale"
fi
[ -e /etc/localtime ] && \
    x::install_exec cp -a /etc/localtime "$X_INSTALL_TARGET_ROOT/etc/localtime"
[ -f /etc/timezone ] && \
    x::install_exec cp /etc/timezone "$X_INSTALL_TARGET_ROOT/etc/timezone"

liveuser_keyboard_config="/home/liveuser/.config/kxkbrc"
target_keyboard_config="$X_INSTALL_TARGET_ROOT/etc/xdg/kxkbrc"
if [ "$X_INSTALL_EXECUTION" = dryrun ] || [ -f "$liveuser_keyboard_config" ]; then
    x::install_exec mkdir -p "$X_INSTALL_TARGET_ROOT/etc/xdg"
    x::install_exec install -m 0644 "$liveuser_keyboard_config" "$target_keyboard_config"
elif [ -r /etc/vconsole.conf ]; then
    XKBLAYOUT=
    XKBMODEL=
    XKBVARIANT=
    XKBOPTIONS=
    KEYMAP=
    . /etc/vconsole.conf 2>/dev/null
    keyboard_layout="${XKBLAYOUT:-$KEYMAP}"
    if [ -n "$keyboard_layout" ]; then
        keyboard_config="[Layout]
LayoutList=$keyboard_layout"
        [ -n "$XKBVARIANT" ] && keyboard_config="$keyboard_config
VariantList=$XKBVARIANT"
        keyboard_config="$keyboard_config
Model=${XKBMODEL:-pc105}"
        [ -n "$XKBOPTIONS" ] && keyboard_config="$keyboard_config
Options=$XKBOPTIONS"
        keyboard_config="$keyboard_config
Use=true"
        x::install_exec mkdir -p "$X_INSTALL_TARGET_ROOT/etc/xdg"
        x::install_write_file "$target_keyboard_config" <<< "$keyboard_config"
    fi
fi

x::install_progress $X_INSTALL_PERCENTAGE_MAX "Target system configured."
