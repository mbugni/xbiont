#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# tool/installer/wizard@boot: run the installer boot configuration

mode=MBR
label='Legacy BIOS (MBR)'
if [ -d /sys/firmware/efi ]; then
    mode=UEFI
    label=UEFI
fi
jq -cn --arg default "$mode" --arg label "$label" \
    '{type:"boot",default:$default,options:[{id:$default,label:$label},{id:"NONE",label:"No bootloader — managed externally"}]}'
