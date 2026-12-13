#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# 文件名：llvm-toolchain.sh
# 作用：下载/解包宿主 LLVM/Clang，并把它写成 BPF 工具链的配置行
#
# 工作流在 ADDITIONAL_PACKAGES 为 all-sbwml 或 daede-kenzok8 时调用它：dae/daed
# 编译期要 `clang -target bpfel/bpfeb` 现场生成 eBPF 字节码（go generate），
# bpf-headers 也要用它 prepare 内核头。OpenWrt 的 "BPF toolchain" 有三条来源，这里走第三条：
#   CONFIG_BPF_TOOLCHAIN_HOST=y
#   CONFIG_BPF_TOOLCHAIN_HOST_PATH=<前缀>
# include/bpf.mk 会把 <前缀>/bin 插到 PATH 前面，再按 clang 的文件名推版本后缀
# 去找 llc / llvm-dis / opt / llvm-strip —— 本 tarball 里这些都是裸名（clang 是
# clang-23 的软链），正好对上。于是宿主不用装 llvm，也不必花几十分钟自建
# tools/llvm-bpf（llvm-project 21.1.6）。
#
# 用法：
#   bash scripts/llvm-toolchain.sh configs/toolchain.config
#   LLVM_ROOT=/opt/llvm bash scripts/llvm-toolchain.sh configs/toolchain.config
#
# 前缀目录按顺序取：
#   1. $LLVM_ROOT
#   2. /workdir/llvm              工作流把源码放 /workdir（nvme 盘），当前用户可写
#   3. <仓库根>/llvm-toolchain     本地跑没有 /workdir 时用这个
# 已经解好就直接复用，重复执行不会重下 675 MB；写进配置的两行也是先删旧行再
# 追加，同一个片段反复跑不会堆重复项（做法与 golang.sh 一致）。
#

set -eu

LLVM_TOOLCHAIN_VER="23.0.1"
LLVM_TOOLCHAIN_NAME="clang-${LLVM_TOOLCHAIN_VER}-x86_64-unknown-linux-gnu"
LLVM_TOOLCHAIN_URL_BASE="https://github.com/sbwml/openwrt-llvm-toolchain/releases/download"

CONFIG_PATH="${1:-}"

if [ -z "$CONFIG_PATH" ]; then
  echo "用法: bash scripts/llvm-toolchain.sh <配置片段>" >&2
  exit 1
fi
[ -f "$CONFIG_PATH" ] || {
  echo "错误：找不到配置片段 $CONFIG_PATH" >&2
  exit 1
}

# ---------------------------------------------------------------------------
# 1. 决定前缀目录
# ---------------------------------------------------------------------------
ROOT="${LLVM_ROOT:-}"
if [ -z "$ROOT" ]; then
  if [ -d /workdir ] && [ -w /workdir ]; then
    ROOT="/workdir/llvm"
  else
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llvm-toolchain"
  fi
fi
LLVM_PREFIX="$ROOT/$LLVM_TOOLCHAIN_NAME"

# ---------------------------------------------------------------------------
# 2. 没有就下载 + 校验 + 解包
# ---------------------------------------------------------------------------
# 解好的前缀直接复用：本地二次构建、或同一次 run 里重跑本脚本都不用再下 675 MB。
if [ -x "$LLVM_PREFIX/bin/clang" ]; then
  echo "[INFO] 复用已解包的 LLVM toolchain：$LLVM_PREFIX"
else
  URL="$LLVM_TOOLCHAIN_URL_BASE/$LLVM_TOOLCHAIN_VER/$LLVM_TOOLCHAIN_NAME.tar.xz"
  TARBALL="$ROOT/$LLVM_TOOLCHAIN_NAME.tar.xz"
  mkdir -p "$ROOT"

  echo "[INFO] 下载 $URL"
  curl -fL --retry 3 --retry-delay 5 -o "$TARBALL" "$URL"

  # 上游同时发 .sha256（格式 "<hash>  <文件名>"）：取到就校验，取不到只告警。
  # 校验失败必须致命 —— 拿不到校验文件只是少一层保证，不该让整个 run 挂掉。
  if curl -fL --retry 3 -o "$TARBALL.sha256" "$URL.sha256" 2>/dev/null; then
    ( cd "$ROOT" && sha256sum -c "$LLVM_TOOLCHAIN_NAME.tar.xz.sha256" )
    rm -f "$TARBALL.sha256"
  else
    echo "::warning title=llvm::未取到 $URL.sha256，跳过完整性校验"
  fi

  command -v xz >/dev/null 2>&1 || {
    echo "错误：找不到 xz，无法解包 .tar.xz（apt-get install xz-utils）" >&2
    exit 1
  }
  tar -xJf "$TARBALL" -C "$ROOT"
  rm -f "$TARBALL"
fi

# ---------------------------------------------------------------------------
# 3. 确认工具齐全、能跑、且带 BPF 后端
# ---------------------------------------------------------------------------
# include/bpf.mk 实际用到的就是这五个；缺哪个都会变成 "xxx-not-found"，
# 那种报错在十几分钟后的包编译里才出现，很难看懂。
for TOOL in clang llc opt llvm-dis llvm-strip; do
  [ -x "$LLVM_PREFIX/bin/$TOOL" ] || {
    echo "错误：$LLVM_PREFIX/bin/$TOOL 缺失（include/bpf.mk 需要 clang/llc/opt/llvm-dis/llvm-strip）" >&2
    exit 1
  }
done

# 这里跑一次 --version 也顺带验证宿主能执行（glibc 不兼容时会在这一步暴露）。
CLANG_VERSION_STRING="$("$LLVM_PREFIX/bin/clang" --version | head -n 1)"
echo "[INFO] $CLANG_VERSION_STRING @ $LLVM_PREFIX"

# 按 bpf.mk 的方式探一次 BPF 后端，失败信息比它自己的 "version too old" 清楚。
"$LLVM_PREFIX/bin/clang" --target=bpfel -dM -E - </dev/null >/dev/null 2>&1 || {
  echo "错误：$LLVM_PREFIX/bin/clang 不支持 --target=bpfel（缺 BPF 后端）" >&2
  exit 1
}

# ---------------------------------------------------------------------------
# 4. 写入配置
# ---------------------------------------------------------------------------
# 先删旧行再追加，重复执行不会在片段里留下互相矛盾的副本。
sed -i -e '/^# CONFIG_BPF_TOOLCHAIN_HOST is not set$/d' \
       -e '/^CONFIG_BPF_TOOLCHAIN_HOST=/d' \
       -e '/^# CONFIG_BPF_TOOLCHAIN_HOST_PATH is not set$/d' \
       -e '/^CONFIG_BPF_TOOLCHAIN_HOST_PATH=/d' "$CONFIG_PATH"

{ printf '\n'
  printf 'CONFIG_BPF_TOOLCHAIN_HOST=y\n'
  printf 'CONFIG_BPF_TOOLCHAIN_HOST_PATH="%s"\n' "$LLVM_PREFIX"
} >> "$CONFIG_PATH"

echo "[INFO] 已写入 $CONFIG_PATH：BPF 工具链前缀 $LLVM_PREFIX"
