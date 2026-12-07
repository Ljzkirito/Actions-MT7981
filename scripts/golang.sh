#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# File name: golang.sh
# Description: Go 工具链安装 + 跳过 golang-bootstrap 五级自举（仅用于 GitHub Actions）
#
# 由工作流 "Setup Go toolchain" 步骤以 sudo 执行，一次做完三件事：
#   1. 加 longsleep golang-backports PPA，安装 golang-1.27-go（已装则跳过）
#   2. 让 /usr/bin/go、/usr/bin/gofmt 指向它
#   3. 往传入的配置文件（configs/<name>.config）写入跳过自举的两个配置项
#
# 用法: sudo bash scripts/golang.sh configs/mt7981.config
#
# 【为什么不覆盖 feeds/packages/lang/golang】
#   25.12 的 feeds 在 adguardhome、cloudflared、tailscale、telegraf 等包里写死了
#   PKG_BUILD_DEPENDS:=golang1.27/host；换成 sbwml 的单版本旧布局（包名只有
#   "golang"）后名字对不上，会出现
#     WARNING: ... has a build dependency on 'golang1.27/host', which does not exist
#   而且 Go 的构建顺序失去保证（干净构建时会 go: command not found）。
#   25.12 自带的 golang1.27 与 sbwml 27.x 同为 Go 1.27.4、PKG_HASH 一致，换也没收益。
#
# 【为什么要跳过自举】
#   golang-bootstrap 要用 1.4 → 1.17.13 → 1.20.14 → 1.22.12 → 1.24.13 连续编译
#   五遍 Go，一次干净构建多花 60~100 分钟。CONFIG_GOLANG_BUILD_BOOTSTRAP=n 会让它
#   变成空包：包还在、golang1.27 -> golang-bootstrap 依赖链完整（警告消失）但一次
#   都不编译，BOOTSTRAP_DIR 指向下文的 GOROOT，golang1.27/host 直接拿系统 Go 编一遍。
#

set -eu

GO_VERSION="1.27"
PPA_KEY_ID="876b22ba887ca91614b5323fc631127f87fa12d1"
PPA_HOST="ppa.launchpadcontent.net/longsleep/golang-backports/ubuntu"

# 配置路径由调用方显式传入（sudo 会重置环境变量，别指望 GITHUB_WORKSPACE/CONFIG_FILE
# 能传进来）。
CONFIG_PATH="${1:-}"
[ -n "$CONFIG_PATH" ] || { echo "用法: sudo bash scripts/golang.sh configs/<name>.config" >&2; exit 1; }
[ -f "$CONFIG_PATH" ] || { echo "错误：找不到配置文件 $CONFIG_PATH" >&2; exit 1; }

# GOROOT 必须完整：bin/go 负责编译，src/ 提供标准库源码（make.bash 要重编标准库）。
# 只有二进制没有 src/ 的装法会让构建失败。版本号最大的胜出。
find_go_root() {
  local d
  for d in $(ls -d /usr/lib/go-1.* 2>/dev/null | sort -V); do
    if [ -x "$d/bin/go" ] && [ -d "$d/src" ]; then
      echo "$d"
    fi
  done | tail -n1
}

# ---------------------------------------------------------------------------
# 1. 安装 Go（原 init.sh 里的 PPA + golang-1.27-go 一段）
# ---------------------------------------------------------------------------
GO_ROOT="$(find_go_root)"

if [ -z "$GO_ROOT" ]; then
  codename="$(source /etc/os-release; echo "$VERSION_CODENAME")"

  echo "[INFO] 添加 longsleep golang-backports PPA 并安装 golang-$GO_VERSION-go ..."
  cat <<EOF >"/etc/apt/sources.list.d/longsleep-ubuntu-golang-backports-$codename.list"
deb https://$PPA_HOST $codename main
deb-src https://$PPA_HOST $codename main
EOF
  curl -fsL "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$PPA_KEY_ID" \
    -o "/etc/apt/trusted.gpg.d/longsleep-ubuntu-golang-backports-$codename.asc"

  apt update -y
  apt install -y "golang-$GO_VERSION-go"
  # 与 init.sh 结尾的 apt clean 保持一致，别把 .deb 留在缓存里占构建盘空间
  apt clean -y

  GO_ROOT="$(find_go_root)"
  if [ -z "$GO_ROOT" ]; then
    echo "错误：golang-$GO_VERSION-go 装完仍找不到完整 GOROOT（需要 bin/go 与 src/）" >&2
    exit 1
  fi
fi

ln -sf "$GO_ROOT/bin/go" /usr/bin/go
ln -sf "$GO_ROOT/bin/gofmt" /usr/bin/gofmt
echo "[INFO] $("$GO_ROOT/bin/go" version) @ $GO_ROOT"

# ---------------------------------------------------------------------------
# 2. 写入跳过自举的配置
# ---------------------------------------------------------------------------
# 先删掉已有条目再追加，重复执行不会在配置里留下互相矛盾的重复行。
sed -i -e '/^# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set$/d' \
       -e '/^CONFIG_GOLANG_BUILD_BOOTSTRAP=/d' \
       -e '/^# CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT is not set$/d' \
       -e '/^CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT=/d' "$CONFIG_PATH"

{ printf '\n'
  printf '# CONFIG_GOLANG_BUILD_BOOTSTRAP is not set\n'
  printf 'CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="%s"\n' "$GO_ROOT"
} >> "$CONFIG_PATH"

# 文件是以 root 身份改写的，交还给 runner：后面它的备份才会被 mv 成 .config，
# 而 make defconfig 需要能改写 .config。
if [ -n "${SUDO_USER:-}" ]; then
  chown "$SUDO_USER:$(id -gn "$SUDO_USER")" "$CONFIG_PATH"
fi

echo "[INFO] 已写入 $CONFIG_PATH（跳过 Go 自举）"
