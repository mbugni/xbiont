# How Xbiont Works

Xbiont is a framework for building Linux meta-distributions using the Kiwi NG tool. It is designed to be a lightweight, secure, and reliable system for desktop computers.

## Architecture

Xbiont is a collection of tools and metadata that allow you to create custom Linux systems based on different [supported distributions](../README.md#supported-distributions). The [Kiwi NG](https://osinside.github.io/kiwi/) tool allows you to define the base image, the packages to be installed, and the configuration files to be included in the image. The image is built using [Podman](https://podman.io/) to create a live system.

Xbiont provides a set of predefined configurations and recipes included in the image that help to build a Linux system tailored to human needs.

Xbiont is designed to be a [symbiotic relationship](../README.md#the-biological-metaphor) between the system components and the user, where:

- The Linux distribution provides the foundation
- Xbiont acts as a distributed nervous system that coordinates and configures the components
- The [environment](./environment.md) provides DNA facts and execution context for the symbiont to drive reactions

The biological metaphor is a guideline and source of inspiration, not an implementation manual. It encourages simple local reactions, self-correction, resilience, and controlled adaptation; the actual engineering contract remains defined by executable behavior and verification.

Variables can be set at build time or at runtime: in most cases they are automatically detected from the system.

Main Xbiont components are:

- **Triggers**: events that trigger the execution of specific actions or scripts.
- **Actionables**: Bash scripts that perform specific tasks to react to triggers.
- **Tools**: tools that provide specific functionality for end users.

### Triggers

Triggers are usually system events that can be captured by systemd units (services, timers, etc.).
Sometimes triggers can be fired by hooks provided by a desktop environment or other system components.
Triggers are injected into the system during the [build process](./lifecycle.md).

### Command dispatcher

Actionables run as:

```bash
xbiont <service> <request> [NAME=VALUE ...]
```

Tools run as:

```bash
xbiont run <tool> [NAME=VALUE ...]
```

The dispatcher resolves `X_PULSE_DIR` and `X_CORE_DIR` from the real executable path, so symlinking `root/usr/bin/xbiont` does not relocate the payload. Additional `NAME=VALUE` arguments are exported before execution. The dispatcher then loads the core modules, selects `command/<service>/<request>` or `tool/<tool>` under `root/usr/libexec/xbiont`, and requires an executable `action@run.sh` entry point.

### Actionables

Actionables are Bash scripts that perform specific tasks in reaction to triggers. They are organized in a hierarchical `service/request` structure under [`root/usr/libexec/xbiont/command`](../root/usr/libexec/xbiont/command).

Like systemd unit templates, conditional scripts use the `<action>@<condition>.sh` convention, where `action` is the *what* part of the request and `condition` is the *when* part. The default entry point is `action@run.sh`; it explicitly lists the conditional scripts in the required order.

Each conditional activation is sourced in its own subshell. Core variables/functions and executable modules from the actionable's `module/` directory are reloaded for every activation. Consequently:

- parent shell variables are copied into each activation subshell;
- exported parent inputs additionally survive external process boundaries;
- variables set inside a conditional activation do not propagate back or sideways;
- values produced by one step for another require explicit external state, normally a state file;
- executable bits are part of the execution contract because activation and module loading test `-x`.

Keep ordering explicit in the entry point. Do not rely on accidental shell state, filesystem ordering, or side effects from unrelated scripts.

Xbiont variables are prefixed with `X_`; DNA variables are the subset that describe immutable system, image, machine, distribution, or seat conditions. The `X` convention mimics the double helix of DNA. The exact variable definitions, detection sources, operational-prefix distinctions, and discipline belong to the [environment documentation](./environment.md).

### Tools

Tools provide specific functionality for end users. They can combine an interactive interface (CLI or GUI) with backend scripts that perform the actual work. They are organized under [`root/usr/libexec/xbiont/tool/<tool>`](../root/usr/libexec/xbiont/tool). Like actionables, tools can source common `functions.sh` and `variables.sh` from their `module/` directory.

A tool that supports a user interface must behave like a local API, following the pattern of modern CLI tools:

- machine-readable output on stdout;
- human diagnostics on stderr or in logs;
- meaningful exit statuses;
- preview or dry-run mode for destructive workflows;
- newline-delimited JSON objects for streaming protocols;
- one well-formed JSON document for single-result structured output.

Never mix diagnostics into a machine-readable stdout stream. The [Xbiont installer](./installer.md) is the canonical example of this protocol separation.

## Logging and output

The default log mode is `file`. Root executions write to `/var/log/xbiont/<service>-<request>.log`; unprivileged executions write to `${XDG_STATE_HOME:-$HOME/.local/state}/xbiont/<service>-<request>.log`. For the installer tool this is normally `run-installer.log`.

`X_ACTIONABLE_LOG_MODE` supports `file`, `split`, and `passthrough`; the exact values are documented in the [environment documentation](./environment.md#execution-output-control). `split` exists for structured stdout protocols: stdout is logged while stderr remains separate for protocol consumers and diagnostics.

Normal progress and warnings must be compact single-line messages. Avoid repeated success noise, environment dumps, secrets, binary payloads, and long multi-line output. `x::log_error` emits the full environment and stack, so reserve it for unexpected fatal defects; use concise validation or protocol errors for expected failures.

There are no verbosity levels: the default log must already explain what the system did. Safety-relevant decisions therefore log their outcome as one fact line — a resolved device chain, an excluded disk, a skipped relabel, a kept package with the reason — and anomalous mid-chain bails (a real device whose chain cannot be walked) log a warning with the step that failed. Purely inapplicable preconditions (absent package, wrong lifecycle) stay silent. The contract: a post-mortem reading of the log alone should show what each detection or guard decided, without running anything again.

## Implementation

Xbiont is implemented mostly as systemd units and Bash scripts. This structure is intended to provide consistent and portable behavior across different distributions. Scripts are small and readable, and use standard portable system commands provided by the initial lifecycle phase. Ease of use and system robustness take precedence over clever or abstract implementations.

Implementation follows these rules:

- prefer small conditional scripts with one responsibility over large scripts with nested global cases;
- keep distro-, lifecycle-, machine-, and desktop-specific behavior independent and locally verifiable;
- respect each distribution's role: Debian 12/13 and CentOS 10 provide long-term stability, Fedora validates platform evolution, and Debian 11 retains legacy-hardware support;
- do not introduce a global abstraction when a small conditional script is sufficient;
- share code in a module only when it is genuinely reused;
- verify actual system conditions rather than inferring them from names, package presence, or completion markers;
- distinguish system-managed, distribution-managed, user-managed, and transient state; do not treat deliberate user customization as damage to be repaired;
- make boot-time and maintenance steps idempotent;
- validate input as early as possible before privilege elevation, and always before destructive operations or cross-filesystem changes;
- preserve explicit failure boundaries: fail early, return a useful nonzero status, and avoid partially hidden side effects;
- minimize dependencies: for each requirement within a target environment, select one canonical solution and reuse it instead of adding parallel stacks;
- preserve graphical platform consistency: KDE is the primary desktop platform and Flatpak is the primary integrated application distribution mechanism for modern graphical systems, while Trinity remains the deliberate legacy-hardware exception;
- treat readability and portability as robustness features, using Bash and standard system tools unless a requirement clearly demands otherwise.

Useful authoritative checks include `command -v`, `test -x`, `getent`, `id`, `systemctl show`, `findmnt`, `lsblk`, native package-manager queries, `/etc/os-release`, `/proc/cmdline`, and DMI/sysfs files.

Actionables should be homeostatic for state they own: each execution must converge that state toward the desired state instead of assuming a pristine or uninterrupted sequence. Completion markers are hints, not authoritative proof; actionables should verify effective state — such as existing users, files, services, or configuration — before deciding whether work is required. This makes repeated execution safe after interruptions, partial failures, image-copying operations, and lifecycle transitions. Homeostasis is balanced stability, not stagnation: adaptation and evolution are introduced through controlled, verifiable convergence changes. User-managed customization is outside this convergence boundary unless ownership has explicitly been assigned to Xbiont.
