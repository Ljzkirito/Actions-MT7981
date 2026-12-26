#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
#
# GitHub Actions runner 依赖安装脚本（ZWRT / ImmortalWrt 25.12 用）
#
# 硬钉 Ubuntu 26.04 (resolute)：workflow 里 runs-on: ubuntu-26.04，脚本不兼容
# 其它 Ubuntu / Debian 分支（bionic/focal/jammy/noble/bookworm 一律直接退出）。
#
# 相对上游 ImmortalWrt 官方脚本的差异：
#   - 只保留 resolute 的 apt 源与依赖，去掉 Debian / 其它 Ubuntu 分支判断
#   - 去掉国内网络（CHN_NET）判断与国内镜像：runner 在境外，官方源足够快
#   - 不安装 go / node：宿主 Go 由 workflow 的 actions/setup-go 提供，
#     LuCI 的 JS 压缩用 luci.mk 里的 jsmin（host C 工具），与 node 无关
#   - 不预装 upx：workflow 的 crazy-max/ghaction-upx 已经装好 upx
#   - LLVM 22：Ubuntu 26.04 (resolute) 官方源（universe）已收录 llvm-22 / clang-22 /
#     lld-22（22.1.2），直接从官方源安装 clang-22 / llvm-22 / lld-22 及 dev 包，
#     不引入 apt.llvm.org 第三方源；再把 /usr/lib/llvm-22/bin/* 软链到 /usr/bin、
#     /usr/lib/llvm -> llvm-22；dae、mcfast 这类 eBPF 包通过
#     CONFIG_BPF_TOOLCHAIN_HOST=y 直接使用这套宿主 LLVM 22（bpf.mk 按版本号找
#     opt-22 / llc-22 / llvm-dis-22 / llvm-strip-22）
#   - 不预编 padjffs2 / po2lmo：OpenWrt 分别从源码树 tools/padjffs2 与
#     luci-base host 包自行编译到 staging_dir，/usr/bin 下的预编文件不会被复用
#
# 脚本内统一用 apt-get(8)：apt(8) 的 CLI 面向人机交互，非 tty 环境会打印
# "apt does not have a stable CLI interface" 警告，apt-get 才是脚本的安全接口。

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C.UTF-8

# Dpkg::Use-Pty=0      关闭 dpkg 伪终端进度输出
# Acquire::Retries=3   源站抖动时自动重试，避免整个 workflow 因一次 5xx 失败
APT_OPTS=(-y -qq -o Dpkg::Use-Pty=0 -o Acquire::Retries=3)

echo "[INFO] Checking system info..."

. /etc/os-release
echo "  distro : ${PRETTY_NAME:-unknown}"
echo "  kernel : $(uname -r)"
echo "  arch   : $(uname -m)"

[ "$(uname -m)" = "x86_64" ] || { echo "[ERROR] 只支持 x86_64 runner，当前为 $(uname -m)。" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "[ERROR] 需要 root 权限运行（workflow 里用 sudo -E bash 调用）。" >&2; exit 1; }

# 26.04 及以上用了 xxd/7zip 这类新拆分包名；按 workflow 的 runs-on: ubuntu-26.04
# 硬钉 resolute，runner 换版本时这里会立刻失败，避免在别的发行版上装出一半依赖。
VERSION_CODENAME="$(. /etc/os-release && echo "${VERSION_CODENAME:-}")"
[ "$VERSION_CODENAME" = "resolute" ] || {
	echo "[ERROR] 本脚本只支持 Ubuntu 26.04 (resolute)，当前为 ${PRETTY_NAME:-$VERSION_CODENAME}。" >&2
	echo "        工作流固定 runs-on: ubuntu-26.04，改 runner 必须同步改这里。" >&2
	exit 1
}

# 不再添加 apt.llvm.org 等第三方源：LLVM 22 已由 Ubuntu 26.04 (resolute) 官方源
# universe 提供（22.1.2），直接用镜像自带的官方源即可。
echo "[INFO] Updating apt source lists..."
apt-get "${APT_OPTS[@]}" update || {
	echo "[WARN] apt update 失败，5 秒后重试一次..."
	sleep 5
	apt-get "${APT_OPTS[@]}" update
}

echo "[INFO] Installing dependencies..."

# 构建 OpenWrt/ImmortalWrt 所需的基础依赖，对照 ZWRT
# docs/build-and-packages/build-guide.md 的 apt 清单逐项核对；指南里的几个名字在
# Ubuntu 26.04 已变化，这里统一换成实际提供者，避免装到空壳/虚拟包：
#   - mkisofs、p7zip、p7zip-full 是虚拟包 → 实际安装 genisoimage、7zip（7zip 提供 7z/7za/p7zip）
#   - gnutls-dev、libz-dev 是虚拟包 → 实际安装 libgnutls28-dev、zlib1g-dev
#   - clang / llvm / lld（无版本元包）→ 下文显式安装的 clang-22 / llvm-22 / lld-22 并软链
#   - upx-ucl → 不装，workflow 的 crazy-max/ghaction-upx 已提供 upx
#   - uglifyjs → 不装，luci.mk 的 JS 压缩用 jsmin（host C 工具），与 node 无关
# gcc-multilib / libc6-dev-i386：部分 host 工具（如 grub、部分 x86 代码）需要 32 位支持。
apt-get "${APT_OPTS[@]}" install \
	7zip ack antlr3 asciidoc autoconf automake autopoint binutils bison \
	build-essential bzip2 ccache cmake cpio curl device-tree-compiler \
	dos2unix ecj fakeroot fastjar flex gawk gcc-multilib g++-multilib \
	genisoimage gettext gperf git haveged help2man intltool jq \
	lib32gcc-s1 libc6-dev-i386 libelf-dev libfuse-dev libglib2.0-dev \
	libgmp3-dev libgnutls28-dev libltdl-dev libmpc-dev libmpfr-dev \
	libncurses-dev libpython3-dev libreadline-dev libssl-dev libtool \
	libyaml-dev lrzsz msmtp nano ninja-build patch \
	pkgconf python3 python3-pip python3-cryptography python3-docutils \
	python3-ply python3-pyelftools python3-requests python3-setuptools \
	qemu-utils quilt re2c rsync scons sharutils squashfs-tools subversion \
	swig texinfo unzip vim wget xmlto xxd xz-utils zlib1g-dev zstd

echo "[INFO] Host compiler:"
echo "  gcc : $(gcc -dumpversion) ($(gcc -dumpmachine))"
echo "  g++ : $(g++ -dumpversion)"

# ---------------------------------------------------------------------------
# LLVM 22 工具链（Ubuntu 官方源）
# 包本身装到 /usr/lib/llvm-22/ 并生成 /usr/bin/*-22 软链；这里按上游脚本再做
# 两步：把 bin 下每个工具软链成无版本名（clang/opt/llc/llvm-dis/llvm-strip…），
# 以及 /usr/lib/llvm -> llvm-22，供依赖未带版本号工具名的构建脚本使用。
# ---------------------------------------------------------------------------
echo "[INFO] Installing LLVM 22 toolchain..."
apt-get "${APT_OPTS[@]}" install \
	clang-22 llvm-22 lld-22 libclang-22-dev liblld-22-dev

LLVM_BIN="/usr/lib/llvm-22/bin"
[ -x "$LLVM_BIN/clang" ] || { echo "[ERROR] LLVM 22 安装不完整：缺少 $LLVM_BIN/clang" >&2; exit 1; }
for i in "$LLVM_BIN"/*; do
	ln -svf "$i" "/usr/bin/${i##*/}"
done
ln -svf "/usr/lib/llvm-22" "/usr/lib/llvm"

for t in clang clang-22 clang++ opt opt-22 llc llc-22 llvm-dis llvm-dis-22 llvm-strip llvm-strip-22; do
	command -v "$t" >/dev/null || { echo "[ERROR] 缺少 /usr/bin/$t" >&2; exit 1; }
done
/usr/bin/clang --version | head -n 1
/usr/bin/clang --target=bpfel -dM -E - </dev/null >/dev/null
/usr/bin/llc --version | grep -Eq '^[[:space:]]+bpf(el|eb)?([[:space:]]|$)' || {
	echo "[ERROR] LLVM 22 缺少 BPF 后端" >&2
	/usr/bin/llc --version
	exit 1
}

echo "[INFO] Cleaning apt caches..."
apt-get "${APT_OPTS[@]}" autoremove --purge
apt-get -y -qq clean

echo "[INFO] Disk after install:"
df -hT / /mnt 2>/dev/null || df -hT /

echo "[SUCCESS] All dependencies have been installed."
