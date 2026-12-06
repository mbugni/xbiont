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

The frontend runs unprivileged. Privileged backend requests are re-executed through `pkexec` after request shape and execution mode have been validated. `X_INSTALL_ELEVATED=1` marks the privileged re-entry and prevents recursion.

## Backend protocol

Supported backend requests are `partition`, `boot`, `summary`, and `install`. A request is one JSON object containing only the optional string keys `target`, `boot_mode`, and `execution`.

`execution` defaults to `dryrun`:

- `dryrun` records the operations without mutating the system;
- `physical` performs real changes and is currently allowed only when `X_DISTRO_ID=fedora` and the major `X_DISTRO_VERSION` is `45`.

Here `physical` is an installer execution mode meaning real mutation. It is independent of `X_SYSTEM_RUNTIME=physical`, which describes non-virtualized hardware.

Backend events are newline-delimited JSON objects on stdout. Diagnostics, command output, and dry-run details belong on stderr or in the log, never in stdout. Event types are:

| Event type  | Purpose                                          |
| ----------- | ------------------------------------------------ |
| `targets`   | Available disks and partitions                   |
| `boot`      | Boot-mode choices and the default selection      |
| `plan`      | Installation preview, constraints, and warnings  |
| `progress`  | Progress percentage and user-facing step message |
| `command`   | Command or file-write operation being performed  |
| `error`     | Structured failure code and message              |
| `completed` | Final success state and execution mode           |

Malformed, incomplete, or unsupported output is a protocol failure. The frontend must fail closed rather than inferring missing data.

## Safety rules

- validate request shape and execution mode before requesting authorization;
- revalidate target and boot selections before any target mutation;
- keep `dryrun` as the default and make it exercise validation and command construction;
- emit every mutating command through `x::install_exec` or `x::install_write_file`;
- treat empty command arguments as internal scripting errors, including in dry-run mode;
- redirect real command output away from stdout so the JSON stream remains machine-readable;
- return meaningful nonzero statuses for validation, authorization, and step failures;
- do not continue after a failed installation step.

## Installation pipeline

The install request executes these steps in order:

```text
partitioning → formatting → mounting → copying → configuration → boot-setup → post-installation
```

Each step runs in its own subshell. Therefore shell variables do not propagate from one step to the next. UUIDs and other cross-step state are persisted explicitly through `X_INSTALL_STATE_FILE` using `x::install_state_set` and `x::install_state_load`.

The ordering is intentional: storage layout, fstab, and regional configuration are completed before bootloader setup so `kernel-install`, GRUB, and initramfs regeneration see the final target state.

## Target-system invariants

- `/etc/fstab` is generated deterministically from the captured target layout.
- Regional settings selected during the live phase are copied from the running live system, not from the immutable image.
- `/etc/plasma-setup-done` is removed so live regional completion does not suppress installed personal setup.
- Live-only polkit and sudoers privilege exceptions are excluded from the target copy.
- A fresh target machine ID is created before `kernel-install` and `grub2-mkconfig`, because BLS entry names embed it.
- `/var/lib/dbus` is created when necessary before linking `var/lib/dbus/machine-id` to `/etc/machine-id`; distributions using `dbus-broker` do not necessarily create that compatibility directory.
- `/etc/kernel/cmdline` owns the root filesystem arguments.
- `GRUB_CMDLINE_LINUX` contains only supplementary boot options; it must not duplicate `root=... ro`.
- Copied BLS entries from the live image are removed and recreated for the target machine ID and kernel versions.
- The target initramfs is regenerated after all target configuration is in place, replacing the copied live-boot initramfs.
- SELinux contexts are restored on the copied target filesystems, excluding the FAT EFI System Partition.
- Target filesystems are unmounted in reverse mount order, including the target root itself.
- Installation logs and the live-boot journal are preserved under the target's `/var/log/xbiont/` for troubleshooting.
