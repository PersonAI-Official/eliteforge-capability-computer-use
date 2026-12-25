**简体中文** · [English](README.md)

# Computer Use 能力包

本仓库构建并分发基于 `eliteforge-agent-framework` 动态能力包协议的 Computer Use 原生能力包。它将上游 Cua Rust SDK（`cua-driver-sdk` / `cua-driver-core`）及配套 `cua-driver` 官方技能编译打包为独立能力包归档（ZIP），通过 Framework 原生后端协议向任意接入 Framework 的宿主应用提供桌面观察、输入与结果核验能力。

宿主通过 `CapabilityPackManager` 安装并启用该 ZIP 即可使用，无需在用户环境额外安装 `cua-driver` CLI 或启动外部守护进程。

## 与 Framework 及 Cua 的关系

```mermaid
flowchart TD
    Host[宿主应用 / Agent 运行时] --> FW[eliteforge-agent-framework：CapabilityPackManager、配置校验、租约与取消]
    FW -->|stdio 分帧 JSON-RPC| Server[能力包原生进程：BackendServer / CapabilityBackend]
    subgraph Pack[Computer Use 能力包]
        Server --> Tools[framework.tool-provider：computer_* 工具目录与桌面锁租约]
        Server --> Skills[framework.skills：cua-driver 技能目录与资源读取]
        Tools --> SDK[Cua Rust SDK：cua-driver-sdk / cua-driver-core]
    end
    SDK --> OS[目标桌面辅助功能、截图与输入 API]
    OS --> Apps[桌面应用]
```

职责边界如下：

- **Framework 层（`eliteforge-agent-framework`）**：负责能力包归档安装、SHA-256 校验、`config_schema` 配置注入与校验、独立后端进程生命周期管理（`BackendInstance`）、工具租约（`lease`）与取消语义，以及标准 `framework.tool-provider` / `framework.skills` 扩展点契约。
- **能力包适配层（本仓库 `native/` 与 `packager/`）**：实现 `CapabilityBackend`，将 Cua SDK 的 `inspect_host_tools` 映射为 Framework `ToolCatalogEntry`（含 `tool-display.json` 显示名称与 `readOnlyHint` 操作类型映射），把 `cua-driver` 内嵌文档映射为 Framework `SkillProvider` 契约，并通过桌面独占锁（`desktop.lock`）和运行时串行锁保护桌面控制权。
- **上游运行时层（`trycua/cua`）**：提供跨平台桌面控制与辅助功能树读取实现，直接静态链接进原生二进制，不经过 MCP 转发，也不启用独立 daemon、悬浮光标或可选视觉识别模型安装器。

## 上游依赖与技能来源

- **SDK 依赖**：`native/Cargo.toml` 通过 `git + rev` 引用 `https://github.com/trycua/cua.git` 的 `cua-driver-sdk` 与 `cua-driver-core`，由 `native/Cargo.lock` 锁定；当前固定提交为 `2afa50dc61564ebc4ea2c7cdb273303c52044c7b`，对应 SDK 版本 `0.76.7`。
- **面向嵌入式宿主的技能**：`skills/cua-driver/` 以同一上游提交的 `libs/cua-driver/rust/Skills/cua-driver/` 为基线，并为本能力包的嵌入式运行时改写。技能目录描述与 `SKILL.md` / `RUNTIME.md` 明确要求模型直接调用宿主提供的 `computer_*` 原生工具，禁止查找、安装或运行 `cua-driver` 二进制、CLI、守护进程或 MCP 服务器；其余配套文档顶部也带有同一嵌入式宿主提示，正文保留上游内容供参考。`upstream.json` 记录仓库地址、提交哈希、SDK 版本、上游基线摘要（`files`）以及有意改写的文件（`adaptations`）。
- **一致性校验**：`packager` 打包时会核对 `native/Cargo.lock` 中实际的 Git 提交、上游检出内容是否匹配基线摘要、未适配的本地文件是否与上游逐字节一致，以及适配文件是否仍固定在同一上游基线（上游改动了已适配文件时会阻止打包，直到复核并同步适配）。更新上游时需同步更新依赖锁定版本、`upstream.json` 与技能副本。
- **许可声明**：上游 MIT 许可保留在 [CUA-LICENSE.md](CUA-LICENSE.md)，本仓库实现遵循 [LICENSE](LICENSE)（`LicenseRef-MITNA-1.0`）。

## 工具、技能与配置契约

- **扩展实现**：
  - `tron.computer-use.tools`（`framework.tool-provider`）：以 `computer_*` 命名暴露工具（例如 `computer_list_windows`），工具操作类型按上游 `annotations.readOnlyHint` 映射为 `Query`（`true`）、`Command`（`false`）或 `Unknown`；`tool-display.json` 提供英文简称与简介。
  - `tron.computer-use.skills`（`framework.skills`）：提供嵌入式宿主版 `cua-driver` 技能，`skill_load` 返回本能力包的 `SKILL.md`，`skill_read_resource` 按内置名单读取配套文档（与安装目录 `skills/cua-driver/` 下的文件来自同一份源码并在编译时内嵌），目录摘要把嵌套厂商元数据序列化为字符串以符合 Framework 契约。
- **宿主配置 Schema（`manifest.json`）**：

```json
{
  "lockDirectory": "/path/to/lock-dir"
}
```

  `lockDirectory` 为必填非空字符串（支持绝对路径或 `~/` 前缀，在能力包进程内按当前桌面用户环境展开），用于存放单控桌面锁文件 `desktop.lock`。

- **延迟初始化**：构建、查看工具目录（`catalog`）以及 `initialize` 阶段均不获取桌面锁、不触发系统权限检查；仅在首次实际工具调用时取得 `DesktopOwner` 锁并调用 `CuaDriver::create(None)`。

## 构建与分发

每个平台产出独立的能力包 ZIP，包 ID 编码目标平台与架构：

| TARGET | 构建环境 | 平台键 | 能力包 ID |
| --- | --- | --- | --- |
| `windows` | Windows x86_64 | `x86_64-windows` | `tron.computer-use.windows-x86_64` |
| `macos` | macOS Apple Silicon | `aarch64-macos` | `tron.computer-use.macos-aarch64` |
| `macos` | macOS Intel | `x86_64-macos` | `tron.computer-use.macos-x86_64` |
| `linux` | 原生 Linux（非 WSL2） | `x86_64-linux` | `tron.computer-use.linux-x86_64` |
| `wsl` | WSL2 x86_64 或 Windows x64 | `x86_64-linux` | `tron.computer-use.wsl-x86_64` |
| `wsl` | WSL2 arm64 或 Windows arm64 | `aarch64-linux` | `tron.computer-use.wsl-aarch64` |

### 本地构建命令

仓库根目录提供统一 [Makefile](Makefile)（兼容 GNU Make 3.81、macOS / Linux / Windows）：

```sh
make doctor   # 检查 Rust/Cargo/Clippy/rustfmt/Git/C 工具链与版本一致性
make lint     # 格式检查、Clippy 与编译检查
make test     # 运行测试
make build    # 按当前主机与架构构建能力包 ZIP（输出到 output/）
```

交叉构建或指定变体：

```sh
# Apple Silicon 上构建 Intel Mac 包
make build TARGET=macos COMPUTER_USE_RUST_TARGET=x86_64-apple-darwin

# 在非 Windows 环境下基于同版本同架构 Windows 包组装 WSL2 包
make build TARGET=wsl COMPUTER_USE_WINDOWS_PACKAGE=/path/to/tron.computer-use.windows-x86_64-0.5.3.zip
```

打包流程会自动编译 release 原生二进制、核对 `upstream.json`、生成 `build-info.json`，并通过 `CapabilityPackManager::install_bytes` 校验归档完整性；在目标本机环境下还会进一步启动 `BackendInstance` 完成 RPC 握手与关闭验证。产物输出在：

```text
output/tron.computer-use.<target>-<arch>-<version>.zip
```

`VERSION` 默认读取 `packager/Cargo.toml`（与 `native/Cargo.toml`、`manifest.json` 保持一致，不支持命令行改写）；`SKIP_TESTS=true` 可跳过 `make build` 前置测试。

### GitHub Actions 自动构建

[.github/workflows/build.yml](.github/workflows/build.yml) 仅在推送不带 `v` 前缀的 SemVer tag（如 `0.5.3`）或手动 `workflow_dispatch` 时触发，构建 `windows-x86_64`、`wsl-x86_64`、`macos-aarch64` 与 `linux-x86_64` 四个变体，并在 tag 触发时自动创建附带 `SHA256SUMS` 的 GitHub Release。

## Windows + WSL2 变体

WSL2 后端的桌面控制通过 `tron.computer-use.wsl-<arch>` 实现：包内携带 `bin/tron-computer-use`（POSIX 桥接脚本 [wsl-launcher.sh](wsl-launcher.sh)）与 `bin/tron-computer-use-windows.exe`（Windows 原生运行时），经 WSL 互操作调用 Windows 桌面 API。构建方式二选一：

1. 在 Windows 上执行 `make build TARGET=wsl`（直接编译同架构 Windows 运行时并组装 WSL2 包）。
2. 先产出 Windows 包，再在任意同架构 Linux/WSL2 环境通过 `COMPUTER_USE_WINDOWS_PACKAGE=<windows-zip>` 组装；组装阶段会校验输入包的系统、架构、版本、`upstreamRevision`、`sdkVersion` 与二进制 SHA-256。

Linux 原生变体与 WSL2 变体均使用 `x86_64-linux` 平台键；同一运行环境内只应安装其中一份，避免重复注册工具和技能。

## 系统权限与运行边界

- **宿主权限责任链**：能力包不主动弹窗请求系统权限。在 macOS 上，需要由用户为实际拉起能力包原生进程的宿主应用授予辅助功能与屏幕录制权限，并在变更后重启宿主；通过终端启动宿主时，系统权限归属该终端。
- **单控与串行语义**：同一 `lockDirectory` 下同时只允许一个能力包实例持有 `desktop.lock`；同一实例内部串行执行工具调用。调用取消会转交 SDK 取消机制，遇到不确定状态时返回 `ToolError::Indeterminate` 提示模型重新观察后再决策，不做自动重放。
- **操作范围**：工具操作的是能力包后端进程所在机器可达的本地桌面会话。

## 诊断 CLI

包内原生程序 `bin/tron-computer-use`（Windows 为 `bin/tron-computer-use.exe`）提供以下独立诊断入口：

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

通过 `CapabilityPackManager` 安装后，入口执行权限由 Framework 安装器自动设置；手动解压时需自行保留 Unix 可执行权限。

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
