#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Copyright (C) ImmortalWrt.org
#
# Simplified for Ubuntu 24.04 (noble) GitHub Actions runners:
#   - 只保留 noble 的 apt 源与依赖
#   - 去掉 Debian / 其它 Ubuntu 分支（bionic/focal/jammy/...）
#   - 去掉国内网络（CHN_NET）判断与国内镜像，runner 不在大陆
#   - 去掉了 runner 已经预装的 clang/llvm、git-core PPA、cli.github.com 源、
#     yarn 源，以及 apt-transport-https/gnupg2 这类 noble 已内置的包
#
# 注意：脚本内统一使用 apt-get(8)。apt(8) 的 CLI 面向人机交互，非 tty 环境下
# 会打印 "WARNING: apt does not have a stable CLI interface. Use with caution
# in scripts."，apt-get 才是脚本的安全接口。

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C.UTF-8

# Dpkg::Use-Pty=0      关闭 dpkg 的伪终端进度输出（去掉满屏的 "Reading database ... 5%"）
# Acquire::Retries=3   源站抖动时自动重试，避免整个 workflow 因一次 5xx 失败
APT_OPTS=(-y -qq -o Dpkg::Use-Pty=0 -o Acquire::Retries=3)

echo "[INFO] Checking system info..."

VERSION_CODENAME="$(. /etc/os-release && echo "$VERSION_CODENAME")"
UBUNTU_CODENAME="$VERSION_CODENAME"

[ "$VERSION_CODENAME" = "noble" ] || {
	echo "[ERROR] This script only supports Ubuntu 24.04 (noble), got $VERSION_CODENAME."
	exit 1
}

[ "$(uname -m)" = "x86_64" ] || { echo "[ERROR] Unsupported architecture, use AMD64 instead."; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "[ERROR] You must run this script as root."; exit 1; }

# ---------------------------------------------------------------------------
# 版本策略
#
# GCC_VERSION / GO_VERSION / NODE_VERSION 只影响「主机侧」编译，跟固件里的
# 交叉编译器无关：目标 GCC 由源码树里的 toolchain/gcc/Config.version 决定，
# padavanonly 与 Yuzhii0718 两个仓库的默认值都是 13.3.0（从源码自行构建），
# 改这里的 GCC_VERSION 不会改变固件的编译器版本。
#
# Ubuntu 24.04 默认 gcc 就是 13，24.10 的 include/prereq-build.mk 要求 >= 8。
# 这里显式钉住 13 而不是放任镜像默认值，是为了防止将来镜像把默认 gcc 提到 14/15
# —— GCC 14 起 C23 成为默认，implicit-function-declaration 变成 error，
# 会把 24.10 的 host 工具（m4/bison/gmp/mpfr、elfutils、bc 等）大面积编译失败。
#
# 不需要 LLVM/Clang：本构建链路（arm64 musl 交叉工具链 + 6.6 内核）没有任何
# 一步调用 clang；镜像本身也已预装 clang 16/17/18。若以后确实要编译 BPF 目标
# （clang -target bpf）再取消下面的开关。
# ---------------------------------------------------------------------------
GCC_VERSION="13"
GO_VERSION="1.27"
NODE_VERSION="24"

ENABLE_LLVM="0"
LLVM_VERSION="18"

NODE_DISTRO="nodistro"
NODE_KEY="nodesource-repo.gpg.key"

echo "[INFO] Adding apt source lists..."

mkdir -p "/etc/apt/keyrings" "/etc/apt/sources.list.d" "/etc/apt/trusted.gpg.d"

# noble 官方仓库自带 clang/lld/llvm 18，19 也已提供；只有 >= 20 才需要
# apt.llvm.org 的每日快照源（~exp1，版本号带提交哈希，元数据天天变）
if [ "$ENABLE_LLVM" = "1" ] && [ "$LLVM_VERSION" -gt 19 ]; then
	cat <<EOF >"/etc/apt/sources.list.d/llvm-toolchain.list"
deb [signed-by=/etc/apt/keyrings/llvm-toolchain.asc] https://apt.llvm.org/$UBUNTU_CODENAME/ llvm-toolchain-$UBUNTU_CODENAME-$LLVM_VERSION main
EOF
	curl -fsSL "https://apt.llvm.org/llvm-snapshot.gpg.key" -o "/etc/apt/keyrings/llvm-toolchain.asc"
fi

# 只保留真正需要的两个第三方源：
#   - nodesource：比 noble 自带 node 18 新，供 uglifyjs 等 JS 工具使用
#   - golang-backports：为 feeds 里的 golang 包提供较新的 host go
# git（2.56）/ gh（2.106）runner 镜像已预装，不需要 git-core PPA 与 cli.github.com
cat <<EOF >"/etc/apt/sources.list.d/nodesource.list"
deb [signed-by=/etc/apt/keyrings/nodesource.asc] https://deb.nodesource.com/node_${NODE_VERSION}.x $NODE_DISTRO main
EOF
curl -fsSL "https://deb.nodesource.com/gpgkey/$NODE_KEY" -o "/etc/apt/keyrings/nodesource.asc"

cat <<EOF >"/etc/apt/sources.list.d/longsleep-ubuntu-golang-backports-$UBUNTU_CODENAME.list"
deb [signed-by=/etc/apt/keyrings/golang-backports.asc] https://ppa.launchpadcontent.net/longsleep/golang-backports/ubuntu $UBUNTU_CODENAME main
EOF
curl -fsSL "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x876b22ba887ca91614b5323fc631127f87fa12d1" -o "/etc/apt/keyrings/golang-backports.asc"

# 只需要刷一次源：上面没有从基础源安装任何东西（noble 的 https 传输、
# gnupg 都已经内置），原来的 "apt update -> 装 apt-transport-https/gnupg2
# -> 再加源 -> 再 apt update" 属于纯浪费。
# 第三方源（PPA / nodesource）偶发 503，失败时再重试一次，避免整个 job 挂掉。
apt-get "${APT_OPTS[@]}" update || {
	echo "[WARN] apt update failed, retrying once..."
	sleep 5
	apt-get "${APT_OPTS[@]}" update
}

echo "[INFO] Installing dependencies..."

# clone-from-nothing 的构建需要的基础依赖
apt-get "${APT_OPTS[@]}" install \
	ack antlr3 asciidoc autoconf automake autopoint binutils bison \
	build-essential bzip2 ccache cmake cpio curl device-tree-compiler dos2unix ecj \
	fakeroot fastjar flex gawk gettext genisoimage gnutls-dev gperf haveged help2man \
	intltool irqbalance jq libelf-dev libfuse-dev libglib2.0-dev libgmp3-dev \
	libltdl-dev libmpc-dev libmpfr-dev libncurses-dev libreadline-dev libssl-dev \
	libtool libyaml-dev libz-dev lrzsz msmtp nano ninja-build p7zip-full patch \
	pkgconf libpython3-dev python3 python3-pip python3-cryptography python3-docutils \
	python3-ply python3-pyelftools python3-requests qemu-utils quilt re2c rsync scons \
	sharutils squashfs-tools subversion swig texinfo uglifyjs unzip vim wget xmlto \
	zlib1g-dev zstd xxd

# git 用镜像自带版本即可（2.56），缺失时才装
command -v git >/dev/null 2>&1 || apt-get "${APT_OPTS[@]}" install git

# host gcc：钉版本 + 建立无版本号软链（镜像默认已是 13，这里保证不会被换掉）
apt-get "${APT_OPTS[@]}" install \
	"gcc-$GCC_VERSION" "g++-$GCC_VERSION" \
	"gcc-$GCC_VERSION-multilib" "g++-$GCC_VERSION-multilib"

for i in "gcc-$GCC_VERSION" "g++-$GCC_VERSION" "gcc-ar-$GCC_VERSION" \
	"gcc-nm-$GCC_VERSION" "gcc-ranlib-$GCC_VERSION"; do
	ln -svf "$i" "/usr/bin/${i%-$GCC_VERSION}"
done
ln -svf "/usr/bin/g++" "/usr/bin/c++"
[ -e "/usr/include/asm" ] || ln -svf "/usr/include/$(gcc -dumpmachine)/asm" "/usr/include/asm"

if [ "$ENABLE_LLVM" = "1" ]; then
	apt-get "${APT_OPTS[@]}" install \
		"clang-$LLVM_VERSION" "libclang-$LLVM_VERSION-dev" \
		"lld-$LLVM_VERSION" "liblld-$LLVM_VERSION-dev" "llvm-$LLVM_VERSION"
	for i in "/usr/lib/llvm-$LLVM_VERSION/bin"/*; do
		ln -svf "$i" "/usr/bin/${i##*/}"
	done
	ln -svf "/usr/lib/llvm-$LLVM_VERSION" "/usr/lib/llvm"
fi

apt-get "${APT_OPTS[@]}" install nodejs

# host go：用 dpkg 查实际安装路径，避免 PPA 升级到 1.28 后硬编码路径失效
apt-get "${APT_OPTS[@]}" install "golang-${GO_VERSION}-go"
GO_BIN="$(dpkg -L "golang-${GO_VERSION}-go" 2>/dev/null | grep -E '/bin/go$' | head -n1 || true)"
if [ -n "$GO_BIN" ] && [ -x "$GO_BIN" ]; then
	GO_BIN_DIR="$(dirname "$GO_BIN")"
	rm -f "/usr/bin/go" "/usr/bin/gofmt"
	ln -svf "$GO_BIN_DIR/go" "/usr/bin/go"
	ln -svf "$GO_BIN_DIR/gofmt" "/usr/bin/gofmt"
else
	echo "[WARN] golang-${GO_VERSION}-go not found, skip go symlink."
fi

echo "[INFO] Installing prebuilt host utilities..."

if TMP_DIR="$(mktemp -d)"; then
	pushd "$TMP_DIR" >/dev/null
else
	echo "[ERROR] Failed to create a tmp directory."
	exit 1
fi

# upx：镜像自带 4.2.2，这里用 5.3.0 换取更好的压缩率
UPX_REV="5.3.0"
curl -fLO "https://github.com/upx/upx/releases/download/v${UPX_REV}/upx-$UPX_REV-amd64_linux.tar.xz"
tar -Jxf "upx-$UPX_REV-amd64_linux.tar.xz"
rm -rf "/usr/bin/upx" "/usr/bin/upx-ucl"
cp -fp "upx-$UPX_REV-amd64_linux/upx" "/usr/bin/upx-ucl"
chmod 0755 "/usr/bin/upx-ucl"
ln -svf "/usr/bin/upx-ucl" "/usr/bin/upx"

# padjffs2：跟 24.10 分支对齐（原脚本拉的是 main，和 24.10 的镜像布局不完全同源）
curl -fLO "https://raw.githubusercontent.com/openwrt/openwrt/openwrt-24.10/tools/padjffs2/src/padjffs2.c"
gcc -Wall -Werror -o "padjffs2" "padjffs2.c"
strip "padjffs2"
rm -rf "padjffs2.c" "/usr/bin/padjffs2"
cp -fp "padjffs2" "/usr/bin/padjffs2"

# po2lmo：同样对齐 24.10 的 luci 分支（该分支源码在 lib/ 子目录，make 目标一致）
git clone --filter=blob:none --no-checkout --depth=1 -b openwrt-24.10 \
	"https://github.com/openwrt/luci.git" "po2lmo"
pushd "po2lmo" >/dev/null
git config core.sparseCheckout true
echo "modules/luci-base/src" >> ".git/info/sparse-checkout"
git checkout
cd "modules/luci-base/src"
make po2lmo
strip "po2lmo"
rm -rf "/usr/bin/po2lmo"
cp -fp "po2lmo" "/usr/bin/po2lmo"
popd >/dev/null

popd >/dev/null

# 先离开临时目录再删，避免后续 apt 在已删除的 cwd 里执行
cd /
rm -rf "$TMP_DIR"

echo "[INFO] Cleaning apt caches..."

apt-get "${APT_OPTS[@]}" autoremove --purge
apt-get -y -qq clean

echo "[INFO] Host toolchain summary:"
echo "  gcc  : $(gcc -dumpversion) ($(gcc -dumpmachine))"
echo "  g++  : $(g++ -dumpversion)"
echo "  go   : $(go version 2>/dev/null || echo 'not installed')"
# 镜像自带的 node 装在 /usr/local/bin，PATH 优先于 /usr/bin，所以这里要分行打印，
# 否则只看 "node --version" 会误判成 nodesource 的 24 没装上。
echo "  node : $(node --version 2>/dev/null || echo 'n/a') @ $(command -v node || echo none)"
echo "         $(/usr/bin/node --version 2>/dev/null || echo 'not installed') @ /usr/bin/node"
echo "  upx  : $(upx --version 2>/dev/null | head -n1 || echo 'not installed')"

echo "[SUCCESS] All dependencies have been installed."
