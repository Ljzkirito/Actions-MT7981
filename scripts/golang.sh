#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# 文件名：golang.sh
# 作用：把 actions/setup-go 装好的 Go 指定为 golang 包的外部 bootstrap 根目录
#
# Go 由工作流里的 actions/setup-go 安装（`go-version: oldstable`），它把 go 加进
# PATH，并把 GOROOT 等结果作为 action outputs 输出，工作流直接用该 output 传进来：
#
#   - name: Setup Go toolchain
#     id: setup-go
#     uses: actions/setup-go@v7
#     with:
#       go-version: 'oldstable'
#
# 本脚本只做一件事：把那个 GOROOT 写进 configs/toolchain.config，对应
# CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT，让 golang 包用它当 GOROOT_BOOTSTRAP。
# toolchain.config 专门收"只有构建时才知道的路径"（另一个是 llvm-toolchain.sh
# 写的 BPF 工具链前缀），最终由 diy-part2.sh 一起追加进主配置。
#
# 用法：
#   GOLANG_BOOTSTRAP_ROOT="$GOROOT" bash scripts/golang.sh configs/toolchain.config
#   bash scripts/golang.sh configs/toolchain.config /opt/hostedtoolcache/go/x.y.z/x64
#
# 【这一步省掉了什么】
#   golang-bootstrap 要用 1.4 → 1.17.13 → 1.20.14 → 1.22.12 → 1.24.13 连续编译
#   五遍 Go，一次干净构建多花 60~100 分钟。CONFIG_GOLANG_BUILD_BOOTSTRAP=n 会让它
#   变成空包：包还在、golang1.27 -> golang-bootstrap 依赖链完整（警告消失）但一次
#   都不编译；golang1.27/Makefile 的 Host/Compile 里
#     $(call GoCompiler/..., GOROOT_BOOTSTRAP="$(BOOTSTRAP_DIR)" ...)
#   而 BOOTSTRAP_DIR 在 golang-version.mk 中，BUILD_BOOTSTRAP=n 时正是
#     BOOTSTRAP_DIR:=$(call qstrip,$(CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT))
#   于是它拿 setup-go 的 Go 直接把 1.27.4 编一遍就完事。
#
# 【换包与自举的关系】
#   本分支不换包：25.12 的 feeds 在 adguardhome、cloudflared、tailscale、telegraf
#   等包里写死了 PKG_BUILD_DEPENDS:=golang1.27/host；换成 sbwml 的单版本旧布局
#   （包名只有 "golang"）后名字对不上，会出现
#     WARNING: ... has a build dependency on 'golang1.27/host', which does not exist
#   而且 Go 的构建顺序失去保证（干净构建时会 go: command not found）。
#   25.12 自带的 golang1.27 与 sbwml 27.x 同为 Go 1.27.4、PKG_HASH 一致，换也没收益。
#

set -eu

CONFIG_PATH="${1:-}"
# 优先用第二个参数，其次 GOLANG_BOOTSTRAP_ROOT（工作流通过 step env 传 action 输出）
BOOTSTRAP_ROOT="${2:-${GOLANG_BOOTSTRAP_ROOT:-}}"

if [ -z "$CONFIG_PATH" ]; then
  echo "用法: bash scripts/golang.sh <配置文件> [GOROOT]" >&2
  exit 1
fi
[ -f "$CONFIG_PATH" ] || {
  echo "错误：找不到配置文件 $CONFIG_PATH" >&2
  exit 1
}

# ---------------------------------------------------------------------------
# 1. 确认 GOROOT
# ---------------------------------------------------------------------------
# 没拿到 output 时退回 `go env GOROOT`：setup-go 装的 Go 一定在 PATH 上，
# 两条途径得到的路径相同。
if [ -z "$BOOTSTRAP_ROOT" ]; then
  BOOTSTRAP_ROOT="$(go env GOROOT 2>/dev/null || true)"
fi
[ -n "$BOOTSTRAP_ROOT" ] || {
  echo "错误：没拿到 GOROOT，请确认工作流里先跑了 actions/setup-go" >&2
  exit 1
}

# GOROOT_BOOTSTRAP 必须是完整 GOROOT：bin/go 负责编译，src/ 提供标准库源码，
# 只有二进制的发行目录不够（make.bash 会重编标准库）。
[ -x "$BOOTSTRAP_ROOT/bin/go" ] || {
  echo "错误：$BOOTSTRAP_ROOT/bin/go 不存在或不可执行" >&2
  exit 1
}
[ -d "$BOOTSTRAP_ROOT/src" ] || {
  echo "错误：$BOOTSTRAP_ROOT/src 缺失（GOROOT 不完整，make.bash 无法重编标准库）" >&2
  exit 1
}

GO_VERSION_STRING="$("$BOOTSTRAP_ROOT/bin/go" version)"
echo "[INFO] $GO_VERSION_STRING @ $BOOTSTRAP_ROOT"

# ---------------------------------------------------------------------------
# 2. 写入配置
# ---------------------------------------------------------------------------
# 先删掉已有条目再追加，重复执行不会在配置里留下互相矛盾的重复行。
sed -i -e '/^# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set$/d' \
       -e '/^CONFIG_GOLANG_BUILD_BOOTSTRAP=/d' \
       -e '/^# CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT is not set$/d' \
       -e '/^CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT=/d' "$CONFIG_PATH"

{ printf '\n'
  printf '# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set\n'
  printf 'CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="%s"\n' "$BOOTSTRAP_ROOT"
} >> "$CONFIG_PATH"

echo "[INFO] 已写入 $CONFIG_PATH：改用外部 bootstrap $BOOTSTRAP_ROOT"
