#!/usr/bin/bash
#
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (c) 2026 Massimiliano Bugni
#
# functions: common calls for installer tool

x::install_check_cancel() {
    local exit_code=$1
    if [ $exit_code -ne 0 ]; then
        exit $exit_code
    fi
}

x::install_log() {
    # stdout carries JSON events, so diagnostics go to stderr
    x::log_info "$@" >&2
}

x::install_progress() {
    jq -cn --arg step "${X_INSTALL_STEP:-}" --argjson percent "$1" --arg message "$2" '{type:"progress",step:$step,percent:$percent,message:$message}'
}

x::install_error() {
    jq -cn --arg code "$1" --arg message "$2" '{type:"error",code:$code,message:$message}'
}

# ERR trap handler: reports the failing install step when inside the
# install pipeline, a generic backend failure otherwise
x::install_on_error() {
    if [ -n "${X_INSTALL_STEP:-}" ]; then
        x::install_error step_failed "Install step '$X_INSTALL_STEP' failed"
    else
        x::install_error backend_failure "Backend request failed"
    fi
}

x::install_exec() {
    # Record every command for the frontend log, then run it unless the
    # execution mode is 'dryrun' ('physical' runs for real). Command
    # output must not pollute the JSON event stream, so it is
    # redirected to stderr.
    jq -cn --args '$ARGS.positional | {type:"command",argv:.}' -- "$@"
    # An empty argument is always a scripting bug (device paths, flags and
    # literals are never empty): refuse before the tool fails obscurely —
    # in dryrun too, so the preview surfaces it instead of the real run
    local arg
    for arg in "$@"; do
        if [ -z "$arg" ]; then
            x::install_error internal_error "Empty command argument in: $*"
            return 1
        fi
    done
    if [ "$X_INSTALL_EXECUTION" = dryrun ]; then
        x::install_log "dryrun: $*"
        sleep 0.1
        return 0
    fi
    x::install_log "exec: $*"
    "$@" >&2
}

x::install_write_file() {
    # Write stdin to a file in the target; logged like a regular command.
    local path=$1
    local content
    content=$(cat)
    if [ "$X_INSTALL_EXECUTION" = dryrun ]; then
        x::install_exec tee "$path"
        return 0
    fi
    jq -cn --arg path "$path" '{type:"command",argv:["tee",$path]}'
    x::install_log "write: $path"
    printf '%s' "$content" > "$path"
}

x::install_set_password() {
    # Set a user password inside the target. The secret is fed to chpasswd
    # on stdin and never appears as a command argument, so it cannot reach
    # command events, the dry-run record, the frontend log, or the
    # installation provenance preserved in the target.
    local username=$1 password=$2
    jq -cn --arg root "$X_INSTALL_TARGET_ROOT" '{type:"command",argv:["chpasswd","--root",$root]}'
    if [ -z "$username" ] || [ -z "$password" ]; then
        x::install_error internal_error "Empty user or password for chpasswd"
        return 1
    fi
    x::install_log "set password for $username"
    if [ "$X_INSTALL_EXECUTION" = dryrun ]; then
        return 0
    fi
    printf '%s:%s\n' "$username" "$password" | chpasswd --root "$X_INSTALL_TARGET_ROOT" >&2
}

# True when the image provides a locale: 'locale -a' spells encodings as
# '.utf8' while KDE records them as '.UTF-8', so names are normalized
x::install_locale_supported() {
    local wanted=${1,,}
    wanted=${wanted/.utf-8/.utf8}
    locale -a 2>/dev/null | grep -qiFx "$wanted"
}

# 'physical' execution (real changes) is currently allowed only on
# Fedora 45; every other distro stays 'dryrun'-only
x::install_physical_allowed() {
    [ "${X_DISTRO_ID:-}" = "fedora" ] && [ "${X_DISTRO_VERSION%%.*}" = "45" ]
}

# State shared between install steps (each step runs in its own subshell,
# so values like filesystem UUIDs are persisted through a state file).
x::install_state_load() {
    x::export_with_default 'X_INSTALL_STATE_FILE' "/tmp/xbiont-install-state.env"
    [ -r "$X_INSTALL_STATE_FILE" ] && source "$X_INSTALL_STATE_FILE"
    return 0
}

x::install_state_set() {
    x::export_with_default 'X_INSTALL_STATE_FILE' "/tmp/xbiont-install-state.env"
    printf '%s=%q\n' "$1" "$2" >> "$X_INSTALL_STATE_FILE"
}

# Resolve a block, dm or loop device to the physical disk it lives on.
# The chain is walked through sysfs because it is tool-agnostic: 'slaves'
# for device-mapper stacks, the 'partition' attribute for partitions, and
# 'loop/backing_file' for loops — this last step is how a file-mapped ISO
# (Ventoy, loopback loaders) resolves to the disk hosting the ISO file.
# Produces no output when the chain ends without reaching a disk.
# Every resolution fact and every mid-chain bail is logged to stderr, so
# a post-mortem shows exactly what each candidate became or where the
# chain broke; non-device inputs (e.g. 'overlay') stay silent.
# NOTE: backend requests run under 'set -eE -o pipefail', so every
# substitution whose command may legitimately fail (missing sysfs nodes,
# unmatched findmnt lookups) must be guarded — an unguarded failure would
# fire the ERR trap and turn a probing miss into a backend error.
x::install_source_disk() {
    local input=$1 dev sys child backfile type majmin has_slaves found=
    # Breadth-first walk of the dependency chain: a device-mapper device may
    # fan out to several slaves (a snapshot's origin and COW store, mirrored
    # media), and every reachable disk is part of the live media
    local queue=("$1") visited=':'
    while ((${#queue[@]})); do
        dev=${queue[0]}
        queue=("${queue[@]:1}")
        # Map the node to its sysfs entry through the device number: a
        # device node may carry an arbitrary name (/dev/ventoy is dm-0),
        # and non-device sources have no number at all
        majmin=$(stat -L -c '%Hr:%Lr' "$dev" 2>/dev/null || true)
        [ -n "$majmin" ] || continue
        sys=$(readlink -f "/sys/dev/block/$majmin" 2>/dev/null || true)
        [ -n "$sys" ] && [ -d "$sys" ] || continue
        case $visited in
            *":${sys}:"*) continue ;;
        esac
        visited+="${sys}:"
        if [ -d "$sys/loop" ]; then
            backfile=$(head -n1 "$sys/loop/backing_file" 2>/dev/null || true)
            backfile=${backfile% (deleted)}
            if [ -z "$backfile" ]; then
                x::log_warn "live source: $input: $dev has no backing file" >&2
                continue
            fi
            dev=$(findmnt -nro SOURCE -T "$backfile" 2>/dev/null | head -n1 || true)
            if [ -z "$dev" ]; then
                x::log_warn "live source: $input: backing file $backfile is not on a mounted filesystem" >&2
                continue
            fi
            queue+=("$dev")
            continue
        fi
        # Every block device has a slaves/ directory — only entries inside
        # it mark a device-mapper dependency, not the directory itself
        has_slaves=
        for child in "$sys"/slaves/*; do
            [ -e "$child" ] || continue
            queue+=("/dev/$(basename "$child" 2>/dev/null || true)")
            has_slaves=1
        done
        [ -n "$has_slaves" ] && continue
        if [ -f "$sys/partition" ]; then
            queue+=("/dev/$(basename "$(readlink -f "$sys/.." 2>/dev/null)" 2>/dev/null || true)")
            continue
        fi
        type=$(lsblk -dnlo TYPE "$dev" 2>/dev/null || true)
        if [ "$type" = 'disk' ]; then
            x::install_log "live source: $input resolved to disk $dev"
            printf '%s\n' "$dev"
            found=1
        else
            x::install_log "live source: $input chain ended at $dev (type '${type:-unknown}', not a disk)"
        fi
    done
    [ -n "$found" ] || [ -z "$input" ] \
        || x::install_log "live source: $input chain ended at an unresolvable step"
}

# Physical disks hosting the live media itself — offered neither as
# whole-disk targets nor through any of their partitions. The device
# backing the running root filesystem is the live media by definition;
# the still-mounted media filesystems (ISO9660/UDF/squashfs) bridge to
# the physical disk when the root chain crosses an unmountable hop,
# and the kernel command line's root= locators are the last resort.
x::install_live_disks() {
    local devices=()
    local source dev arg value resolved

    # The running root is the live media by definition
    source=$(findmnt -nro SOURCE / 2>/dev/null | head -n1 || true)
    case $source in
        /dev/*) devices+=("$source") ;;
    esac

    # Live-media filesystems still mounted: the initramfs keeps the ISO
    # volume mounted even after the image's own mounts (squashfs,
    # live-base) are released, making it the bridge to the physical disk
    # when the root chain crosses an unmountable hop
    while read -r source; do
        case $source in
            /dev/*) devices+=("$source") ;;
        esac
    done < <(findmnt -t iso9660,udf,squashfs -nro SOURCE 2>/dev/null)

    # The loader's own root= declaration; CDLABEL is a dracut locator
    # resolved through the block-id cache like the initramfs does
    while read -r arg; do
        value=''
        case "$arg" in
            root=live:*) value=${arg#root=live:} ;;
            root=/dev/*|root=LABEL=*|root=CDLABEL=*|root=UUID=*|root=PARTUUID=*) value=${arg#root=} ;;
        esac
        [ -n "$value" ] || continue
        case "$value" in
            /dev/*) dev=$value ;;
            CDLABEL=*) dev=$(blkid -L "${value#CDLABEL=}" 2>/dev/null || true) ;;
            *) dev=$(findfs "$value" 2>/dev/null || true) ;;
        esac
        [ -n "$dev" ] && devices+=("$dev")
    done < <(tr ' ' '\n' < /proc/cmdline 2>/dev/null)

    local resolved
    # Probing is best-effort: clear the ERR trap inside the resolution
    # subshell so an unexpected failure degrades to partial output or
    # 'none detected' instead of emitting a protocol error as data
    resolved=$(trap - ERR; for dev in "${devices[@]}"; do
        x::install_source_disk "$dev"
    done | sort -u || true)
    # The resolved set — or its absence — is the safety-relevant fact a
    # post-mortem needs: an empty list here means no exclusion applied
    if [ -n "$resolved" ]; then
        x::install_log "live media disks: ${resolved//$'\n'/, }"
    else
        x::install_log "live media disks: none detected"
    fi
    printf '%s\n' "$resolved"
}

x::install_targets() {
    local live_disks live_list
    # The exclusion list is data: nothing but device paths may enter it,
    # so error objects are filtered and a probing failure degrades to an
    # empty — and visible — list rather than a protocol error
    live_list=$(trap - ERR; x::install_live_disks | grep -v '^{' || true)
    live_disks=$(printf '%s' "$live_list" | jq -Rn '[inputs]')
    if [ -n "$live_list" ]; then
        x::install_log "install targets: excluding live media disks and their partitions: ${live_list//$'\n'/, }"
    else
        x::install_log "install targets: no live media exclusion applied"
    fi
    lsblk --json --list --bytes --paths --exclude 7,11 \
        --output NAME,SIZE,TYPE,PARTTYPE,PTTYPE,MOUNTPOINTS,LABEL,PARTLABEL,MODEL,FSTYPE,PKNAME \
        | jq --argjson live "$live_disks" -c '{
            type: "targets",
            targets: [.blockdevices[]
                | select(.type == "disk" or .type == "part")
                | select(.name | contains("zram") | not)
                | select(.name as $n | $live | index($n) | not)
                | select(.type == "disk" or
                    ((.pkname as $p | $live | index($p) | not)
                    and ((.mountpoints // []) | map(select(. != null and . != "")) | length) == 0
                    and ((.parttype // "") | ascii_downcase) != "c12a7328-f81f-11d2-ba4b-00a0c93ec93b"))
                | {
                    path: .name,
                    kind: .type,
                    size_bytes: (.size | tonumber),
                    description: (.label // .partlabel // .model // ""),
                    filesystem: .fstype,
                    partition_table: .pttype,
                    parent: .pkname
                }]
        }'
}

x::install_target_type() {
    lsblk -dnlo TYPE "/dev/$X_INSTALL_PARTITION_NAME" 2>/dev/null || true
}

x::install_target_disk() {
    if [ "$(x::install_target_type)" == "disk" ]; then
        echo "/dev/$X_INSTALL_PARTITION_NAME"
    else
        lsblk -dnlo PKNAME "/dev/$X_INSTALL_PARTITION_NAME" 2>/dev/null | sed 's|^|/dev/|' || true
    fi
}

x::install_partition_path() {
    local disk=$1
    local number=$2
    case "$disk" in
    *nvme*|*mmcblk*|*loop*) echo "${disk}p${number}" ;;
    *) echo "${disk}${number}" ;;
    esac
}

x::install_root_partition() {
    if [ "$(x::install_target_type)" == "disk" ]; then
        x::install_partition_path "$(x::install_target_disk)" 2
    else
        echo "/dev/$X_INSTALL_PARTITION_NAME"
    fi
}

x::install_esp_partition() {
    local disk=$(x::install_target_disk)
    lsblk -nlo NAME,PARTTYPE "$disk" 2>/dev/null \
        | awk 'tolower($2) == "c12a7328-f81f-11d2-ba4b-00a0c93ec93b" { print "/dev/" $1; exit }' || true
}

x::install_partition_number() {
    lsblk -dnlo PARTN "$1" 2>/dev/null | tr -d '[:space:]' || true
}

# Filesystem and GPT label identifying the installed system release,
# e.g. ROOT_FC45, so multiple installations on the same disk stay
# distinguishable. Callers truncate the label to the filesystem limit
# (xfs 12, ext4 16 bytes).
x::install_root_label() {
    printf 'ROOT_%s\n' "$(x::distro_code)" | tr '[:lower:]' '[:upper:]'
}

# ESP label (GPT entry and FAT volume): a fixed name is used because the
# ESP is shared by all installations on the disk, unlike the root label
x::install_esp_label() {
    echo 'BOOT_ESP'
}

# Mountpoint of the live image, if already mounted by the live system.
# The canonical device name is tried first; when the live root is an
# overlay, its first lowerdir is the mounted image even if the backing
# device is named differently, and a plain squashfs mount is the last
# resort.
x::install_live_mount() {
    local mount
    mount=$(findmnt -nro TARGET -S "$X_INSTALL_LIVE_IMAGE" 2>/dev/null | head -n1 || true)
    if [ -z "$mount" ]; then
        mount=$(findmnt -nro OPTIONS / 2>/dev/null | tr ',' '\n' \
            | sed -n 's/^lowerdir=//p' | cut -d: -f1)
        { [ -n "$mount" ] && [ -d "$mount" ]; } || mount=''
    fi
    if [ -z "$mount" ]; then
        mount=$(findmnt -t squashfs -nro TARGET 2>/dev/null | head -n1 || true)
    fi
    x::install_log "live mount: ${mount:-none}"
    printf '%s\n' "$mount"
}

# Kernel versions available on a filesystem root (e.g. the installed target
# or the mounted live image), excluding rescue entries
x::install_kernel_versions() {
    local roots=("$1")
    local live_mount=$(x::install_live_mount)
    [ -n "$live_mount" ] && roots+=("$live_mount")
    local root image
    for root in "${roots[@]}"; do
        for image in "$root"/boot/vmlinuz-*; do
            [ -e "$image" ] || continue
            case "$image" in
            *-rescue-*|*-rescue) continue ;;
            esac
            basename "$image" | sed 's/^vmlinuz-//'
        done | sort -u
        [ -n "$(compgen -G "$root/boot/vmlinuz-*")" ] && return 0
    done
    return 0
}

# True when the live SELinux config was recreated at boot before the policy
# was loaded — the signature of a label-agnostic boot chain (e.g. Ventoy's
# pre-pivot hook) rewriting SELINUX= to permissive on the live root. Every
# image file carries a context, so an unlabeled live config can only be a
# runtime recreation; a labeled permissive file is deliberate image
# configuration, not tampering. $1: live config path, $2: copied target path.
x::install_selinux_config_tampered() {
    local live_config=$1 target_config=$2
    [ -f "$live_config" ] \
        && [[ $(ls -Zd "$live_config" 2>/dev/null) == *:unlabeled_t:* ]] \
        && grep -q '^SELINUX=permissive' "$target_config"
}
