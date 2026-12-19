# Xbiont agent guide

Operational checklist for coding agents. Canonical documents and their ownership boundaries are:

- `README.md` — scope, biological metaphor, condensed distribution overview, and main components;
- `docs/how-it-works.md` — architecture, execution contract, implementation principles, and logging behavior;
- `docs/environment.md` — exact distro variable mappings, defaults, runtime detection, execution controls, and seat matrices;
- `docs/lifecycle.md` — end-to-end image build, live setup, installation, first boot, zram, and cleanup behavior;
- `docs/installer.md` — installer protocol, safety rules, and storage/bootloader invariants;
- `docs/development.md` — verification procedures, debugging guidance, and known legacy gaps.

When documentation and behavior disagree, inspect the executable code and real system state, then correct the inconsistent source. Do not copy large matrices or long procedures into this file.

## Repository facts

- `root/` is the payload installed into generated systems.
- `root/usr/bin/xbiont` is the command dispatcher.
- `root/usr/libexec/xbiont/command/<service>/<request>/` contains actionable commands.
- `root/usr/libexec/xbiont/tool/<tool>/` contains standalone tools.
- `root/usr/libexec/xbiont/module/` contains core shell variables/functions.
- `test/` is an optional local regression tree, currently ignored by git.
- `root/usr/libexec/xbiont/command/image/template/config/` is the source of truth for Kiwi templates. Never edit generated output under a working directory's `image/template` as a substitute for editing these sources. Overlay layering: `console/` applies to every image, `desktop/common/` to shared graphical resources, `desktop/<codename>/<version>/` to desktop-specific ones. Place each resource in the most specific layer that covers it.

## Execution facts agents often get wrong

Actionables run as `xbiont <service> <request> [NAME=VALUE ...]`; tools run as `xbiont run <tool> [NAME=VALUE ...]`.

The dispatcher exports additional `NAME=VALUE` arguments, resolves payload paths from the real executable path, loads core modules, and requires an executable `action@run.sh`.

Conditional scripts are sourced in an explicitly listed order, each in its own subshell. Core and actionable modules are reloaded for every activation. Therefore:

- parent shell variables are copied into each activation subshell;
- exported parent inputs additionally survive external process boundaries;
- variables set inside an activation do not propagate back or sideways;
- values produced by one step for another require explicit external state, normally a state file;
- executable bits are part of the execution contract;
- ordering must be explicit in the entry point.

## Non-negotiable implementation rules

- Prefer small scripts with one responsibility over large scripts with nested global cases.
- Keep distro-, lifecycle-, machine-, and desktop-specific behavior independent and locally verifiable.
- Do not introduce a global abstraction when a small conditional script solves the case.
- Respect distribution roles: Debian 12/13 and CentOS 10 provide long-term stability, Fedora validates platform evolution, and Debian 11 retains legacy-hardware support.
- Make boot-time and maintenance steps idempotent and homeostatic: inspect authoritative state, compare it with desired state, and apply only the missing delta.
- Treat homeostasis as balanced stability, not stagnation; adaptation must be deliberate, controlled, and verifiable.
- Treat completion markers as hints, never as proof. Verify users, files, services, mounts, packages, and configuration directly.
- Distinguish system-managed, distribution-managed, user-managed, and transient state; preserve deliberate user customization rather than treating it as drift.
- Validate input as early as possible before privilege elevation, and always before destructive operations or cross-filesystem changes.
- Fail early with a useful nonzero status; avoid partially hidden side effects.
- Prefer readable Bash and standard portable system tools unless a requirement clearly demands otherwise.
- Minimize dependencies: choose one canonical solution per requirement within a target environment rather than adding parallel stacks.
- Preserve graphical platform consistency: KDE is primary and Flatpak is the primary integrated application mechanism for modern graphical systems; Trinity is only the deliberate legacy exception.

## Variable discipline

DNA variables capture immutable system, image, machine, distribution, or seat facts. They must not carry mutable progress, temporary paths, or workflow state.

Prefixes such as `X_ACTIONABLE_*`, `X_BUILD_*`, `X_TEMPLATE_*`, `X_CONTAINER_*`, and `X_INSTALL_*` are operational contracts rather than DNA facts. Existing installer variables include legacy protocol/state uses; preserve the interface where needed, but do not imitate that pattern in new code. Use lowercase locals or explicit state files for transient data.

Environment overrides are acceptable for tests and diagnostics, but implementation must still verify real system state before changing it.

## Logging and structured output

- Keep normal progress and warnings compact, single-line, and actionable.
- Do not log secrets, binary payloads, environment dumps, or repeated success noise.
- Reserve `x::log_error` for unexpected fatal defects because it emits environment and stack diagnostics.
- UI-supporting backend tools are local APIs: machine-readable stdout, diagnostics on stderr/log output, meaningful exit statuses, and dry-run/preview behavior for destructive flows.
- Streaming protocols use newline-delimited JSON objects; single-result structured output is one well-formed JSON document.
- Never mix diagnostics into machine-readable stdout.

Log locations and mode details are in `docs/how-it-works.md` and `docs/environment.md`.

## Installer safety

Read `docs/installer.md` before changing the installer. Critical constraints:

- `X_INSTALL_EXECUTION` is the only execution-mode input; `physical` is the default, while `dryrun` must be explicitly selected and remain unchanged through completion;
- backend requests and the graphical interface must not override the execution mode;
- `physical` is distro-independent — which installer procedure runs is a launcher concern (`xbiont image install` executor dispatch), not a backend gate;
- validate request shape and the fixed execution mode before pkexec elevation;
- revalidate target and boot selections before mutation;
- route mutations through `x::install_exec` or `x::install_write_file`;
- empty command arguments are internal errors;
- stdout must remain valid newline-delimited JSON even during failures;
- installer steps run in separate subshells, so cross-step state belongs in the explicit state file;
- `/etc/kernel/cmdline` owns root filesystem arguments, while `GRUB_CMDLINE_LINUX` contains only supplementary options;
- unmount target filesystems in reverse mount order, including the target root.

## Lifecycle safety

- Fedora and CentOS disable weak dependencies; Debian 13 disables APT recommendations. Functionally required packages must be explicit in Kiwi XML.
- Generated images must not embed machine-specific identity or entropy.
- Live session state must not leak into an installed target.
- Cleanup must verify lifecycle and the applicable package, user, process, and time guards before each removal.
- zram setup must verify the real zram/swap state before changing it.

## Verification

Use the exact commands in `docs/development.md`. Choose the smallest relevant checks:

- shell change → Bash syntax check;
- Kiwi/XML change → XML parser check and template smoke test when composition changes;
- Python change → `py_compile`;
- installer change → installer regression suite when the local ignored test tree is present, plus dry-run behavior review;
- boot/lifecycle change → inspect the relevant system and user journals;
- every patch → `git diff --check` and whitespace validation.

## Documentation maintenance

Update the canonical document in the same change as behavior. Link to details instead of duplicating them. This file is limited to operational rules and documentation routing for agents.
