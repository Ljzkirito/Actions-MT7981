#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Copyright (C) ImmortalWrt.org
#
# 针对 Ubuntu 26.04 (resolute) GitHub Actions runner 精简后的版本：
#   - 只保留 resolute 的 apt 源与依赖
#   - 去掉 Debian / 其它 Ubuntu 分支（bionic/focal/jammy/...）
#   - 去掉国内网络（CHN_NET）判断与国内镜像，runner 不在大陆
#   - 去掉了 runner 已经预装的 clang/llvm、git-core PPA、cli.github.com 源，
#     以及 apt-transport-https/gnupg2 这类 noble 已内置的包
#   - 不再安装 go：由 workflow 的 actions/setup-go 提供，脚本里不装包、
#     也不往 /usr/bin 建软链
#   - 不装 node，也不装 uglifyjs：LuCI 的 JS 压缩用 luci.mk 的 jsmin（host C 工具）
#   - 不再编译/安装 upx：由 workflow 的 crazy-max/ghaction-upx 提供
#     （diy-part2.sh 对 mihomo / xray-core 做了 remove_upx_calls，upx 只留在 PATH 备用）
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

[ "$VERSION_CODENAME" = "resolute" ] || {
	echo "[ERROR] This script only supports Ubuntu 26.04 (resolute), got $VERSION_CODENAME."
	exit 1
}

[ "$(uname -m)" = "x86_64" ] || { echo "[ERROR] Unsupported architecture, use AMD64 instead."; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "[ERROR] You must run this script as root."; exit 1; }

# ---------------------------------------------------------------------------
# 版本策略
#
# GCC_VERSION 只影响「主机侧」编译，跟固件里的
# 交叉编译器无关：目标 GCC 由源码树里的 toolchain/gcc/Config.version 决定，
# 本分支源码（chasey-dev/immortalwrt-mt798x-rebase，25.12 分支）默认是 14.3.0
# （从源码自行构建，菜单里还可选 12.3.0 / 13.4.0 / 15.2.0），
# 改这里的 GCC_VERSION 不会改变固件的编译器版本。
#
# Ubuntu 26.04 默认 gcc 已经升到 15，25.12 的 include/prereq-build.mk 只要求 >= 8。
# 这里显式钉回 13（resolute 仍提供 13.4.0 / 14.3.0 / 15.2.0）而不是用镜像默认值：
# GCC 14 起 C23 成为默认，implicit-function-declaration 变成 error，会把 25.12 的
# host 工具（m4/bison/gmp/mpfr、elfutils 等）大面积编译失败。
#
# 不需要 LLVM/Clang：本构建链路（arm64 musl 交叉工具链 + 6.12 内核）没有任何
# 一步调用 clang；镜像本身也已预装 clang 20/21/22。若以后确实要编译 BPF 目标
# （clang -target bpf）再取消下面的开关（resolute 自带 20/21/22，>= 23 才需要快照源）。
# ---------------------------------------------------------------------------
GCC_VERSION="13"

ENABLE_LLVM="0"
LLVM_VERSION="22"

echo "[INFO] Adding apt source lists..."

mkdir -p "/etc/apt/keyrings" "/etc/apt/sources.list.d" "/etc/apt/trusted.gpg.d"

# resolute 官方仓库自带 clang/lld/llvm 20、21、22；只有 >= 23 才需要
# apt.llvm.org 的每日快照源（~exp1，版本号带提交哈希，元数据天天变）
if [ "$ENABLE_LLVM" = "1" ] && [ "$LLVM_VERSION" -gt 22 ]; then
	cat <<EOF >"/etc/apt/sources.list.d/llvm-toolchain.list"
deb [signed-by=/etc/apt/keyrings/llvm-toolchain.asc] https://apt.llvm.org/$UBUNTU_CODENAME/ llvm-toolchain-$UBUNTU_CODENAME-$LLVM_VERSION main
EOF
	curl -fsSL "https://apt.llvm.org/llvm-snapshot.gpg.key" -o "/etc/apt/keyrings/llvm-toolchain.asc"
fi

# 除上面可选的 LLVM 源外，不再添加任何第三方源：git（2.56）/ gh（2.106）镜像已
# 预装，go 由 workflow 的 setup-go 注入，node 不安装（LuCI 的 JS 压缩用 jsmin）。
# 官方源偶发 5xx，失败时再重试一次，避免整个 job 挂掉。
apt-get "${APT_OPTS[@]}" update || {
	echo "[WARN] apt update failed, retrying once..."
	sleep 5
	apt-get "${APT_OPTS[@]}" update
}

echo "[INFO] Installing dependencies..."

# clone-from-nothing 的构建需要的基础依赖。
# 不装 uglifyjs / node：LuCI（含 luci-theme-argon 这类主题包）的 JS 压缩用的是
# luci.mk 里的 jsmin —— 由 luci-base/host 从源码编出来的 host 工具，与 node 无关。
apt-get "${APT_OPTS[@]}" install \
	7zip ack antlr3 asciidoc autoconf automake autopoint binutils bison \
	build-essential bzip2 ccache cmake cpio curl device-tree-compiler dos2unix ecj \
	fakeroot fastjar flex gawk gettext genisoimage gperf haveged help2man \
	intltool irqbalance jq libelf-dev libfuse-dev libglib2.0-dev libgmp3-dev \
	libgnutls28-dev libltdl-dev libmpc-dev libmpfr-dev libncurses-dev \
	libreadline-dev libssl-dev libtool libyaml-dev lrzsz msmtp nano ninja-build patch \
	pkgconf libpython3-dev python3 python3-pip python3-cryptography python3-docutils \
	python3-ply python3-pyelftools python3-requests qemu-utils quilt re2c rsync scons \
	sharutils squashfs-tools subversion swig texinfo unzip vim wget xmlto \
	zlib1g-dev zstd xxd

# git 用镜像自带版本即可（2.56），缺失时才装
command -v git >/dev/null 2>&1 || apt-get "${APT_OPTS[@]}" install git

# host gcc：钉版本 + 建立无版本号软链（镜像默认已是 15，这里钉回 13）
apt-get "${APT_OPTS[@]}" install \
	"gcc-$GCC_VERSION" "g++-$GCC_VERSION" \
	"gcc-$GCC_VERSION-multilib" "g++-$GCC_VERSION-multilib"

for i in "gcc-$GCC_VERSION" "g++-$GCC_VERSION" "gcc-ar-$GCC_VERSION" \
	"gcc-nm-$GCC_VERSION" "gcc-ranlib-$GCC_VERSION"; do
	ln -svf "$i" "/usr/bin/${i%-$GCC_VERSION}"
done
ln -svf "/usr/bin/g++" "/usr/bin/c++"
[ -e "/usr/include/asm" ] || ln -svf "/usr/include/$(gcc -dumpmachine)/asm" "/usr/include/asm"

# （原先这里装 host go，现由 workflow 的 setup-go 提供，不再装包也不再改软链）

if [ "$ENABLE_LLVM" = "1" ]; then
	apt-get "${APT_OPTS[@]}" install \
		"clang-$LLVM_VERSION" "libclang-$LLVM_VERSION-dev" \
		"lld-$LLVM_VERSION" "liblld-$LLVM_VERSION-dev" "llvm-$LLVM_VERSION"
	for i in "/usr/lib/llvm-$LLVM_VERSION/bin"/*; do
		ln -svf "$i" "/usr/bin/${i##*/}"
	done
	ln -svf "/usr/lib/llvm-$LLVM_VERSION" "/usr/lib/llvm"
fi

echo "[INFO] Installing prebuilt host utilities..."

if TMP_DIR="$(mktemp -d)"; then
	pushd "$TMP_DIR" >/dev/null
else
	echo "[ERROR] Failed to create a tmp directory."
	exit 1
fi

# padjffs2：跟 25.12 分支对齐（原脚本拉的是 main，和 25.12 的镜像布局不完全同源）
curl -fLO "https://raw.githubusercontent.com/openwrt/openwrt/openwrt-25.12/tools/padjffs2/src/padjffs2.c"
gcc -Wall -Werror -o "padjffs2" "padjffs2.c"
strip "padjffs2"
rm -rf "padjffs2.c" "/usr/bin/padjffs2"
cp -fp "padjffs2" "/usr/bin/padjffs2"

# po2lmo：同样对齐 25.12 的 luci 分支（该分支源码在 lib/ 子目录，make 目标一致）
git clone --filter=blob:none --no-checkout --depth=1 -b openwrt-25.12 \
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

echo "[SUCCESS] All dependencies have been installed."
