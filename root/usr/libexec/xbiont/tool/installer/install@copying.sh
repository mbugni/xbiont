#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# tool/installer/install@copying: copy the live system to the target system

x::install_progress $X_INSTALL_PERCENTAGE_MIN "Copying the live system to the target..."

# Mount the squashfs image containing the original root filesystem;
# the source is always unmounted on exit, even on failure.
# When the canonical image device does not exist but the live system
# already mounted the image under another name (e.g. an overlay
# lowerdir), that mount is used directly as the copy source.
live_image_ready=0
if [ "$X_INSTALL_EXECUTION" != dryrun ] && [ ! -b "$X_INSTALL_LIVE_IMAGE" ]; then
    live_mount=$(x::install_live_mount)
    if [ -n "$live_mount" ] && [ -d "$live_mount" ]; then
        X_INSTALL_LIVE_SOURCE=$live_mount
        live_image_ready=1
    fi
fi
if [ "$live_image_ready" = 0 ]; then
    x::install_exec mkdir -p "$X_INSTALL_LIVE_SOURCE"
    if [ "$X_INSTALL_EXECUTION" != dryrun ]; then
        trap 'umount -l "$X_INSTALL_LIVE_SOURCE" 2>/dev/null || true' EXIT
    fi
    x::install_exec sync
    x::install_exec mount -o ro "$X_INSTALL_LIVE_IMAGE" "$X_INSTALL_LIVE_SOURCE"
fi

# -x stays on the live filesystem, and --no-inc-recursive computes the
# transfer total up front so progress reporting is meaningful.
# Excludes: API filesystems, machine identity, bootloader content that is
# rewritten by the boot-setup step, and paths that fail on KIWI-built
# images (security.selinux xattrs) which are re-copied below without them.
rsync_excludes=(
    --exclude='/dev/' --exclude='/proc/' --exclude='/sys/' --exclude='/run/' --exclude='/tmp/*'
    --exclude='/boot/*rescue*' --exclude='/boot/loader/' --exclude='/boot/efi/'
    --exclude='/etc/machine-id' --exclude='/etc/machine-info'
    --exclude='/boot/grub2/' --exclude='/etc/sysconfig/' --exclude='/usr/lib/grub/'
    # Live-only privilege files must never reach the installed system
    # (see privilege-escalation-analysis.md)
    --exclude='/etc/polkit-1/rules.d/xbiont.rules' --exclude='/etc/sudoers.d/*xbiont*'
)
# Only progress2 reaches stdout: per-file listing levels would just add
# hundreds of thousands of lines to parse and discard.
rsync_args=(-pogAXtlHrDx --stats --info=progress2 --no-inc-recursive)

if [ "$X_INSTALL_EXECUTION" = dryrun ]; then
    x::install_exec rsync "${rsync_args[@]}" "${rsync_excludes[@]}" \
        "$X_INSTALL_LIVE_SOURCE/" "$X_INSTALL_TARGET_ROOT/"
else
    # Parse the progress2 percentage into scaled progress events
    rsync_log=$(mktemp)
    rsync "${rsync_args[@]}" "${rsync_excludes[@]}" \
        "$X_INSTALL_LIVE_SOURCE/" "$X_INSTALL_TARGET_ROOT/" 2>"$rsync_log" \
        | tr '\r' '\n' | while read -r line; do
            # in-shell regex match: a forked sed per line is measurable
            # overhead over hundreds of thousands of progress updates
            [[ $line =~ [[:space:]]([0-9]{1,3})% ]] || continue
            percent=${BASH_REMATCH[1]}
            scaled=$(( X_INSTALL_PERCENTAGE_MIN + percent * (X_INSTALL_PERCENTAGE_MAX - X_INSTALL_PERCENTAGE_MIN) * 80 / 100 / 100 ))
            # progress2 repeats the percentage on every file chunk;
            # emit an event only when it actually changes
            [ "$scaled" != "${last_scaled:--1}" ] || continue
            last_scaled=$scaled
            x::install_progress "$scaled" "Copying the live system to the target ($percent%)..."
        done
    rsync_status=${PIPESTATUS[0]}
    grep 'rsync:' "$rsync_log" >&2 || true
    if [ "$rsync_status" -eq 23 ] && grep -q '\[sender\]' "$rsync_log"; then
        rm -f "$rsync_log"
        x::install_error corrupted_media "The installation media appears to be corrupted"
        exit 1
    elif [ "$rsync_status" -ne 0 ]; then
        rm -f "$rsync_log"
        x::install_error copy_failed "Copying the live system failed (rsync exited with $rsync_status)"
        exit 1
    fi
    rm -f "$rsync_log"
fi

# KIWI fixup: re-copy the excluded paths without xattrs/ACLs; -l keeps
# symlinks (e.g. /etc/sysconfig/selinux) that a plain -rx would drop
for fixup_dir in boot/grub2 etc/sysconfig usr/lib/grub; do
    # In dryrun the source is not mounted: record the command anyway
    [ "$X_INSTALL_EXECUTION" = dryrun ] || [ -d "$X_INSTALL_LIVE_SOURCE/$fixup_dir" ] || continue
    x::install_exec rsync -rxl "$X_INSTALL_LIVE_SOURCE/$fixup_dir/" "$X_INSTALL_TARGET_ROOT/$fixup_dir/"
done

# ESP contents in a separate pass: FAT has no owners, xattrs or links
if [ "$X_INSTALL_BOOT_TYPE" = "UEFI" ] && [ -n "$(x::install_esp_partition)" ]; then
    x::install_exec rsync -rx --exclude='loader/' \
        "$X_INSTALL_LIVE_SOURCE/boot/efi/" "$X_INSTALL_TARGET_ROOT/boot/efi/"
fi

if [ "$live_image_ready" = 0 ]; then
    x::install_exec umount -l "$X_INSTALL_LIVE_SOURCE"
fi

x::install_progress $X_INSTALL_PERCENTAGE_MAX "Live system copied to the target."
