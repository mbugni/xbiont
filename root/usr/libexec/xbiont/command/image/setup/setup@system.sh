#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# image/setup/setup@system: basic system image setup

x::log_info 'Setting up system image'

source /.profile

echo 'Setting up root user account'
passwd -d root		# Clear the root user password
passwd -l root		# Lock the root user account

if [ -f /etc/machine-id ]; then
	echo 'Clear machine-id on pre generated images'
	truncate -s 0 /etc/machine-id
fi

if [ -f /var/lib/systemd/random-seed ]; then
	echo 'Remove random seed on pre generated images'
	rm -f /var/lib/systemd/random-seed
fi

if [[ "$kiwi_profiles" == *"LiveSystemGraphical"* ]]; then
	echo 'Setup graphical system'
	systemctl set-default graphical.target
else
	echo 'Setup console system'
	systemctl set-default multi-user.target
fi

if [ "$X_SEAT_PLATFORM" = 'Console' ]; then
	echo 'Enable classic text console'
	systemctl enable getty@.service
elif [ -f /usr/lib/systemd/system/kmsconvt@.service ]; then
	echo 'Enable kmscon VT console'
	systemctl enable kmsconvt@.service
fi

x::log_info 'Enable xbiont services'

mkdir -p /etc/systemd/system
cp ${X_ACTIONABLE_DIR}/config/systemd/*-system-*.* /etc/systemd/system/
cp ${X_ACTIONABLE_DIR}/config/systemd/*-zram-*.* /etc/systemd/system/

systemctl enable xbiont-system-setup.service
systemctl enable xbiont-system-cleanup.timer
systemctl enable xbiont-zram-setup.service

if [ "$(systemctl get-default)" = 'graphical.target' ]; then
	mkdir -p /etc/systemd/user
	cp ${X_ACTIONABLE_DIR}/config/systemd/*-session-*.* /etc/systemd/user/
	x::log_info 'Enable graphical system setup'
	systemctl --global enable xbiont-session-setup.service
fi

# Files written by the image build after package installation — such as
# /etc/selinux/config — carry no SELinux context and cause AVC denials at
# first boot; restore the file_contexts labels where they are missing
if [ -x /sbin/restorecon ]; then
	echo 'Restore SELinux contexts under /etc'
	restorecon -R /etc
else
	echo 'Skipping SELinux relabel: restorecon not available in the image'
fi
