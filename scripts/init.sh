#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Copyright (C) ImmortalWrt.org
#
# 针对 Ubuntu 24.04 (noble) GitHub Actions runner 精简后的版本：
#   - 只保留 noble 的 apt 源与依赖
#   - 去掉 Debian / 其它 Ubuntu 分支（bionic/focal/jammy/...）
#   - 去掉国内网络（CHN_NET）判断与国内镜像，runner 不在大陆
#   - 去掉上游脚本的第三方源（git-core PPA、cli.github.com、上游 LLVM 源等）和
#     apt-transport-https/gnupg2 这类 noble 已内置的包，统一只使用 noble 官方源
#   - LLVM：固定安装 noble 官方源的 LLVM 20（clang-20 / llvm-20 / lld-20），
#     软链到 /usr/bin 并校验 BPF 后端，取代原来的 sbwml/actions@install-llvm
#   - 不再安装 go：由 workflow 的 actions/setup-go 提供，脚本里不装包、
#     也不往 /usr/bin 建软链
#   - 不单独装 node：apt 的 uglifyjs 依赖 nodejs，装它就顺带把 node 拉进来
#   - 不再编译/安装 upx：由 workflow 的 crazy-max/ghaction-upx 提供
#     （diy-part2.sh 会对部分包做 remove_upx_calls，upx 只留在 PATH 备用）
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
# GCC_VERSION 只影响「主机侧」编译，跟固件里的
# 交叉编译器无关：目标 GCC 由源码树里的 toolchain/gcc/Config.version 决定，
# padavanonly 与 Yuzhii0718 两个仓库的默认值都是 13.3.0（从源码自行构建），
# 改这里的 GCC_VERSION 不会改变固件的编译器版本。
#
# Ubuntu 24.04 默认 gcc 就是 13，24.10 的 include/prereq-build.mk 要求 >= 8。
# 这里显式钉住 13 而不是放任镜像默认值，是为了防止将来镜像把默认 gcc 提到 14/15
# —— GCC 14 起 C23 成为默认，implicit-function-declaration 变成 error，
# 会把 24.10 的 host 工具（m4/bison/gmp/mpfr、elfutils、bc 等）大面积编译失败。
#
# LLVM/Clang：本构建链路（arm64 musl 交叉工具链 + 6.6 内核）平时不调用 clang；
# 只有 daede-kenzok8 / all-small 档的 eBPF 包（dae / daed / bpf-headers）需要，
# 由下文单独一段从 noble 官方源安装 LLVM 20 并软链到 /usr/bin（不再依赖工作流的
# sbwml/actions@install-llvm）。
# ---------------------------------------------------------------------------
GCC_VERSION="13"

echo "[INFO] Updating apt source lists..."

# 全部依赖都来自 noble 官方源：git（2.56）/ gh（2.106）镜像已预装，go 由
# workflow 里的 setup-go 注入，所以这里既不添加第三方源，也不需要
# /etc/apt/keyrings 之类的目录准备。
# 官方源偶发 5xx，失败时再重试一次，避免整个 job 挂掉。
apt-get "${APT_OPTS[@]}" update || {
	echo "[WARN] apt update failed, retrying once..."
	sleep 5
	apt-get "${APT_OPTS[@]}" update
}

echo "[INFO] Installing dependencies..."

# clone-from-nothing 的构建需要的基础依赖。
# uglifyjs 是给编译期压缩前端 JS 用的宿主工具，noble 的 apt 包依赖 nodejs，
# 所以这里不另装 node（workflow 里也没有 setup-node 步骤）。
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

# ---------------------------------------------------------------------------
# LLVM 工具链（noble 官方源，版本写死 20）
#
# 固定装 clang-20 / llvm-20 / lld-20（20.1.2，来自 noble-updates +
# noble-security 的 universe），不随源里新增版本漂移；把 /usr/lib/llvm-20/bin/*
# 软链到 /usr/bin、/usr/lib/llvm -> llvm-20。
# include/bpf.mk 在 CONFIG_BPF_TOOLCHAIN_HOST=y 时按 clang 主版本号找
# opt-20 / llc-20 / llvm-dis-20 / llvm-strip-20，正好命中官方包自带的带版本号软链。
# ---------------------------------------------------------------------------
echo "[INFO] Installing LLVM 20 toolchain from Ubuntu official repos..."
LLVM_VERSION="20"
apt-get "${APT_OPTS[@]}" install \
	"clang-$LLVM_VERSION" "llvm-$LLVM_VERSION" "lld-$LLVM_VERSION" \
	"libclang-$LLVM_VERSION-dev" "liblld-$LLVM_VERSION-dev"

LLVM_BIN="/usr/lib/llvm-$LLVM_VERSION/bin"
[ -x "$LLVM_BIN/clang" ] || { echo "[ERROR] LLVM $LLVM_VERSION 安装不完整：缺少 $LLVM_BIN/clang" >&2; exit 1; }
for i in "$LLVM_BIN"/*; do
	ln -svf "$i" "/usr/bin/${i##*/}"
done
ln -svf "/usr/lib/llvm-$LLVM_VERSION" "/usr/lib/llvm"

for t in clang "clang-$LLVM_VERSION" clang++ opt "opt-$LLVM_VERSION" \
	llc "llc-$LLVM_VERSION" llvm-dis "llvm-dis-$LLVM_VERSION" \
	llvm-strip "llvm-strip-$LLVM_VERSION"; do
	command -v "$t" >/dev/null || { echo "[ERROR] 缺少 /usr/bin/$t" >&2; exit 1; }
done
/usr/bin/clang --version | head -n 1
/usr/bin/clang --target=bpfel -dM -E - </dev/null >/dev/null
/usr/bin/llc --version | grep -Eq '^[[:space:]]+bpf(el|eb)?([[:space:]]|$)' || {
	echo "[ERROR] LLVM $LLVM_VERSION 缺少 BPF 后端" >&2
	/usr/bin/llc --version
	exit 1
}

echo "[INFO] Installing prebuilt host utilities..."

if TMP_DIR="$(mktemp -d)"; then
	pushd "$TMP_DIR" >/dev/null
else
	echo "[ERROR] Failed to create a tmp directory."
	exit 1
fi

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
echo "[SUCCESS] All dependencies have been installed."
