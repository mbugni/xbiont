# Xbiont installer

The native Xbiont installer lives in `root/usr/libexec/xbiont/tool/installer/`. It currently supports real installation execution only on Fedora 45. The other installation paths are selected through `xbiont image install`: Fedora 43/44 and CentOS 10 use Anaconda, while Debian uses Calamares.

## Architecture

The installer is split into a frontend and a backend:

- `module/wizard_graphical.py` implements the interactive graphical wizard;
- `module/wizard_backend.py` runs backend requests and exposes typed backend events to the frontend;
- `wizard@request.sh` validates and dispatches noninteractive backend requests;
- `wizard@partition.sh`, `wizard@boot.sh`, and `wizard@summary.sh` implement discovery and preview requests;
- `wizard@install.sh` orchestrates the installation pipeline;
- `install@<step>.sh` files implement the individual installation steps.

The frontend runs unprivileged. Privileged backend requests are re-executed through `pkexec` after request shape and execution mode have been validated. `X_INSTALL_ELEVATED=1` marks the privileged re-entry and prevents recursion. The selected execution mode is propagated unchanged through the privileged re-entry.

## Backend protocol

Supported backend requests are `partition`, `boot`, `summary`, and `install`. A request is one JSON object containing only the optional string keys `target` and `boot_mode`; `summary` and `install` requests additionally require a `user` object with the string keys `full_name`, `username`, and `password_b64` (the account password, base64-encoded); a missing `user` is an error in physical mode, while dry-run substitutes a placeholder account so the preview covers the account step without real user data. The account is validated before any authorization is requested: a non-reserved username matching `^[a-z_][a-z0-9_-]{0,31}$`, a full name without `:` or newlines, and a non-empty password without newlines.

Execution is selected exclusively through `X_INSTALL_EXECUTION` when the installer starts and must not be modified by backend requests, installation steps, or the graphical interface. Once selected, the same mode is used through completion:

- `physical` is the default and performs real changes; it is currently allowed only when `X_DISTRO_ID=fedora` and the major `X_DISTRO_VERSION` is `45`;
- `dryrun` records the operations without mutating the system and is available only when explicitly selected through `X_INSTALL_EXECUTION=dryrun`.

Here `physical` is an installer execution mode meaning real mutation. It is independent of `X_SYSTEM_RUNTIME=physical`, which describes non-virtualized hardware. Requests containing an `execution` key are invalid. A non-mutating diagnostic run can be started explicitly with `xbiont run installer X_INSTALL_EXECUTION=dryrun`.

Physical execution rejects a target that is already in use. Dry-run execution reports the same condition as a plan warning but may continue, because it does not mutate the target; this keeps the diagnostic preview usable without relaxing physical-installation safety.

Backend events are newline-delimited JSON objects on stdout. Diagnostics, command output, and dry-run details belong on stderr or in the log, never in stdout. Event types are:

| Event type  | Purpose                                          |
| ----------- | ------------------------------------------------ |
| `targets`   | Available disks and partitions                   |
| `boot`      | Boot-mode choices and the default selection      |
| `plan`      | Installation preview, account, constraints, and warnings |
| `progress`  | Progress percentage and user-facing step message |
| `command`   | Command or file-write operation being performed  |
| `error`     | Structured failure code and message              |
| `completed` | Final success state and execution mode           |

The `plan` event includes a `data_loss` boolean. It is false when the selected partition has no filesystem, or when the selected disk has neither a partition table nor a filesystem written directly to it; the frontend presents those cases as informational rather than dangerous. It remains true when existing data structures would be overwritten.

Malformed, incomplete, or unsupported output is a protocol failure. The frontend must fail closed rather than inferring missing data.

The `targets` event omits loop and optical devices, zram devices, mounted partitions, EFI System Partitions, and the disk hosting the live media itself — neither the disk nor any of its partitions is offered. The device backing the running root filesystem is the live media by definition; when its chain crosses an unmountable hop (for example a released initramfs squashfs), the still-mounted media filesystems (ISO9660/UDF/squashfs) bridge to the physical disk, and the kernel command line's `root=` locators — including the dracut `CDLABEL` convention — are the last resort. Each candidate is resolved up to a physical disk by a breadth-first walk of sysfs dependencies — all device-mapper slaves, partition parents, and loop backing files — covering dd-written media as well as file-based loaders such as Ventoy, where the ISO is a file on the media's own data partition. Every candidate's resolution (or the step where its chain broke) is logged to the diagnostics channel, as is the final excluded-disk set, so an install log always shows what the detection found or why it found nothing.

## Boot configuration

The graphical wizard uses automatic firmware matching by default: UEFI when the live system booted in UEFI mode, otherwise legacy BIOS boot. Manual configuration offers only the mode matching the current firmware plus externally managed boot. On a legacy-booted system, UEFI is not offered because runtime boot-entry registration is unavailable; physical UEFI installation without UEFI runtime services is rejected during validation.

The boot mode affects whole-disk partitioning: UEFI creates an EFI System Partition, while legacy BIOS boot creates a BIOS boot partition. For an existing-partition target, the required helper partition must already exist and is validated during planning.

Before registering a UEFI boot entry, stale NVRAM entries that point at the same loader path (`\EFI\<distro id>\shimx64.efi` on the target ESP) are removed — two entries with the same loader are equivalent whatever their label. Entries on other disks' ESPs are preserved by filtering on the partition UUID.

Known limitation: all same-family installations on one ESP share `grubx64.efi`'s baked-in stub path `EFI/<distro id>/grub.cfg`. Whichever installed system updates its bootloader last rewrites the stub to point at its own root filesystem, moving the effective default boot with it. This is inherent to the upstream shim+grub design (Anaconda behaves identically); real isolation would require a different boot chain, e.g. direct EFI-stub boot.

- validate request shape and the fixed execution mode before requesting authorization;
- revalidate target and boot selections before any target mutation;
- keep `dryrun` non-mutating, make it exercise validation and command construction, and never allow requests or the interface to replace the selected mode;
- emit every mutating command through `x::install_exec` or `x::install_write_file`;
- keep secrets inside the request object on stdin and feed them to target commands through stdin — never as command arguments or environment variables, so they cannot reach command events, logs, the pkexec journal record, or the preserved installation provenance;
- treat empty command arguments as internal scripting errors, including in dry-run mode;
- redirect real command output away from stdout so the JSON stream remains machine-readable;
- return meaningful nonzero statuses for validation, authorization, and step failures;
- do not continue after a failed installation step.

## Installation pipeline

The install request executes these steps in order:

```text
partitioning → formatting → mounting → copying → configuration → account → boot-setup → post-installation
```

Each step runs in its own subshell. Therefore shell variables do not propagate from one step to the next. UUIDs and other cross-step state are persisted explicitly through `X_INSTALL_STATE_FILE` using `x::install_state_set` and `x::install_state_load`.

The ordering is intentional: storage layout, fstab, and regional configuration are completed before bootloader setup so `kernel-install`, GRUB, and initramfs regeneration see the final target state.

## Target-system invariants

- The root filesystem and its GPT partition entry are labeled `ROOT_<distro code>` (e.g. `ROOT_FC45`) via `x::install_root_label`, so multiple installations on the same disk stay distinguishable; the label is truncated to the filesystem limit. The ESP and the legacy BIOS-boot partition carry the fixed labels `BOOT_ESP` and `BOOT_BIOS` instead, since they are shared by all installations.
- `/etc/fstab` is generated deterministically from the captured target layout.
- Regional settings selected in the live session are copied from the running live system, not from the immutable image. The live KDE `kxkbrc` and `plasma-localerc` settings are installed as `/etc/xdg` defaults; a liveuser `LANG` supported by the image is also written to `/etc/locale.conf` for the greeter and console.
- The main user account is created inside the target with `useradd --root` and the sudo-capable group (`wheel`, `sudo` on Debian). The password is set by `x::install_set_password`, which feeds it to `chpasswd` on stdin; it is held in a non-exported variable and never appears as a command argument or in `x::log_error` environment dumps.
- Live-only polkit and sudoers privilege exceptions are excluded from the target copy.
- A fresh target machine ID is created before `kernel-install` and `grub2-mkconfig`, because BLS entry names embed it.
- `/var/lib/dbus` is created when necessary before linking `var/lib/dbus/machine-id` to `/etc/machine-id`; distributions using `dbus-broker` do not necessarily create that compatibility directory.
- `/etc/kernel/cmdline` owns the root filesystem arguments.
- `GRUB_CMDLINE_LINUX` contains only supplementary boot options; it must not duplicate `root=... ro`.
- Copied BLS entries from the live image are removed and recreated for the target machine ID and kernel versions.
- The target initramfs is regenerated after all target configuration is in place, replacing the copied live-boot initramfs.
- SELinux contexts are restored on the copied target filesystems by running `restorecon` inside the target chroot — host-side paths below the target root never match `file_contexts` specs — excluding the FAT EFI System Partition.
- If the live `/etc/selinux/config` was recreated unlabeled at boot — proof of runtime tampering, since every image file carries a context (Ventoy's pre-pivot hook rewrites `SELINUX=` before the policy loads) — the target's `SELINUX=permissive` is restored to `enforcing`; a labeled permissive file is deliberate image configuration and is preserved.
- Target filesystems are unmounted in reverse mount order, including the target root itself.
- Installation logs and the live-boot journal are preserved under the target's `/var/log/xbiont/` for troubleshooting.
