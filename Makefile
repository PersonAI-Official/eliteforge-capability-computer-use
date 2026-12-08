# 统一入口；GNU Make 3.81。
.DEFAULT_GOAL := help

TARGET ?=
COMPUTER_USE_RUST_TARGET ?=
COMPUTER_USE_WINDOWS_PACKAGE ?=
VERSION ?= $(_PACKAGE_VERSION)
SKIP_TESTS ?= false
TEST ?=

# Keep compiler caches outside the repository so worktrees can share them.
_BUILD_CACHE_HOME := $(if $(filter Windows_NT,$(OS)),$(if $(strip $(USERPROFILE)),$(subst \,/,$(USERPROFILE)),$(HOME)),$(HOME))
export RUST_CACHE_DIR ?= $(_BUILD_CACHE_HOME)/rust-cache
export SCCACHE_DIR ?= $(RUST_CACHE_DIR)/sccache
export CCACHE_DIR ?= $(RUST_CACHE_DIR)/ccache

ifeq ($(OS),Windows_NT)
SHELL := cmd.exe
.SHELLFLAGS := /D /E:ON /V:OFF /S /C
_NULL := NUL
_FAIL := exit /b 1
else
_NULL := /dev/null
_FAIL := exit 1
endif
# $(shell ...) 在解析期执行于真实宿主，避免 POSIX 上静态检查 OS=Windows_NT 时生成 NUL 文件。
_HOST_NULL := $(if $(wildcard /dev/null),/dev/null,NUL)

# sccache 只用于本地编译缓存；缺少时直接使用 rustc，CI 不依赖它。
ifndef RUSTC_WRAPPER
ifneq ($(wildcard /dev/null),)
_SCCACHE := $(strip $(shell command -v sccache 2>/dev/null))
else
_SCCACHE := $(strip $(shell where sccache 2>NUL))
endif
ifneq ($(_SCCACHE),)
export RUSTC_WRAPPER := sccache
endif
endif

_HASH := \#
_AT := @
_PACKAGE_ID := $(if $(and $(wildcard packager/Cargo.toml),$(wildcard packager/Cargo.lock)),$(shell cargo pkgid --locked --offline --quiet --manifest-path packager/Cargo.toml -p tron-computer-use-packager 2>$(_HOST_NULL)))
_PACKAGE_VERSION := $(if $(findstring $(_HASH),$(_PACKAGE_ID)),$(lastword $(subst $(_AT), ,$(lastword $(subst $(_HASH), ,$(_PACKAGE_ID))))))
_NATIVE_ID := $(if $(and $(wildcard native/Cargo.toml),$(wildcard native/Cargo.lock)),$(shell cargo pkgid --locked --offline --quiet --manifest-path native/Cargo.toml -p tron-computer-use 2>$(_HOST_NULL)))
_NATIVE_VERSION := $(if $(findstring $(_HASH),$(_NATIVE_ID)),$(lastword $(subst $(_AT), ,$(lastword $(subst $(_HASH), ,$(_NATIVE_ID))))))

ifneq ($(SKIP_TESTS),true)
ifneq ($(SKIP_TESTS),false)
$(error 错误：SKIP_TESTS 只接受 true 或 false)
endif
endif

ifneq ($(TEST),)
ifeq ($(filter test,$(MAKECMDGOALS)),)
$(error 错误：TEST 仅适用于 make test)
endif
endif

.PHONY: help doctor install clean format lint test build dev deploy _version _build-cache capability-computer-use

help:
	@echo 统一命令：
	@echo   make help       显示帮助
	@echo   make doctor     只读检查 Rust、Git、锁文件、C 工具链及清单版本一致性
	@echo   make install    使用 Cargo.lock 拉取 native 与 packager 依赖
	@echo   make clean      清理 native/target、packager/target 与 output 构建产物
	@echo   make format     格式化 native 与 packager 全部 Rust 源码
	@echo   make lint       格式检查、Clippy 与编译检查
	@echo   make test       运行 native 与 packager 测试套件
	@echo   make build      构建当前或 TARGET 指定的 Computer Use 能力包 ZIP（输出到 output/）
	@echo   make dev        不支持（离线能力包项目无独立开发服务）
	@echo   make deploy     不支持（通过 Git tag 触发 GitHub Actions 发布能力包 ZIP）
	@echo 覆盖变量：
	@echo   TARGET                       可选：windows、macos、linux、wsl；默认按当前系统与架构识别
	@echo   COMPUTER_USE_RUST_TARGET     可选：交叉构建目标，例如 x86_64-apple-darwin
	@echo   COMPUTER_USE_WINDOWS_PACKAGE 可选：在非 Windows 环境组装 WSL2 包时传入同版本同架构 Windows 包 ZIP
	@echo   VERSION                      默认读取 packager/Cargo.toml 版本（当前 $(_PACKAGE_VERSION)）；适用于 build、deploy
	@echo   SKIP_TESTS                   默认 false，仅允许 true 或 false；适用于 install、build、deploy
	@echo                                build 在 SKIP_TESTS=false 时先运行测试再打包；make test 不受影响
	@echo   TEST                         默认空，执行全部测试；仅适用于 test（按名称过滤测试用例）
	@echo 构建缓存：RUST_CACHE_DIR 默认当前用户目录下的 rust-cache，自动创建

doctor:
	@echo 检查：构建 Computer Use 能力包需要 Cargo、rustc、rustfmt、Clippy、Git 与 C 工具链
ifeq ($(OS),Windows_NT)
	@where cargo >$(_NULL) 2>&1 || (echo 错误：缺少 cargo，请准备 Rust 工具链 & $(_FAIL))
	@where rustc >$(_NULL) 2>&1 || (echo 错误：缺少 rustc，请准备 Rust 工具链 & $(_FAIL))
	@where git >$(_NULL) 2>&1 || (echo 错误：缺少 git，无法核对或拉取 Git 依赖 & $(_FAIL))
	@where sccache >$(_NULL) 2>&1 || echo 提示：未找到 sccache，构建不使用编译缓存
	@rustc -vV | findstr /c:"-pc-windows-msvc" >$(_NULL) && (where cl >$(_NULL) 2>&1 && where lib >$(_NULL) 2>&1 && where link >$(_NULL) 2>&1) || (rustc -vV | findstr /c:"-pc-windows-gnu" >$(_NULL) && where gcc >$(_NULL) 2>&1 && where ar >$(_NULL) 2>&1) || (echo 错误：MSVC 需要 cl、lib、link；GNU 需要 gcc、ar，请准备匹配的 Windows C 工具链 & $(_FAIL))
	@if not exist native\Cargo.lock (echo 错误：缺少 native/Cargo.lock，不能执行锁定构建 & $(_FAIL))
	@if not exist packager\Cargo.lock (echo 错误：缺少 packager/Cargo.lock，不能执行锁定构建 & $(_FAIL))
	@if not exist manifest.json (echo 错误：缺少 manifest.json & $(_FAIL))
	@if not exist upstream.json (echo 错误：缺少 upstream.json & $(_FAIL))
else
	@command -v cargo >$(_NULL) 2>&1 || { echo 错误：缺少 cargo，请准备 Rust 工具链; $(_FAIL); }
	@command -v rustc >$(_NULL) 2>&1 || { echo 错误：缺少 rustc，请准备 Rust 工具链; $(_FAIL); }
	@command -v git >$(_NULL) 2>&1 || { echo 错误：缺少 git，无法核对或拉取 Git 依赖; $(_FAIL); }
	@command -v sccache >$(_NULL) 2>&1 || echo 提示：未找到 sccache，构建不使用编译缓存
	@command -v cc >$(_NULL) 2>&1 || { echo 错误：原生依赖构建需要 C 编译器 cc; $(_FAIL); }
	@command -v ar >$(_NULL) 2>&1 || { echo 错误：原生依赖构建需要归档工具 ar; $(_FAIL); }
	@test -f native/Cargo.lock || { echo 错误：缺少 native/Cargo.lock，不能执行锁定构建; $(_FAIL); }
	@test -f packager/Cargo.lock || { echo 错误：缺少 packager/Cargo.lock，不能执行锁定构建; $(_FAIL); }
	@test -f manifest.json || { echo 错误：缺少 manifest.json; $(_FAIL); }
	@test -f upstream.json || { echo 错误：缺少 upstream.json; $(_FAIL); }
	@if [ "$$(uname -s)" = Linux ]; then \
		command -v pkg-config >$(_NULL) 2>&1 || echo 警告：Linux 构建原生程序需要 pkg-config、libwayland-dev、libx11-dev、libxi-dev、libxtst-dev、libxkbcommon-dev、libssl-dev; \
	fi
endif
	@cargo --version
	@rustc --version
ifeq ($(OS),Windows_NT)
	@cargo fmt --version || (echo 错误：缺少 rustfmt，请准备 Rust 格式化组件 & $(_FAIL))
	@cargo clippy --version || (echo 错误：缺少 Clippy，请准备 Rust 静态检查组件 & $(_FAIL))
else
	@cargo fmt --version || { echo 错误：缺少 rustfmt，请准备 Rust 格式化组件; $(_FAIL); }
	@cargo clippy --version || { echo 错误：缺少 Clippy，请准备 Rust 静态检查组件; $(_FAIL); }
endif
ifeq ($(_PACKAGE_VERSION),)
	@echo 错误：无法从 packager/Cargo.toml 解析版本
	@$(_FAIL)
else ifneq ($(_PACKAGE_VERSION),$(_NATIVE_VERSION))
	@echo 错误：packager 版本（$(_PACKAGE_VERSION)）与 native 版本（$(_NATIVE_VERSION)）不一致
	@$(_FAIL)
else
	@echo 检查：能力包版本为 $(_PACKAGE_VERSION)，锁文件完整
endif

install:
ifeq ($(SKIP_TESTS),true)
	@echo 检查：cargo fetch 不隐含测试，SKIP_TESTS=true 无测试可跳过
endif
	cargo fetch --locked --manifest-path native/Cargo.toml
	cargo fetch --locked --manifest-path packager/Cargo.toml

clean:
ifeq ($(OS),Windows_NT)
	@if exist native\target\ rmdir /s /q native\target
	@if exist packager\target\ rmdir /s /q packager\target
	@if exist output\ rmdir /s /q output
else
	rm -rf -- native/target packager/target output
endif

format:
	cargo fmt --manifest-path native/Cargo.toml --all
	cargo fmt --manifest-path packager/Cargo.toml --all

lint: | _build-cache
	cargo fmt --manifest-path native/Cargo.toml --all -- --check
	cargo fmt --manifest-path packager/Cargo.toml --all -- --check
	cargo clippy --locked --manifest-path native/Cargo.toml --all-targets -- -D warnings
	cargo clippy --locked --manifest-path packager/Cargo.toml --all-targets -- -D warnings
	cargo check --locked --manifest-path native/Cargo.toml --all-targets
	cargo check --locked --manifest-path packager/Cargo.toml --all-targets

test: | _build-cache
ifeq ($(TEST),)
	cargo test --locked --manifest-path native/Cargo.toml --all-targets
	cargo test --locked --manifest-path packager/Cargo.toml --all-targets
else
	cargo test --locked --manifest-path native/Cargo.toml --all-targets -- "$(TEST)"
	cargo test --locked --manifest-path packager/Cargo.toml --all-targets -- "$(TEST)"
endif

build: export TRON_COMPUTER_USE_TARGET = $(TARGET)
build: export TRON_COMPUTER_USE_RUST_TARGET = $(COMPUTER_USE_RUST_TARGET)
build: export TRON_COMPUTER_USE_VERSION = $(VERSION)
build: export TRON_COMPUTER_USE_SKIP_TESTS = $(SKIP_TESTS)
build: export TRON_COMPUTER_USE_WINDOWS_PACKAGE = $(COMPUTER_USE_WINDOWS_PACKAGE)
build: _version | _build-cache
ifeq ($(SKIP_TESTS),false)
	$(MAKE) test
else
	@echo 检查：已跳过构建前测试（SKIP_TESTS=true）
endif
	cargo run --locked --manifest-path packager/Cargo.toml

# 兼容旧 Tron Makefile 目标名，不列在 help 中。
capability-computer-use: build

dev:
	@echo 错误：本仓库为离线能力包打包项目，不提供独立开发服务入口；请使用原生程序诊断命令或宿主加载调试
	@$(_FAIL)

deploy: _version
	@echo 错误：本仓库通过 Git tag 触发 GitHub Actions 发布能力包 ZIP，不支持本地命令行发布
	@$(_FAIL)

_version:
ifeq ($(_PACKAGE_VERSION),)
	@echo 错误：无法解析 packager/Cargo.toml 版本，请先运行 make doctor
	@$(_FAIL)
else ifneq ($(VERSION),$(_PACKAGE_VERSION))
	@echo 错误：VERSION（$(VERSION)）必须与 packager/Cargo.toml 版本（$(_PACKAGE_VERSION)）一致；不支持命令行动态改写包版本
	@$(_FAIL)
else
	@echo 检查：目标版本与清单一致，为 $(_PACKAGE_VERSION)
endif

_build-cache:
ifeq ($(OS),Windows_NT)
	@if not exist "$(subst /,\,$(SCCACHE_DIR))\" mkdir "$(subst /,\,$(SCCACHE_DIR))"
	@if not exist "$(subst /,\,$(CCACHE_DIR))\" mkdir "$(subst /,\,$(CCACHE_DIR))"
else
	@mkdir -p "$(SCCACHE_DIR)" "$(CCACHE_DIR)"
endif
