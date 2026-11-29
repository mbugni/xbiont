#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# live/fedora/setup@seat: setup live interaction for Fedora

if [ -f /etc/xdg/autostart/org.kde.discover.notifier.desktop ]; then
    echo 'Disable plasma-discover-notifier'
    desktop-file-edit --set-key=Hidden --set-value=true /etc/xdg/autostart/org.kde.discover.notifier.desktop
fi

if [ -f /usr/share/applications/image-install.desktop ]; then
    echo 'Enable installer launcher'
    desktop-file-edit --set-key=NoDisplay --set-value=false /usr/share/applications/image-install.desktop
else
    echo 'Installer launcher not found'
fi
