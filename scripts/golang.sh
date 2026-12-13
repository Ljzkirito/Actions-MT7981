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
# toolchain.config 同时放着 BPF 工具链的静态两行，最终由 diy-part2.sh
# 一起追加进主配置。
#
# 用法：
#   GOLANG_BOOTSTRAP_ROOT="$GOROOT" bash scripts/golang.sh configs/toolchain.config
#   bash scripts/golang.sh configs/toolchain.config /opt/hostedtoolcache/go/x.y.z/x64
#
# 【这一步省掉了什么】
#   diy-part2.sh 会把 feeds/packages/lang/golang 换成 sbwml/packages_lang_golang
#   （27.x，Go 1.27.5）。该 Makefile 只在 BOOTSTRAP_ROOT_DIR 为空时下载
#   go1.24.6.linux-<arch>.tar.gz 当 bootstrap；把 BOOTSTRAP_ROOT_DIR 指向
#   setup-go 的 GOROOT 后，这份 bootstrap 包不再下载、也不再多编一遍，
#   Host/Compile 直接用 runner 上的 Go 编出 1.27.5。
#
#   如果没换包（上游 24.10 自带 Go 1.23.12），这个选项只能替换最底层的
#   go1.4 bootstrap，1.17.13 / 1.20.14 两级仍会照编，省下的时间有限 ——
#   所以真正把自举砍掉的是「换包 + 这个选项」两件事一起做。
#
# 【换包与自举的关系】
#   换包本身只是为了用上新版本（1.23.12 → 1.27.5），跟自举无关；两套布局的
#   包名都叫 golang，替换后其他包的依赖不用改，所以脚本里不用动包名。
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
#
# CONFIG_GOLANG_BUILD_BOOTSTRAP 在 24.10 上游与 sbwml 27.x 里都没有对应选项
# （defconfig 会直接忽略这一行），保留写入是为了让脚本在仍是两级 bootstrap
# 布局的分支上也能达到「只留外部根目录、不额外自举」的效果。
sed -i -e '/^# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set$/d' \
       -e '/^CONFIG_GOLANG_BUILD_BOOTSTRAP=/d' \
       -e '/^# CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT is not set$/d' \
       -e '/^CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT=/d' "$CONFIG_PATH"

{ printf '\n'
  printf '# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set\n'
  printf 'CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="%s"\n' "$BOOTSTRAP_ROOT"
} >> "$CONFIG_PATH"

echo "[INFO] 已写入 $CONFIG_PATH：改用外部 bootstrap $BOOTSTRAP_ROOT"
