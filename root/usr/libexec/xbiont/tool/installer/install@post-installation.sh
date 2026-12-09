#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# tool/installer/install@post-installation: perform additional tasks after installation

x::install_progress $X_INSTALL_PERCENTAGE_MIN "Finalizing the installation..."

# Prepare plasma-setup for the installed first boot (Phase 3). The live
# completion flag must not leak into the target; runtime system setup converges
# the plasma-setup modules before starting it.
x::install_exec rm -f "$X_INSTALL_TARGET_ROOT/etc/plasma-setup-done"

# Preserve installation troubleshooting artifacts in the target: the
# installer command log and the journal of the live installation boot
install_log_file="${X_ACTIONABLE_LOG_DIR:-/var/log/xbiont}/${X_ACTIONABLE_SERVICE:-run}-${X_ACTIONABLE_REQUEST:-installer}.log"
journal_log_file="$X_INSTALL_TARGET_ROOT/var/log/xbiont/run-installer-journal@live.log"
x::install_exec mkdir -p "$X_INSTALL_TARGET_ROOT/var/log/xbiont"
[ -f "$install_log_file" ] && \
    x::install_exec cp "$install_log_file" "$X_INSTALL_TARGET_ROOT/var/log/xbiont/"
x::install_exec sh -c "journalctl -b --no-pager > '$journal_log_file'"

# A live-boot tampered SELinux config must not carry its permissive mode
# into the installed system: restore the shipped enforcing value before the
# relabel below gives the file back its context
target_selinux_config="$X_INSTALL_TARGET_ROOT/etc/selinux/config"
if [ "$X_INSTALL_EXECUTION" = dryrun ] \
    || x::install_selinux_config_tampered /etc/selinux/config "$target_selinux_config"; then
    x::install_log 'SELinux: live config was recreated unlabeled at boot; restoring SELINUX=enforcing in the target'
    x::install_exec sed -i 's/^SELINUX=permissive/SELINUX=enforcing/' "$target_selinux_config"
fi

# Restore SELinux contexts on the copied filesystem. restorecon resolves
# each path literally against the loaded file_contexts, so it must run
# inside the target chroot: from the host, every path below the target
# root silently matches no spec and nothing is relabeled.
# 'dev' is not in the list: until the final unmount it is a bind mount of
# the live devtmpfs, and the persistent directory already carries the
# copied label.
if [ "$X_INSTALL_EXECUTION" = dryrun ] || [ -x "$X_INSTALL_TARGET_ROOT/sbin/restorecon" ]; then
    # FAT filesystems cannot store SELinux contexts: skip a mounted ESP
    restorecon_excludes=()
    if [ "$X_INSTALL_BOOT_TYPE" = "UEFI" ]; then
        restorecon_excludes=(-e /boot/efi)
    fi
    for relabel_dir in boot etc root usr/lib usr/lib64 var/lib var/log; do
        # Missing paths are skipped, like Anaconda's SetContextsTask
        if [ "$X_INSTALL_EXECUTION" != dryrun ] && [ ! -d "$X_INSTALL_TARGET_ROOT/$relabel_dir" ]; then
            x::install_log "relabel: skipping missing /$relabel_dir"
            continue
        fi
        x::install_exec chroot "$X_INSTALL_TARGET_ROOT" restorecon -R "${restorecon_excludes[@]}" "/$relabel_dir"
    done
else
    # Reached only in physical mode with no restorecon in the target
    x::install_log 'Skipping SELinux relabel: restorecon not present in the target'
fi

x::install_exec sync

# Unmount everything under the target in reverse mount order; on failure
# name the device that is still busy
while read -r mount_path; do
    if ! x::install_exec umount -lv "$mount_path"; then
        stuck_device=$(findmnt -nro SOURCE -T "$mount_path" 2>/dev/null | head -n1 || true)
        x::install_error unmount_failed "Unable to unmount $mount_path (device: ${stuck_device:-unknown})"
        exit 1
    fi
done < <(
    if [ "$X_INSTALL_EXECUTION" = dryrun ]; then
        printf '%s\n' \
            "$X_INSTALL_TARGET_ROOT/tmp" \
            "$X_INSTALL_TARGET_ROOT/run" \
            "$X_INSTALL_TARGET_ROOT/sys/fs/selinux" \
            "$X_INSTALL_TARGET_ROOT/sys/firmware/efi/efivars" \
            "$X_INSTALL_TARGET_ROOT/sys" \
            "$X_INSTALL_TARGET_ROOT/proc" \
            "$X_INSTALL_TARGET_ROOT/dev/shm" \
            "$X_INSTALL_TARGET_ROOT/dev/pts" \
            "$X_INSTALL_TARGET_ROOT/dev" \
            "$X_INSTALL_TARGET_ROOT/boot/efi" \
            "$X_INSTALL_TARGET_ROOT"
    else
        findmnt -rn -o TARGET -R "$X_INSTALL_TARGET_ROOT" 2>/dev/null | sort -r
    fi
)

x::install_progress $X_INSTALL_PERCENTAGE_MAX "Installation completed."
