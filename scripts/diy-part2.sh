#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# https://github.com/P3TERX/Actions-OpenWrt
# 文件名：diy-part2.sh
# 用途：OpenWrt DIY 脚本第 2 部分（feeds install 之后执行）
#
# 由工作流 step "Load custom configuration (diy-part2.sh)" 调用：工作流先 cd 进
# ImmortalWrt/，再执行本脚本。执行时机在 feeds update/install 之后，所以
#   - feeds/ 下的包可以直接删、可以覆盖（下一步 make 只会按配置编译）
#   - package/ 是本地的包目录，会递归被扫描，克隆进来的目录不用再 feeds install
# 做的事：换掉几个上游包 → 按 ADDITIONAL_PACKAGES 克隆附加插件集 →
# 把对应的配置片段追加到 configs/<CONFIG_FILE> 尾部。
#

# ---------------------------------------------------------------------------
# 上游仓库地址（换镜像或换分支改这里）
# ---------------------------------------------------------------------------
SSRP_REPO="https://github.com/fw876/helloworld"
PW1_REPO="https://github.com/Openwrt-Passwall/openwrt-passwall"
PW2_REPO="https://github.com/Openwrt-Passwall/openwrt-passwall2"
PWP_REPO="https://github.com/Openwrt-Passwall/openwrt-passwall-packages"
MosDNS_REPO="https://github.com/sbwml/luci-app-mosdns"
NIKKI_REPO="https://github.com/nikkinikki-org/OpenWrt-nikki"
KDAE_REPO="https://github.com/kenzok8/openwrt-daede"
SMALL_REPO="https://github.com/kenzok8/small"

# ---------------------------------------------------------------------------
# 删掉 feeds 中与本地克隆重复的包
# ---------------------------------------------------------------------------
# feeds install -a 会把 feeds 里的包软链到 package/feeds/<feed>/<pkg>。本地再
# 克隆一份同名包，就会出现两个 Makefile 提供同一个包名，构建时随机取其中一个，
# 所以先删掉 feeds 里的那份，再清掉指向它的失效软链（-xtype l）。
remove_feed_duplicates() {
  local repo_dir="$1" pkgdir pkgname
  if [ -d "$repo_dir" ]; then
    for pkgdir in "$repo_dir"/*/; do
      [ -f "$pkgdir/Makefile" ] || continue
      pkgname=$(basename "$pkgdir")
      [ -n "$pkgname" ] || continue
      find feeds -type d -name "$pkgname" -prune \
        -exec sh -c '[ -f "$1/Makefile" ] && rm -rf "$1" && echo "removed $1"' _ {} \; 2>/dev/null || true
    done
  fi
  # 清掉 feeds install -a 留下、已经指向被删目录的软链。即使上面因为目录不存在
  # 而没扫到任何包，这一步也照跑：删过 feeds 源码的分支都靠它收拾断链。
  find package/feeds -xtype l -delete 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# 去掉指定包目录里对 upx 的调用
# ---------------------------------------------------------------------------
# 有些包会在编译时用 upx 压缩二进制：这会先构建一个宿主工具，部分产物在特定
# 内核/文件系统组合上会出错，运行时还要解压，反而掩盖了真实体积。这里只改写
# 传进来的目录，让 Makefile 安装早已复制好的未压缩版本。
# 用法：remove_upx_calls <包目录>...
remove_upx_calls() {
  [ "$#" -gt 0 ] || { echo "remove_upx_calls: 用法: remove_upx_calls <包目录>..." >&2; return 1; }
  local dir file count=0
  # 匹配 "$(STAGING_DIR_HOST)/bin/upx ..." 与裸写的 "upx -..." 两种调用
  local pat='STAGING_DIR[^[:space:]]*/bin/upx|(^|[[:space:];:()])upx[[:space:]]+-'

  for dir in "$@"; do
    [ -d "$dir" ] || { echo "跳过 upx 清理（目录不存在）：$dir"; continue; }
    while IFS= read -r file; do
      grep -qE "$pat" "$file" || continue
      # 删掉 upx 命令行，同时去掉 upx/host 这个构建依赖
      sed -i -E -e "\#$pat#d" \
               -e '/^[[:space:]]*PKG_BUILD_DEPENDS/ s#[[:space:]]+upx/host##g' "$file"
      echo "移除 upx 命令：$file"
      count=$((count + 1))
    done < <(find "$dir" -type f -name Makefile)
  done
  echo "已清理 $count 个 Makefile 中的 upx 命令"
}

# ---------------------------------------------------------------------------
# 把 small 仓库里对 full 版 sing-box 的依赖全部改指 tiny 版
# ---------------------------------------------------------------------------
# small 仓库有几个包写死依赖 full 版 sing-box，选中它们时 Kconfig 会把
# CONFIG_PACKAGE_sing-box 重新拉起来，与已选中的 sing-box-tiny 冲突，
# package/install 阶段报（错哪一包看日志）：
#   check_conflicts_for: The following packages conflict with sing-box: sing-box-tiny
#   opkg_install_cmd: Cannot install package <包名或 sing-box>
#   1) luci-app-homeproxy: LUCI_DEPENDS 里 +sing-box，另带
#      LUCI_EXTRA_DEPENDS:=sing-box (>=1.15.0_beta1-r1)（虚包名 + 版本约束，
#      opkg 对不带版本的虚包不保证满足，直接删掉该行）
#   2) luci-app-passwall2 / luci-app-passwall: Basic Core / INCLUDE_SingBox
#      的 Kconfig 写成 select PACKAGE_sing-box
#   3) momo: DEPENDS 里 +sing-box
# tiny 版 PROVIDES:=sing-box，安装的二进制同样是 /usr/bin/sing-box，所以统一改指
# sing-box-tiny 即可；实际版本由本次构建的 sing-box-tiny 固定给出。
point_small_to_sing_box_tiny() {
  local root="$1" mk found=0
  while IFS= read -r mk; do
    sed -i -e 's/+sing-box\b/+sing-box-tiny/' \
           -e 's/select PACKAGE_sing-box\b/select PACKAGE_sing-box-tiny/' "$mk"
    grep -nE 'sing-box' "$mk" || true
    echo "已把 $mk 的 sing-box 依赖改指 sing-box-tiny"
    found=$((found + 1))
  done < <(grep -rlE '\+sing-box\b|select PACKAGE_sing-box\b' "$root" --include=Makefile |
    grep -v "/sing-box/Makefile$" || true)

  mk="$root/luci-app-homeproxy/Makefile"
  if [ -f "$mk" ]; then
    sed -i '/^LUCI_EXTRA_DEPENDS:=/d' "$mk"
    echo "已删除 $mk 的 LUCI_EXTRA_DEPENDS 版本约束"
  fi
  echo "共修正 $found 个 Makefile 对 full 版 sing-box 的引用"
}

# ---------------------------------------------------------------------------
# 精简 small 仓库 sing-box full 变体的构建标签
# ---------------------------------------------------------------------------
# 上游 full 变体写死一整排 tag，这里按需删掉不需要的，只留
#   http2legacy,with_quic,with_utls
# 去掉：with_acme / with_clash_api / with_dhcp / with_gvisor / with_tailscale /
#       with_wireguard。上游若改了这行内容则跳过并提示，不盲目改。
trim_sing_box_full_tags() {
  local mk="$1/sing-box/Makefile"
  local old='GO_PKG_TAGS:=http2legacy,with_acme,with_clash_api,with_dhcp,with_gvisor,with_quic,with_tailscale,with_utls,with_wireguard'
  local new='GO_PKG_TAGS:=http2legacy,with_quic,with_utls'
  if [ ! -f "$mk" ]; then
    echo "跳过 sing-box full tags 精简（找不到 $mk）"
    return 0
  fi
  if grep -qF "$old" "$mk"; then
    sed -i "s|$old|$new|" "$mk"
    grep -n "GO_PKG_TAGS" "$mk" | head -3
    echo "已把 $mk 的 full 变体构建标签精简为 http2legacy,with_quic,with_utls"
  else
    echo "未在 $mk 找到预期的 full 变体 GO_PKG_TAGS 行（上游可能已变更），跳过"
    grep -n "GO_PKG_TAGS" "$mk" | head -5 || true
  fi
}

# ---------------------------------------------------------------------------
# 用上游仓库里的同名包覆盖本地包
# ---------------------------------------------------------------------------
# 用法：replace_from_repo <仓库地址> <目标目录> <包名>...
#   <仓库地址> : git 地址（浅克隆，depth=1）
#   <目标目录> : 放本地包、要被覆盖的目录
#   <包名>...  : 从 <仓库地址> 里复制过来的包目录名
#
# 上游不存在的包只提示并跳过，不算失败，这样上游改名或删包时同一个调用仍可用。
# 克隆落在临时目录里，处理完就删；设 REPO_REF 可指定分支或标签。
replace_from_repo() {
  local repo="$1" dest="$2" ref="${REPO_REF:-}"
  local clone_dir pkg clone_args=(--depth=1)
  shift 2

  clone_dir=$(mktemp -d)
  [ -n "$ref" ] && clone_args+=(-b "$ref")
  git clone "${clone_args[@]}" "$repo" "$clone_dir"

  for pkg in "$@"; do
    if [ -d "$clone_dir/$pkg" ]; then
      echo "Replace $pkg ,removed $dest/$pkg"
      rm -rf "${dest:?}/$pkg"
      cp -a "$clone_dir/$pkg" "$dest/"
    else
      echo "Skip $pkg（上游 $repo 中不存在）"
    fi
  done

  rm -rf "$clone_dir"
  echo "处理完成：$*"
}

# ---------------------------------------------------------------------------
# 无条件替换：SmartDNS / Argon 主题 / Go / Rust
# ---------------------------------------------------------------------------
# 替换 SmartDNS：换成预编译的 smartdns-lite（含 WebUI），并清掉 feeds 里同名的旧 LuCI
git clone --depth=1 -b lite https://github.com/Ljzkirito/smartdns-openwrt package/smartdns-custom
rm -rf feeds/luci/applications/luci-app-smartdns && echo "removed feeds/luci/applications/luci-app-smartdns"
remove_feed_duplicates package/smartdns-custom

# 替换 luci-theme-argon：feeds 里版本偏旧，改用上游 master
rm -rf feeds/luci/themes/luci-theme-argon && echo "removed feeds/luci/themes/luci-theme-argon"
git clone https://github.com/jerrykuku/luci-theme-argon.git feeds/luci/themes/luci-theme-argon
# 去掉可能存在的 argon 配置页，避免与本仓库配置集冲突
if [ -d feeds/luci/applications/luci-app-argon-config ]; then
  echo "Found luci-app-argon-config, removing ..."
  rm -rf feeds/luci/applications/luci-app-argon-config
  find package/feeds -xtype l -delete 2>/dev/null || true
fi

# 换 Go 工具链：feeds 里是 1.23.12，换成 sbwml 的 27.x（Go 1.27.5），
# 新版包依赖的新语法/新 API 才有得用
rm -rf feeds/packages/lang/golang && echo "Update golang latest version"
git clone --depth=1 https://github.com/sbwml/packages_lang_golang feeds/packages/lang/golang

# 换 Rust 工具链：上游定期清理LLVM artifacts使得llvm.download-ci-llvm = true失败
rm -rf feeds/packages/lang/rust && echo "Update rust latest version"
git clone https://github.com/sbwml/packages_lang_rust feeds/packages/lang/rust

# ---------------------------------------------------------------------------
# 附加插件集（工作流输入 ADDITIONAL_PACKAGES）
# ---------------------------------------------------------------------------
# 每个仓库克隆到 package/ 下自己的目录（构建会递归扫描 package/）。feeds 里
# 安装过的同名包会被删掉，保证本地这份是唯一的一份。
ADDITIONAL_PACKAGES="${ADDITIONAL_PACKAGES:-none}"
# toolchain.config 放的是构建时才有的绝对路径（宿主 Go 的 GOROOT、LLVM/Clang 前缀），
# 由工作流的 Install LLVM toolchain / Configure golang-bootstrap 两步提前写进这个
# 片段。它跟档位无关、所有档位都要带：丢了 golang 那行会退回五级自举，丢了 BPF
# 那两行则是 dae/daed 编译 eBPF 时找不到 clang。排在第一位，片段内容顺序不影响取值。
ADDITIONAL_CONFIGS=(toolchain.config)

# 本脚本的工作目录是 ImmortalWrt/（工作流先 cd 进去再调用），但 CONFIG_FILE
# 是 Actions-MT7981 仓库根目录下 configs/ 里的文件名。这里一次性解析成绝对
# 路径，下面的 sed/cat 与存在性检查就不用关心当前目录。
WORKSPACE="${GITHUB_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CONFIG_PATH="$WORKSPACE/configs/$CONFIG_FILE"
[ -f "$CONFIG_PATH" ] || { echo "错误：找不到配置文件 $CONFIG_PATH" >&2; exit 1; }

case "$ADDITIONAL_PACKAGES" in
  helloworld)
    ADDITIONAL_CONFIGS+=(helloworld.config)
    git clone --depth=1 -b dev "$SSRP_REPO" package/helloworld
	# 需要 Go/Rust 交叉编译的核心换成 small 仓库的预编译版，省掉 CI 上的编译时间
	# （small 仓库没有 kcptun，保留 feeds/packages 自带的 kcptun）
	replace_from_repo "$SMALL_REPO" package/helloworld v2ray-geodata shadowsocks-rust shadow-tls tuic-client naiveproxy
	remove_upx_calls package/helloworld/mihomo package/helloworld/xray-core
	git clone --depth=1 -b v5 "$MosDNS_REPO" package/mosdns
	rm -rf package/helloworld/mosdns
	remove_feed_duplicates package/mosdns
	remove_feed_duplicates package/helloworld
    ;;
  passwall)
    ADDITIONAL_CONFIGS+=(passwall.config)
    git clone --depth=1 "$PW1_REPO" package/passwall-luci
    git clone --depth=1 "$PWP_REPO" package/passwall-packages
    # 上游包目录里也带一份 smartdns，与 package/smartdns-custom 重名，删掉
    rm -rf package/passwall-packages/smartdns && echo "Removed passwall-packages/smartdns"
    # 两个面板在 feeds 里也各有一份同名包，先删掉，只保留刚克隆进来的
    rm -rf feeds/luci/applications/{luci-app-passwall,luci-app-passwall2}
    replace_from_repo "$SMALL_REPO" package/passwall-packages shadowsocks-rust shadow-tls
    remove_feed_duplicates package/passwall-packages
    ;;
  passwall2)
    ADDITIONAL_CONFIGS+=(passwall2.config)
    git clone --depth=1 "$PW2_REPO" package/passwall-luci
    git clone --depth=1 "$PWP_REPO" package/passwall-packages
    # 同上：去掉重名的 smartdns，并清掉 feeds 里的两个面板
    rm -rf package/passwall-packages/smartdns && echo "Removed passwall-packages/smartdns"
    rm -rf feeds/luci/applications/{luci-app-passwall,luci-app-passwall2}
    replace_from_repo "$SMALL_REPO" package/passwall-packages shadowsocks-rust shadow-tls
    remove_feed_duplicates package/passwall-packages
    ;;
  nikki)
    ADDITIONAL_CONFIGS+=(nikki.config)
    git clone --depth=1 "$NIKKI_REPO" package/nikki
    remove_feed_duplicates package/nikki
    ;;
  daede-kenzok8)
    ADDITIONAL_CONFIGS+=(daede-kenzok8.config)
    git clone --depth=1 "$KDAE_REPO" package/daede
    rm -rf package/daede/{ci,docs,scripts,.github}
    replace_from_repo "$SMALL_REPO" package/daede v2ray-geodata
    rm -rf feeds/luci/applications/{luci-app-dae,luci-app-daed} \
      && echo "removed feeds/luci/applications/luci-app-dae,luci-app-daed"
    remove_feed_duplicates package/daede
    ;;
  all-small)
    ADDITIONAL_CONFIGS+=(small.config)
    git clone --depth=1 "$SMALL_REPO" package/small
    remove_feed_duplicates package/small
    # small.config 选的是 sing-box-tiny：homeproxy/passwall2/passwall/momo 写死依赖
    # full 版 sing-box，必须全部改指 tiny，否则 full 版会被拉起来互斥
    point_small_to_sing_box_tiny package/small
    # full 变体只保留 http2legacy,with_quic,with_utls，去掉其余可精简 tag
    trim_sing_box_full_tags package/small
    ;;
  *)
    echo "Additional packages: none"
    ;;
esac

# 把上面 case 选中的配置片段追加到 CONFIG_PATH（已解析成绝对路径），顺序就是
# 列出的顺序。工作流随后会把 CONFIG_FILE 移成 ImmortalWrt/.config，所以要赶在
# 那一步之前追加。
for cfg in "${ADDITIONAL_CONFIGS[@]}"; do
  CONFIG_FRAGMENT="$WORKSPACE/configs/$cfg"
  [ -f "$CONFIG_FRAGMENT" ] || { echo "错误：找不到配置文件 $CONFIG_FRAGMENT" >&2; exit 1; }
  printf '\n' >> "$CONFIG_PATH"
  echo "追加 $CONFIG_FRAGMENT 到 $CONFIG_PATH"
  cat "$CONFIG_FRAGMENT" >> "$CONFIG_PATH"
done
