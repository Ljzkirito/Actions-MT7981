#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# File name: golang.sh
# 用途：把 actions/setup-go 装好的 Go 指定为 golang 包编译时用的 GOROOT_BOOTSTRAP
#
# 【这个脚本解决什么问题】
#   本仓库的 feeds 来自 immortalwrt/packages openwrt-21.02，里面的
#   lang/golang 是「单包新布局」（只有 golang/，没有 golang-bootstrap/），
#   默认要用自己下载的 go1.24.6 源码包当 bootstrap 去编译 go1.27.5。
#   而 runner 上已经有一个装好的 Go（工作流的 actions/setup-go），
#   完全可以拿它当 bootstrap，于是省掉「下载 + 编译一遍 bootstrap」。
#
#   diy-part2.sh 又把 feeds/packages/lang/golang 换成了
#   sbwml/packages_lang_golang（同样是单包新布局，Go 版本更新），
#   包名仍是 golang、host 依赖仍是 golang/host，所以 21.02 里的
#   PKG_BUILD_DEPENDS:=golang/host 依旧能对上，这个思路不受影响。
#
# 【生效链路】
#   1. Config.in 里有字符串符号 CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT
#   2. golang/Makefile 里的取值链路：
#        BOOTSTRAP_ROOT_DIR:=$(call qstrip,$(CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT))
#        ifeq ($(BOOTSTRAP_ROOT_DIR),)   # 为空时才 Download/golang-bootstrap
#            ...                         并 AddProfile,Bootstrap 去编 bootstrap
#        endif
#        Host/Compile: GOROOT_BOOTSTRAP="$(BOOTSTRAP_ROOT_DIR)" make.bash
#   3. 于是「该符号非空」= 不下载 go1.24.6、不编 Bootstrap profile，
#      直接用 runner 的 Go 把 1.27.5 编一遍。
#
# 【用法】
#   工作流（step "Configure golang-bootstrap"）：
#     env:
#       GOLANG_BOOTSTRAP_ROOT: ${{ steps.setup-go.outputs.GOROOT }}
#     run: bash scripts/golang.sh configs/<name>.config
#   本地：
#     bash scripts/golang.sh configs/mt7981-Yuzhii0718.config
#     bash scripts/golang.sh configs/mt7981-Yuzhii0718.config /opt/hostedtoolcache/go/1.26.0/x64
#
#   第一个参数是 configs/ 下的配置文件，脚本就地改写它；工作流随后会把它
#   移成 ImmortalWrt/.config，所以必须在「Download package」步骤之前跑。
#

set -eu

CONFIG_PATH="${1:-}"
# 优先用第二个参数，其次 GOLANG_BOOTSTRAP_ROOT（工作流用 step env 传 action 输出）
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
# actions/setup-go 会把 `go env` 的结果作为 outputs 输出（GOROOT/GOPATH/GOOS…），
# 工作流取的是 steps.setup-go.outputs.GOROOT。拿不到时退回 `go env GOROOT`：
# setup-go 已经把它的 bin 加进 PATH，结果相同，所以本地直接跑也能用。
if [ -z "$BOOTSTRAP_ROOT" ]; then
  BOOTSTRAP_ROOT="$(go env GOROOT 2>/dev/null || true)"
fi
[ -n "$BOOTSTRAP_ROOT" ] || {
  echo "错误：没拿到 GOROOT，请确认工作流里先跑了 actions/setup-go" >&2
  exit 1
}

# make.bash 会在源码树里构建，只读的纯二进制目录不够：GOROOT_BOOTSTRAP 必须是
# 完整 GOROOT——bin/go 负责编译，src/ 提供标准库源码。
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
# CONFIG_GOLANG_BUILD_BOOTSTRAP 属于「golang + golang-bootstrap 两级布局」的符号
# （openwrt 主线、部分 21.02 分支还有），本分支换成单包布局后已经不存在。
# 这里仍然清掉它并写一条 "is not set"：对当前源码树是空操作（make defconfig
# 会把未知符号丢掉），但换回两级布局时能顺手避免 bootstrap 被编一遍。
sed -i -e '/^# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set$/d' \
       -e '/^CONFIG_GOLANG_BUILD_BOOTSTRAP=/d' \
       -e '/^# CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT is not set$/d' \
       -e '/^CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT=/d' "$CONFIG_PATH"

{ printf '\n'
  printf '# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set\n'
  printf 'CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="%s"\n' "$BOOTSTRAP_ROOT"
} >> "$CONFIG_PATH"

echo "[INFO] 已写入 $CONFIG_PATH：golang 将用 $BOOTSTRAP_ROOT 作为 bootstrap，不再自编 bootstrap"
