#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# tool/installer/install@partitioning: create the partition layout on the target device

install_target_disk=$(x::install_target_disk)

x::install_progress $X_INSTALL_PERCENTAGE_MIN "Partitioning $install_target_disk..."

# Clean up leftovers from previous runs before touching the disk:
# unmount anything still mounted under the target root (best effort)
set +e
while read -r stale_mount; do
    x::install_exec umount "$stale_mount"
done < <(findmnt -rn -o TARGET -R "$X_INSTALL_TARGET_ROOT" 2>/dev/null | sort -r)

# Deactivate stale LVM volume groups and close LUKS mappings that could
# still hold the target disk (best effort, alis prepare_partition style)
if command -v vgchange > /dev/null; then
    x::install_exec vgchange -an
fi
if command -v cryptsetup > /dev/null; then
    if [ "$X_INSTALL_EXECUTION" = dryrun ]; then
        # The mapping list cannot be enumerated without running dmsetup
        x::install_log "dryrun: close stale LUKS mappings"
    else
        for mapping in $(dmsetup ls --target crypt 2>/dev/null | awk '{print $1}'); do
            x::install_exec cryptsetup close "$mapping"
        done
    fi
fi
set -e

x::install_exec partprobe -s "$install_target_disk"

if [ "$(x::install_target_type)" == "disk" ]; then
    # Whole disk selected: fresh GPT with a firmware-specific helper
    # partition plus the root partition. UEFI needs an EFI System
    # Partition (256M, EF00); legacy MBR needs a BIOS boot partition
    # (2M, EF02) where GRUB embeds its core image.
    x::install_exec sgdisk --zap-all "$install_target_disk"
    x::install_exec wipefs -a -f "$install_target_disk"
    if [ "$X_INSTALL_BOOT_TYPE" = "UEFI" ]; then
        x::install_exec sgdisk -n1:1MiB:+256MiB -t1:EF00 -c1:"$(x::install_esp_label)" "$install_target_disk"
    elif [ "$X_INSTALL_BOOT_TYPE" = "MBR" ]; then
        x::install_exec sgdisk -n1:1MiB:+2MiB -t1:EF02 -c1:"BOOT_BIOS" "$install_target_disk"
    fi
    x::install_exec sgdisk -n2:0:0 -t2:8300 -c2:"$(x::install_root_label)" "$install_target_disk"
else
    # Existing partition selected: reuse the ESP already present on the disk
    x::install_progress $(( (X_INSTALL_PERCENTAGE_MIN + X_INSTALL_PERCENTAGE_MAX) / 2 )) \
        "Reusing existing layout on $install_target_disk..."
fi

x::install_exec partprobe -s "$install_target_disk"
x::install_exec udevadm settle

x::install_progress $X_INSTALL_PERCENTAGE_MAX "Partitioning completed."
