#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# tool/installer/wizard@summary: validate the installation plan

target=$(x::install_targets | jq -c --arg path "/dev/$X_INSTALL_PARTITION_NAME" '.targets[] | select(.path == $path)')
if [ -z "$target" ]; then
    x::install_error invalid_target "Select an eligible storage device"
    exit 1
fi
case "$X_INSTALL_BOOT_TYPE" in
UEFI|MBR|NONE) ;;
*) x::install_error invalid_boot "Select a supported boot mode"; exit 1 ;;
esac
warnings='[]'

# A physical target device must not be in use: check the selected partition,
# or the whole disk and its children for a disk selection. Mounts under our
# own target root are leftovers of previous runs and are cleaned later on.
# Dry-run reports the condition as a warning and continues because it does
# not mutate the target.
install_target_disk=$(x::install_target_disk)
if [ "$(x::install_target_type)" = "disk" ]; then
    busy_devices=$(lsblk -lnpo NAME "$install_target_disk" 2>/dev/null || true)
else
    busy_devices="/dev/$X_INSTALL_PARTITION_NAME"
fi
busy_mount=$(
    for device in $busy_devices; do
        findmnt -rn -o TARGET -S "$device" 2>/dev/null
    done | grep -v "^$X_INSTALL_TARGET_ROOT" | head -n1 || true
)
if [ -n "$busy_mount" ]; then
    if [ "$X_INSTALL_EXECUTION" = "physical" ]; then
        x::install_error target_busy "The selected device is in use (mounted at $busy_mount)"
        exit 1
    fi
    warnings=$(jq -c --arg mount "$busy_mount" '. + [{field:"target",message:"The selected device is in use (mounted at \($mount)); a physical installation would stop here."}]' <<< "$warnings")
fi

# The target must not be the device the live system booted from
boot_source=$(findmnt -nro SOURCE /run/initramfs/live 2>/dev/null | head -n1 || true)
if [ -n "$boot_source" ]; then
    boot_disk=$(lsblk -dnpo PKNAME "$boot_source" 2>/dev/null | head -n1 || true)
    [ -n "$boot_disk" ] || boot_disk="$boot_source"
    if [ "$boot_disk" = "$install_target_disk" ]; then
        x::install_error target_is_live_media "The selected device contains the running live system"
        exit 1
    fi
fi

# The root partition must hold the uncompressed contents of the live image;
# measure it, skipping what does not land on the root partition: API
# filesystems, the ESP content (copied to the EFI partition), and boot
# files that are deleted and regenerated during the install
required_size=''
image_mount=$(x::install_live_mount)
own_mount=''
if [ -z "$image_mount" ] && [ "$(id -u)" -eq 0 ] && [ -b "$X_INSTALL_LIVE_IMAGE" ]; then
    image_mount=$X_INSTALL_LIVE_SOURCE
    mkdir -p "$image_mount" && mount -o ro "$X_INSTALL_LIVE_IMAGE" "$image_mount" && own_mount=1
fi
if [ -n "$image_mount" ] && [ -d "$image_mount" ]; then
    required_size=$(du --bytes --summarize \
        --exclude='dev' --exclude='proc' --exclude='sys' --exclude='run' --exclude='tmp/*' \
        --exclude='boot/efi' --exclude='boot/loader' --exclude='boot/*rescue*' \
        "$image_mount" 2>/dev/null | cut -f1 || true)
elif [ "$X_SYSTEM_LIFECYCLE" = live ]; then
    # No mounted view of the image exists — e.g. dracut-live boots an
    # ext4 live-rw snapshot while live-base stays unmounted. Measure the
    # running root's used space instead: same content plus the small
    # live delta and a few copied-on-disk files, so it overestimates
    # slightly — the safe direction. df needs no read permissions on
    # the files themselves, unlike an unprivileged du of /.
    required_size=$(df --block-size=1 --output=used / 2>/dev/null | tail -n1 | tr -d ' ')
fi
if [ -n "$own_mount" ]; then
    umount -l "$image_mount" 2>/dev/null || true
fi

capacity_size=$(jq -r '.size_bytes - (if .kind == "disk" then 270532608 else 0 end)' <<< "$target")
if [[ "$required_size" =~ ^[0-9]+$ ]]; then
    # Headroom over the pure image size for regenerated initramfs, boot
    # artifacts, filesystem metadata and first-boot writes
    required_size=$(( required_size + required_size * X_INSTALL_SIZE_MARGIN / 100 ))
    if [ "$capacity_size" -lt "$required_size" ]; then
        x::install_error insufficient_space "The proposed root partition is too small for the live image"
        exit 1
    fi
else
    warnings=$(jq -c '. + [{field:"target",message:"Live image size could not be measured; root capacity cannot be verified."}]' <<< "$warnings")
fi

# Boot-mode checks
if [ "$X_INSTALL_BOOT_TYPE" = UEFI ]; then
    if [ ! -d /sys/firmware/efi ]; then
        if [ "$X_INSTALL_EXECUTION" = "physical" ]; then
            x::install_error uefi_runtime_unavailable "UEFI installation requires a live system booted in UEFI mode"
            exit 1
        fi
        warnings=$(jq -c '. + [{field:"boot_mode",message:"The system was not booted in UEFI mode; a UEFI bootloader may not be registered."}]' <<< "$warnings")
    fi
    if [ "$(jq -r .kind <<< "$target")" = part ]; then
        install_esp_partition=$(x::install_esp_partition)
        if [ -z "$install_esp_partition" ]; then
            x::install_error missing_esp "No EFI System Partition found on the target disk"
            exit 1
        fi
        esp_size=$(lsblk -bdnlo SIZE "$install_esp_partition" 2>/dev/null || true)
        if [[ "$esp_size" =~ ^[0-9]+$ ]]; then
            if [ "$esp_size" -lt 67108864 ]; then
                x::install_error esp_too_small "The EFI System Partition is too small (${esp_size} bytes)"
                exit 1
            elif [ "$esp_size" -lt "$X_INSTALL_ESP_SIZE" ]; then
                warnings=$(jq -c --arg esp "$install_esp_partition" '. + [{field:"boot_mode",message:"The EFI System Partition on \($esp) is smaller than the recommended 256 MiB."}]' <<< "$warnings")
            fi
        fi
    fi
elif [ "$X_INSTALL_BOOT_TYPE" = MBR ]; then
    if [ "$(jq -r .kind <<< "$target")" = part ]; then
        # GRUB embeds its core image in a BIOS boot partition (EF02):
        # without one on the disk the MBR install cannot proceed
        if ! lsblk -nlo PARTTYPE "$install_target_disk" 2>/dev/null \
            | grep -qi '21686148-6449-6e6f-744e-656564454649'; then
            x::install_error missing_bios_boot "No BIOS boot partition found on the target disk"
            exit 1
        fi
    fi
fi

if [ "$X_INSTALL_EXECUTION" = "physical" ]; then
    install_warning_prefix="This will"
else
    install_warning_prefix="A real installation would"
fi
install_target_kind=$(jq -r .kind <<< "$target")
install_target_filesystem=$(jq -r '.filesystem // empty' <<< "$target")
install_partition_table=$(jq -r '.partition_table // empty' <<< "$target")
if [ "$install_target_kind" = "disk" ]; then
    if [ -n "$install_target_filesystem" ] || [ -n "$install_partition_table" ]; then
        data_loss=true
        install_warning="$install_warning_prefix erase the selected disk."
    else
        data_loss=false
        install_warning="$install_warning_prefix partition the selected empty disk."
    fi
else
    if [ -n "$install_target_filesystem" ]; then
        data_loss=true
        install_warning="$install_warning_prefix format the selected root partition."
    else
        data_loss=false
        install_warning="$install_warning_prefix format the selected empty partition."
    fi
fi
jq -cn \
    --argjson target "$target" \
    --arg boot "$X_INSTALL_BOOT_TYPE" \
    --arg fs "$X_INSTALL_FS_TYPE" \
    --arg account "$X_INSTALL_USER_NAME" \
    --argjson warnings "$warnings" \
    --arg execution "$X_INSTALL_EXECUTION" \
    --argjson data_loss "$data_loss" \
    --arg warning "$install_warning" \
    '{
        type: "plan",
        target: $target,
        boot_mode: $boot,
        account: $account,
        execution: $execution,
        data_loss: $data_loss,
        filesystem: $fs,
        layout: (if $target.kind == "disk"
            then (if $boot == "UEFI" then "Fresh GPT · 256 MiB ESP · remaining space for root"
                  elif $boot == "MBR" then "Fresh GPT · BIOS boot partition · remaining space for root"
                  else "Fresh GPT · root partition" end)
            else "Format selected partition as root" end),
        warning: $warning,
        warnings: $warnings
    }'
