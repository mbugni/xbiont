#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# session-setup/desktop@plasma: session settings for KDE Plasma

keyboard_config="$HOME/.config/kxkbrc"
if [ ! -f "$keyboard_config" ] && [ ! -f /etc/xdg/kxkbrc ] && [ -r /etc/vconsole.conf ]; then
    XKBLAYOUT=
    XKBMODEL=
    XKBVARIANT=
    XKBOPTIONS=
    KEYMAP=
    . /etc/vconsole.conf 2>/dev/null
    keyboard_layout="${XKBLAYOUT:-$KEYMAP}"
    if [ -n "$keyboard_layout" ]; then
        mkdir -p "$HOME/.config"
        {
            echo '[Layout]'
            echo "LayoutList=$keyboard_layout"
            [ -n "$XKBVARIANT" ] && echo "VariantList=$XKBVARIANT"
            echo "Model=${XKBMODEL:-pc105}"
            [ -n "$XKBOPTIONS" ] && echo "Options=$XKBOPTIONS"
            echo 'Use=true'
        } > "$keyboard_config"
        x::log_info "Initialized KDE keyboard configuration from system defaults: $keyboard_layout"
    fi
fi

if command -v flatpak &> /dev/null; then
    echo "Inject KDE Gtk settings into flatpak apps"
    flatpak override --user --filesystem=xdg-config/gtkrc:ro
    flatpak override --user --filesystem=xdg-config/gtkrc-2.0:ro
    flatpak override --user --filesystem=xdg-config/gtk-3.0:ro
    flatpak override --user --filesystem=xdg-config/gtk-4.0:ro
fi
