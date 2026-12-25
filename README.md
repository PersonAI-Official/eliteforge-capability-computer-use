**English** · [简体中文](README.zh-CN.md)

# Computer Use Capability Pack

This repository builds and distributes the native Computer Use capability pack for `eliteforge-agent-framework`. It compiles the upstream Cua Rust SDK (`cua-driver-sdk` / `cua-driver-core`) together with the official `cua-driver` skill into a standalone capability pack archive (`.zip`), exposing desktop observation, input, and verification capabilities to any host application built on `eliteforge-agent-framework`.

Hosts only need to install and enable the ZIP via `CapabilityPackManager`—no global `cua-driver` CLI installation or external daemon service is required.

## Relationship Between Framework and Cua

```mermaid
flowchart TD
    Host[Host Application / Agent Runtime] --> FW[eliteforge-agent-framework: CapabilityPackManager, config validation, leases, cancellation]
    FW -->|Framed JSON-RPC over stdio| Server[Native Pack Process: BackendServer / CapabilityBackend]
    subgraph Pack[Computer Use Capability Pack]
        Server --> Tools[framework.tool-provider: computer_* catalog and desktop lock lease]
        Server --> Skills[framework.skills: cua-driver skill catalog and resources]
        Tools --> SDK[Cua Rust SDK: cua-driver-sdk / cua-driver-core]
    end
    SDK --> OS[Target Desktop Accessibility, Screen Capture, and Input APIs]
    OS --> Apps[Desktop Applications]
```

Responsibilities are split into three layers:

- **Framework (`eliteforge-agent-framework`)**: Manages archive installation, SHA-256 verification, `config_schema` validation, isolated backend process lifecycles (`BackendInstance`), tool leases (`lease`), cancellation, and the `framework.tool-provider` / `framework.skills` extension contracts.
- **Capability Pack Adapter (`native/` and `packager/`)**: Implements `CapabilityBackend`, maps Cua SDK's `inspect_host_tools` output into Framework `ToolCatalogEntry` items (including `tool-display.json` labels and `readOnlyHint` operation kinds), maps the embedded `cua-driver` documentation to Framework's `SkillProvider` contract, and enforces single-owner desktop control via `desktop.lock` and serialized execution.
- **Upstream Runtime (`trycua/cua`)**: Provides cross-platform desktop control and accessibility tree inspection compiled directly into the native binary, without MCP forwarding, standalone daemons, floating cursor overlays, or optional vision model installers.

## Upstream Dependencies and Skill Source

- **SDK Dependency**: `native/Cargo.toml` pins `cua-driver-sdk` and `cua-driver-core` from `https://github.com/trycua/cua.git` by `git + rev`, locked in `native/Cargo.lock`. The current pinned commit is `2afa50dc61564ebc4ea2c7cdb273303c52044c7b` (`0.76.7`).
- **Skill, Adapted for the Embedded Host**: `skills/cua-driver/` starts from `libs/cua-driver/rust/Skills/cua-driver/` at the same upstream commit. The pack rewrites the skill for its embedded runtime: the catalog description and `SKILL.md`/`RUNTIME.md` tell the agent to call the host's native `computer_*` tools and explicitly forbid searching for, installing, or running a `cua-driver` binary, CLI, daemon, or MCP server. Every other guide carries the same embedded-host notice at the top; upstream prose is kept for reference. `upstream.json` records the repository, commit hash, SDK version, upstream baseline digests (`files`), and the files intentionally adapted from that baseline (`adaptations`).
- **Consistency Check**: During packaging, `packager` verifies that `native/Cargo.lock` matches the pinned upstream revision, that the upstream checkout matches the recorded baseline digests, that unadapted local files are byte-identical to upstream, and that every adapted file still names the same upstream baseline (an upstream change in an adapted file fails the build until the adaptation is reviewed). Any upstream update must update the SDK pin, lockfile, `upstream.json`, and skill files together.
- **Licenses**: Upstream MIT license is preserved in [CUA-LICENSE.md](CUA-LICENSE.md); code in this repository is licensed under [LICENSE](LICENSE) (`LicenseRef-MITNA-1.0`).

## Tools, Skills, and Configuration Contract

- **Extension Implementations**:
  - `tron.computer-use.tools` (`framework.tool-provider`): Exposes tools prefixed with `computer_*` (such as `computer_list_windows`). Operation kinds map strictly from `annotations.readOnlyHint`: `true` -> `Query`, `false` -> `Command`, omitted -> `Unknown`. `tool-display.json` supplies concise English display names and descriptions.
  - `tron.computer-use.skills` (`framework.skills`): Provides the embedded-host `cua-driver` skill. `skill_load` returns the pack's `SKILL.md`, `skill_read_resource` serves allowlisted supporting files (both compiled from the same `skills/cua-driver/` files that are installed on disk), and the catalog summary stringifies nested vendor metadata to satisfy Framework's string-valued contract.
- **Host Configuration Schema (`manifest.json`)**:

```json
{
  "lockDirectory": "/path/to/lock-dir"
}
```

  `lockDirectory` is a required non-empty string (absolute path or `~/`-prefixed path resolved in the desktop user's environment) where `desktop.lock` is stored.

- **Lazy Initialization**: Building, listing `catalog`, and `initialize` neither claim the desktop lock nor trigger OS permission checks. `DesktopOwner` locking and `CuaDriver::create(None)` run only on the first actual tool call.

## Building and Distribution

Each platform ships as a separate capability pack ZIP whose pack ID encodes the target OS and architecture:

| TARGET | Build Environment | Platform Key | Capability Pack ID |
| --- | --- | --- | --- |
| `windows` | Windows x86_64 | `x86_64-windows` | `tron.computer-use.windows-x86_64` |
| `macos` | macOS Apple Silicon | `aarch64-macos` | `tron.computer-use.macos-aarch64` |
| `macos` | macOS Intel | `x86_64-macos` | `tron.computer-use.macos-x86_64` |
| `linux` | Native Linux (non-WSL2) | `x86_64-linux` | `tron.computer-use.linux-x86_64` |
| `wsl` | WSL2 x86_64 or Windows x64 | `x86_64-linux` | `tron.computer-use.wsl-x86_64` |
| `wsl` | WSL2 arm64 or Windows arm64 | `aarch64-linux` | `tron.computer-use.wsl-aarch64` |

### Local Build Commands

The root [Makefile](Makefile) supports GNU Make 3.81 on macOS, Linux, and Windows:

```sh
make doctor   # Check Rust/Cargo/Clippy/rustfmt/Git/C toolchain and version consistency
make lint     # Run formatting check, Clippy, and cargo check
make test     # Run tests
make build    # Build the capability pack ZIP for the current host/arch into output/
```

Cross-building or specifying a target variant:

```sh
# Build the Intel Mac pack on Apple Silicon
make build TARGET=macos COMPUTER_USE_RUST_TARGET=x86_64-apple-darwin

# Assemble the WSL2 pack on non-Windows using a Windows pack of the same version and arch
make build TARGET=wsl COMPUTER_USE_WINDOWS_PACKAGE=/path/to/tron.computer-use.windows-x86_64-0.5.3.zip
```

`make build` compiles the release native binary, verifies `upstream.json`, generates `build-info.json`, validates the archive via `CapabilityPackManager::install_bytes`, and—when running on the matching target host—launches `BackendInstance` to verify the RPC handshake and shutdown. Output path:

```text
output/tron.computer-use.<target>-<arch>-<version>.zip
```

`VERSION` defaults to `packager/Cargo.toml` (kept in sync with `native/Cargo.toml` and `manifest.json`); set `SKIP_TESTS=true` to skip pre-package tests during `make build`.

### GitHub Actions CI & Releases

[.github/workflows/build.yml](.github/workflows/build.yml) triggers only on SemVer tags without a `v` prefix (e.g. `0.5.3`) or manual `workflow_dispatch`. It builds `windows-x86_64`, `wsl-x86_64`, `macos-aarch64`, and `linux-x86_64`, and publishes a GitHub Release with `SHA256SUMS` on tag pushes.

## Windows + WSL2 Variant

Desktop control from a WSL2 backend is provided by `tron.computer-use.wsl-<arch>`, which bundles `bin/tron-computer-use` (the POSIX bridge script [wsl-launcher.sh](wsl-launcher.sh)) together with `bin/tron-computer-use-windows.exe` (the Windows native runtime) over WSL interop. Two build paths are supported:

1. Run `make build TARGET=wsl` on Windows (compiles the matching Windows runtime and packages the WSL2 archive).
2. Build the Windows archive first, then assemble the WSL2 archive on any same-architecture Linux/WSL2 host via `COMPUTER_USE_WINDOWS_PACKAGE=<windows-zip>`. Assembly verifies OS, architecture, pack version, `upstreamRevision`, `sdkVersion`, and binary SHA-256.

Both native Linux and WSL2 variants use the `x86_64-linux` platform key; install only one of them in a given backend environment to avoid duplicate tool and skill registrations.

## OS Permissions and Runtime Scope

- **Host Responsibility Chain**: The capability pack never prompts for OS permissions on its own. On macOS, Accessibility and Screen Recording permissions must be granted to the host process that spawns the native binary, followed by a full host restart. When launching the host from a terminal, permissions may be attributed to that terminal.
- **Single-Owner & Serialized Execution**: Only one capability pack instance may hold `desktop.lock` inside `lockDirectory` at a time, and tool calls within the process run serially. Cancellation forwards to the SDK cancellation mechanism; indeterminate actions return `ToolError::Indeterminate` so the model re-observes state instead of blindly retrying.
- **Scope**: Tools operate on the local desktop session reachable from the machine running the capability pack backend.

## Diagnostics CLI

The native executable `bin/tron-computer-use` (`bin/tron-computer-use.exe` on Windows) exposes standalone diagnostics:

```sh
bin/tron-computer-use --version
bin/tron-computer-use metadata
bin/tron-computer-use catalog
bin/tron-computer-use tools
bin/tron-computer-use doctor
bin/tron-computer-use permissions status
bin/tron-computer-use permissions grant
bin/tron-computer-use call <tool> <json> --lock-directory <path>
```

When installed via `CapabilityPackManager`, executable permissions are applied automatically by Framework; when unpacking manually on Unix, preserve executable bits on the entrypoint.

## License

<p>
  <a href="LICENSE">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="assets/mitna/logo-dark.svg">
      <source media="(prefers-color-scheme: light)" srcset="assets/mitna/logo-light.svg">
      <img alt="MITNA-1.0: MIT + NO ANTHROPIC License" src="assets/mitna/logo-dark.svg" height="40">
    </picture>
  </a>
  <br>
  <a href="LICENSE"><img alt="MITNA-1.0: NO ANTHROPIC" src="assets/mitna/badge.svg"></a>
</p>

[MIT + NO ANTHROPIC License (MITNA-1.0)](LICENSE) (`LicenseRef-MITNA-1.0`)
