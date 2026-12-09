#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# https://github.com/P3TERX/Actions-OpenWrt
# 文件名：diy-part2.sh
# 作用：feeds install 之后的定制（换包、按需追加插件集）
#

# ---------------------------------------------------------------------------
# 上游仓库地址（换镜像或换分支只改这里）
# ---------------------------------------------------------------------------
SBWML_REPO="https://github.com/sbwml/openwrt_helloworld"
SSRP_REPO="https://github.com/fw876/helloworld"
PW1_REPO="https://github.com/Openwrt-Passwall/openwrt-passwall"
PW2_REPO="https://github.com/Openwrt-Passwall/openwrt-passwall2"
PWP_REPO="https://github.com/Openwrt-Passwall/openwrt-passwall-packages"
MosDNS_REPO="https://github.com/sbwml/luci-app-mosdns"
NIKKI_REPO="https://github.com/nikkinikki-org/OpenWrt-nikki"

# ---------------------------------------------------------------------------
# 删除 feeds 里与本地克隆重复的包
# ---------------------------------------------------------------------------
remove_feed_duplicates() {
  local repo_dir="$1" pkgdir pkgname
  [ -d "$repo_dir" ] || return 0
  for pkgdir in "$repo_dir"/*/; do
    [ -f "$pkgdir/Makefile" ] || continue
    pkgname=$(basename "$pkgdir")
    [ -n "$pkgname" ] || continue
    find feeds -type d -name "$pkgname" -prune \
      -exec sh -c '[ -f "$1/Makefile" ] && rm -rf "$1" && echo "removed $1"' _ {} \; 2>/dev/null || true
  done
  # 清掉 feeds install -a 留下的、指向已删目录的软链
  find package/feeds -xtype l -delete 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# 删除指定包目录里的 upx 调用
# ---------------------------------------------------------------------------
# 部分包在构建时会用 upx 压二进制。压缩的代价大于收益：先要编一个 host 版 upx，
# 产物在某些内核/文件系统上会出错，运行时解压还会掩盖真实二进制体积。
# 只改写传进来的目录，让已经复制好的未压缩二进制被安装。
# 用法：remove_upx_calls <包目录>...
remove_upx_calls() {
  [ "$#" -gt 0 ] || { echo "remove_upx_calls: 用法: remove_upx_calls <包目录>..." >&2; return 1; }
  local dir file count=0
  # 匹配 "$(STAGING_DIR_HOST)/bin/upx ..." 与裸写的 "upx -..."
  local pat='STAGING_DIR[^[:space:]]*/bin/upx|(^|[[:space:];:()])upx[[:space:]]+-'

  for dir in "$@"; do
    [ -d "$dir" ] || { echo "跳过 upx 清理（目录不存在）：$dir"; continue; }
    while IFS= read -r file; do
      grep -qE "$pat" "$file" || continue
      # 同时删掉 upx 命令和 "upx/host" 这条构建依赖
      sed -i -E -e "\#$pat#d" \
               -e '/^[[:space:]]*PKG_BUILD_DEPENDS/ s#[[:space:]]+upx/host##g' "$file"
      echo "移除 upx 命令：$file"
      count=$((count + 1))
    done < <(find "$dir" -type f -name Makefile)
  done
  echo "已清理 $count 个 Makefile 中的 upx 命令"
}

# ---------------------------------------------------------------------------
# 用上游仓库里的同名包覆盖本地包
# ---------------------------------------------------------------------------
# 用法：replace_from_repo <仓库地址> <目标目录> <包名>...
#   <仓库地址> : 要克隆的 git 地址（浅克隆，depth=1）
#   <目标目录> : 存放待覆盖包的目录
#   <包名>...  : 要从仓库里复制过来的包目录名
#
# 上游已经没有的包只打印提示并跳过，所以上游删包或改名时同一行调用不会让构建失败。
# 克隆落在临时目录里，结束即删；设 REPO_REF 可指定分支或标签。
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
fi

# 换 Go 工具链：feeds 里是 1.23.12，换成 sbwml 的 27.x（Go 1.27.5），
# 新版包依赖的新语法/新 API 才有得用
rm -rf feeds/packages/lang/golang && echo "Update golang latest version"
git clone --depth=1 https://github.com/sbwml/packages_lang_golang feeds/packages/lang/golang

# 换 Rust 工具链：feeds 里版本偏旧，编不动较新的 Rust 包
rm -rf feeds/packages/lang/rust && echo "Update rust latest version"
git clone https://github.com/sbwml/packages_lang_rust feeds/packages/lang/rust

# ---------------------------------------------------------------------------
# 附加插件集（工作流输入 ADDITIONAL_PACKAGES）
# ---------------------------------------------------------------------------
# 选中的仓库会克隆到 package/ 下各自的目录（构建时会递归扫描 package/）。
# feeds 里同名的包会被删掉，保证实际编的是本地这份。
ADDITIONAL_PACKAGES="${ADDITIONAL_PACKAGES:-none}"
ADDITIONAL_CONFIGS=()

# 本脚本的工作目录是 ImmortalWrt/（工作流调用前已经 cd 进去），而 CONFIG_FILE
# 是 Actions-MT7981 仓库 configs/ 下的文件名。这里先解析成绝对路径，后面的
# sed/cat 和存在性检查就不用关心当前目录。
WORKSPACE="${GITHUB_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CONFIG_PATH="$WORKSPACE/configs/$CONFIG_FILE"
[ -f "$CONFIG_PATH" ] || { echo "错误：找不到配置文件 $CONFIG_PATH" >&2; exit 1; }

case "$ADDITIONAL_PACKAGES" in
  helloworld)
    ADDITIONAL_CONFIGS+=(helloworld.config)
    git clone --depth=1 -b dev "$SSRP_REPO" package/helloworld
	# 需要 Go/Rust 交叉编译的核心换成预编译版，省掉 CI 上的编译时间
	replace_from_repo "$SBWML_REPO" package/helloworld v2ray-geodata kcptun shadowsocks-rust shadow-tls tuic-client naiveproxy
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
    # 该仓库自带一份 smartdns，和上面换好的那份重名，删掉
    rm -rf package/passwall-packages/smartdns && echo "Removed passwall-packages/smartdns"
    # 两个插件集的 LuCI 面板互斥，清掉 feeds 里的两份，只留刚克隆的
    rm -rf feeds/luci/applications/{luci-app-passwall,luci-app-passwall2}
    replace_from_repo "$SBWML_REPO" package/passwall-packages shadowsocks-rust shadow-tls
    remove_feed_duplicates package/passwall-packages
    ;;
  passwall2)
    ADDITIONAL_CONFIGS+=(passwall2.config)
    git clone --depth=1 "$PW2_REPO" package/passwall-luci
    git clone --depth=1 "$PWP_REPO" package/passwall-packages
    # 同上：去掉重名的 smartdns，并清掉 feeds 里的两个面板
    rm -rf package/passwall-packages/smartdns && echo "Removed passwall-packages/smartdns"
    rm -rf feeds/luci/applications/{luci-app-passwall,luci-app-passwall2}
    replace_from_repo "$SBWML_REPO" package/passwall-packages shadowsocks-rust shadow-tls
    remove_feed_duplicates package/passwall-packages
    ;;
  nikki)
    ADDITIONAL_CONFIGS+=(nikki.config)
    git clone --depth=1 "$NIKKI_REPO" package/nikki
    remove_feed_duplicates package/nikki
    ;;
  all-sbwml)
    # 一次装齐：五份片段按顺序追加，后追加的同名项覆盖先追加的
    ADDITIONAL_CONFIGS+=(helloworld.config passwall.config passwall2.config nikki.config other.config)
    git clone --depth=1 "$SBWML_REPO" package/helloworld
    git clone --depth=1 -b v5 "$MosDNS_REPO" package/mosdns
    remove_feed_duplicates package/mosdns
    rm -rf package/helloworld/smartdns && echo "Removed package/helloworld/smartdns"
    remove_feed_duplicates package/helloworld
    ;;
  *)
    # none：没有附加插件集时这两个内核模块没人用，从配置里删掉省体积
    sed -i "/CONFIG_PACKAGE_kmod-tun/d" "$CONFIG_PATH"
    sed -i "/CONFIG_PACKAGE_kmod-warp/d" "$CONFIG_PATH"
    echo "Additional packages: none, removed kmod-tun and kmod-warp in $CONFIG_PATH"
    ;;
esac

# 把上面 case 分支选中的配置片段按顺序追加到 CONFIG_PATH（绝对路径）。
# 工作流稍后才会把 CONFIG_FILE 移成 ImmortalWrt/.config，这里仍在仓库根可达时执行。
for cfg in "${ADDITIONAL_CONFIGS[@]}"; do
  CONFIG_FRAGMENT="$WORKSPACE/configs/$cfg"
  [ -f "$CONFIG_FRAGMENT" ] || { echo "错误：找不到配置文件 $CONFIG_FRAGMENT" >&2; exit 1; }
  printf '\n' >> "$CONFIG_PATH"
  echo "追加 $CONFIG_FRAGMENT 到 $CONFIG_PATH"
  cat "$CONFIG_FRAGMENT" >> "$CONFIG_PATH"
done
