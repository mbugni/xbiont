# Environment variables

Environment variables configure the symbiont at build time or at runtime. Some describe immutable DNA facts; others are operational execution controls. The current lifecycle, machine, distribution, and session influence how DNA facts are expressed.

## Build time variables

These variables are optional and have default values.
They are used to configure the symbiont image during the build process.

| Command          | Variable           | Default                 | Description                            |
| ---------------- | ------------------ | ----------------------- | -------------------------------------- |
| `image template` | `X_DISTRO_ID`      | from `/etc/os-release`  | Distribution to build for              |
| `image template` | `X_DISTRO_VERSION` | from `/etc/os-release`  | Distribution version to build for      |
| `image template` | `X_IMAGE_PLATFORM` | distro-dependent        | CPU architecture (see below)           |
| `image template` | `X_IMAGE_NAME`     | `xbiont-<distro-code>`  | Image name                             |
| `image template` | `X_IMAGE_VERSION`  | current `YY.MM.DD` date | Image version                          |
| `image build`    | `X_SEAT_PLATFORM`  | `Workstation`           | Seat platform to build for (see below) |
| `image build`    | `X_SEAT_LOCALE`    | `en_US`                 | Seat locale to build for (see below)   |

### Advanced template and build execution variables

These variables are operational execution controls rather than DNA facts. They are useful for debugging and partial builds.

| Variable                | Default                         | Description                                                                     |
| ----------------------- | ------------------------------- | ------------------------------------------------------------------------------- |
| `X_TEMPLATE_TARGET_DIR` | `$(pwd)/image/template`         | Generated template directory                                                    |
| `X_BUILD_TARGET_DIR`    | `$(pwd)/image`                  | Build output directory                                                          |
| `X_BUILD_RUNTIME`       | `podman`                        | Build runtime: `podman` or `host`                                               |
| `X_BUILD_COMMAND`       | `system-build`                  | Kiwi operation: `image-info`, `system-prepare`, `system-create`, `system-build` |
| `X_BUILD_PROFILE`       | `<seat-platform>-<seat-locale>` | Kiwi profile selection                                                          |

### Supported distributions and architectures

The [README](../README.md#supported-distributions) contains the condensed user-facing overview. This table is the exact variable mapping used by image templates:

| Distribution | `X_DISTRO_ID` | `X_DISTRO_VERSION` | `X_IMAGE_PLATFORM` |
| ------------ | ------------- | ------------------ | ------------------ |
| Debian 11    | `debian`      | `11`               | `i686`, `x86_64`   |
| Debian 12    | `debian`      | `12`               | `x86_64`           |
| Debian 13    | `debian`      | `13`               | `x86_64`           |
| CentOS 10    | `centos`      | `10`               | `x86_64`           |
| Fedora 43    | `fedora`      | `43`               | `x86_64`           |
| Fedora 44    | `fedora`      | `44`               | `x86_64`           |
| Fedora 45    | `fedora`      | `45`               | `x86_64`           |

CentOS 10 targets the `x86-64-v3` microarchitecture level while using `x86_64` as the `X_IMAGE_PLATFORM` value.

### Supported seat platforms

| Platform      | Description                                                               |
| ------------- | ------------------------------------------------------------------------- |
| `Console`     | Command line only, mainly for testing                                     |
| `Desktop`     | Minimal desktop environment with basic tools                              |
| `Workstation` | Desktop environment with more features like printing and scanning support |

### Supported seat locales

| Locale  | Keyboard/Model | Timezone         | Description             |
| ------- | -------------- | ---------------- | ----------------------- |
| `en_US` | us/pc104       | America/New_York | English (United States) |
| `it_IT` | it/pc105       | Europe/Rome      | Italian (Italy)         |

## Runtime variables

These variables configure the symbiont at runtime. They are automatically detected from authoritative system sources, but they can be overridden by presetting them in the environment before running the `xbiont` command. Overrides are useful for tests and diagnostics; actionables must still verify the real system state before making changes.

| Variable                 | Values                  | Source                             |
| ------------------------ | ----------------------- | ---------------------------------- |
| `X_SYSTEM_LIFECYCLE`     | `live`, `installed`     | `rd.live.image` in `/proc/cmdline` |
| `X_SYSTEM_RUNTIME`       | `virtual`, `physical`   | `systemd-detect-virt`              |
| `X_MACHINE_MANUFACTURER` | lowercase vendor string | DMI `sys_vendor`                   |
| `X_DISTRO_ID`            | distribution ID         | `ID` in `/etc/os-release`          |
| `X_DISTRO_VERSION`       | distribution version    | `VERSION_ID` in `/etc/os-release`  |
| `X_DISTRO_CODE`          | short distribution code (`fc45`, `deb13`, `c10s`) | `x::distro_code` from ID + major version; a preset wins |

Session setup additionally derives the desktop family and major version from the session environment (`XDG_CURRENT_DESKTOP` or `XDG_SESSION_DESKTOP`) before selecting desktop-specific scripts.

## Execution output control

`X_ACTIONABLE_LOG_MODE` controls how actionable output is logged:

| Value         | Behavior                                                                     |
| ------------- | ---------------------------------------------------------------------------- |
| `file`        | Default; stderr is merged into stdout, both are logged and emitted on stdout |
| `split`       | stdout is logged and emitted; stderr remains separate                        |
| `passthrough` | stdout and stderr pass through unchanged; no actionable log file is written  |

## Variable discipline

DNA variables describe immutable system, image, machine, distribution, or seat conditions for the current execution. They must not be repurposed for mutable progress or temporary workflow state. Operational prefixes such as `X_ACTIONABLE_*`, `X_BUILD_*`, `X_TEMPLATE_*`, `X_CONTAINER_*`, and `X_INSTALL_*` are execution contracts rather than DNA facts; in particular, installer step/progress state is legacy protocol state and should not be used as a model for new variables. Use lowercase shell locals or explicit state files for transient data.
