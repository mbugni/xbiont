# The symbiont lifecycle

For each lifecycle stage, the symbiont provides a specific set of profiles and features.
The stage can be customized by setting the [environment variables](./environment.md).

## Set up the symbiont source

Clone the project and create an accessible link to the main program:

```shell
git clone https://gitlab.com/mbugni/xbiont.git xbiont
mkdir -p ~/bin
ln -s "$PWD/xbiont/root/usr/bin/xbiont" ~/bin/xbiont
```

## Build the image (creating the digital life)

### Generate the image template (genetic instructions)

```shell
xbiont image template
```

It creates a folder named `template` inside the `image` directory of the current working directory (i.e. `$(pwd)/image/template`).
If you don't specify any distribution, it will use the current one (if supported).
To prepare an image for a specific distribution, set the environment variables:

```shell
xbiont image template X_DISTRO_ID=fedora X_DISTRO_VERSION=45
```

See the [environment documentation](./environment.md#supported-distributions-and-architectures) for the exact distribution variable mapping.

### Build the image (digital organism genesis)

The build process creates a reusable local container named `xbiont:<distro-code>-<platform>` (e.g. `xbiont:fc45-x86_64`, `xbiont:deb13-x86_64`) using the instructions from the `template` folder generated in the previous step.

To see created containers:

```shell
sudo podman images
```

The container acts as prebiotic soup, providing the environment for the digital organism to grow.

To build the live image run:

```shell
xbiont image build
```

All outputs are created in the `image` folder of the current working directory: the build artifacts under `image/build` and the `.iso` image under `image`.

You can specify the interaction platform and locale to build for:

```shell
xbiont image build X_SEAT_PLATFORM=Workstation X_SEAT_LOCALE=en_US
```

See the [environment variables](./environment.md) documentation for more information about supported platforms and locales.

### Image setup invariants

Kiwi NG `config.sh` invokes `xbiont image setup` inside the image root. Image setup derives seat and profile facts from the Kiwi environment and converges system, network, seat, desktop, repository, and finalization scripts.

Fedora and CentOS disable weak dependencies in the installed image configuration; Debian 13 also disables APT recommendations. Therefore any functionally required package must be explicit in Kiwi XML even if the distribution normally installs it through a weak dependency.

Generated images must not contain machine-specific identity or entropy. `/etc/machine-id` is emptied and `/var/lib/systemd/random-seed` is removed during image setup; runtime recreation is expected. On SELinux distributions, image setup also relabels `/etc`: files written after package installation — such as `/etc/selinux/config` — would otherwise reach the image without a context and cause AVC denials at first boot.

## Use the image (spreading the digital life)

You can use a tool like [Ventoy](https://www.ventoy.net/) to build multiboot USB devices, or simply transfer the image to a single USB stick using the `dd` command:

```shell
sudo dd if=/path/to/xbiont.iso of=/dev/sdX status=progress conv=fsync
```

Adjust the image path and replace `/dev/sdX` with the whole USB device, not a partition. You can also use virtualization software like [Virt-Manager](https://virt-manager.org) or [QEMU](https://www.qemu.org/) to run the image directly.

## Boot and install the system

Decisions are made at the right time and only once: localization is embedded in the image at build time, while storage, boot mode, and the main user account are configured during installation. The live session needs no setup wizard; regional preferences can be adjusted there through the standard system settings.

### Live session

At live boot, `xbiont-system-setup.service` prepares the system before the display manager starts. It creates or verifies the `liveuser` account, applies seat settings, and configures display-manager autologin.

The regional choices made in the live session belong to the live system and are inputs for installation; they must not mark the installed system as already configured.

`xbiont-session-setup.service` is a systemd user service tied to the graphical session. It detects the actual desktop session rather than assuming Plasma or Trinity.

### Disk installation

The live session provides an installer launcher. Fedora 44 and 45 use the Xbiont installer; Fedora 43 (end-of-life) and CentOS 10 use Anaconda, while Debian uses Calamares. The Xbiont installer validates request data before requesting elevation, revalidates the target, boot, and account selections before mutation, presents the destructive operation plan before execution, copies the live image, writes storage configuration, propagates regional settings, creates the main user account, and installs or regenerates bootloader artifacts.

The native installer's protocol, step ordering, and storage invariants are documented in the [installer documentation](./installer.md).

### First installed boot

The installed system boots directly to the display-manager greeter with no setup phase: the main user account is created during installation and every other setting is adjusted through the standard system settings.

### zram setup

`xbiont-zram-setup.service` runs `xbiont zram setup` when started and `xbiont zram reset` when stopped. Sizing depends on memory, CPU count, and whether the system is live. Because the device may still be settling right after `modprobe`, configuration is verified stepwise — udev settle, configured-state check, then swap activation — with bounded retries; activation is claimed only when the swap is actually on, and a persistent failure exits nonzero instead of logging a false success. Reset applies the same discipline: the stop-time `swapoff`/`zramctl --reset` sequence tolerates the transient EBUSY window of post-swapoff udev reprobing with bounded retries, and reports deactivation only when the device is out of the swap table and back in its initial state. Manual re-run while the zram device is active is not fully idempotent; the gap is documented in the [development documentation](./development.md#known-legacy-gaps).

### Maintenance and cleanup

`xbiont-system-cleanup.timer` starts cleanup after boot and then weekly. Cleanup runs only on installed systems, and each removal must verify the guards applicable to it. Package presence is checked before package removal.

Cleanup removes image-build residues, live-boot support, and distribution-specific installation residues that are no longer required. It is not a general user-data cleanup mechanism. On physical machines, virtual-machine guest agents are removed; on virtual machines they are retained.

Package ownership is not explicitly tracked: cleanup cannot distinguish an image-installed package from a later deliberate user reinstall. This ownership gap is documented in the [development documentation](./development.md#known-legacy-gaps).
