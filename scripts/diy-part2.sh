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
SMALL_REPO="https://github.com/kenzok8/small"
SSRP_REPO="https://github.com/fw876/helloworld"
PW1_REPO="https://github.com/Openwrt-Passwall/openwrt-passwall"
PW2_REPO="https://github.com/Openwrt-Passwall/openwrt-passwall2"
PWP_REPO="https://github.com/Openwrt-Passwall/openwrt-passwall-packages"
MosDNS_REPO="https://github.com/sbwml/luci-app-mosdns"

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
# SmartDNS：feeds 里那份跟着 21.02 不动了，换成自维护仓库的 prebuilt 分支
# （smartdns 48.5.7，取 PikuZheng 的 with_ui 预编译包，不用在 CI 上编 C）。
# 同时带上 luci-app-smartdns-lite，主配置里默认开启的就是这个精简版。
git clone --depth=1 -b prebuilt https://github.com/Ljzkirito/smartdns-openwrt package/smartdns-custom
remove_feed_duplicates package/smartdns-custom

# Argon 主题：整仓克隆后钉到固定 commit（主题的 JS/CSS 常有回归，跟随 master 会漂）
rm -rf feeds/luci/themes/luci-theme-argon && echo "removed feeds/luci/themes/luci-theme-argon"
git clone https://github.com/jerrykuku/luci-theme-argon.git feeds/luci/themes/luci-theme-argon
git -C feeds/luci/themes/luci-theme-argon checkout 1991a8e29ef6a086fb566517675edc85b1be629a

# 换 Go 工具链：feeds 里是 1.19.x，换成 sbwml 的 27.x（Go 1.27.5），
# 新版包依赖的新语法/新 API 才有得用
rm -rf feeds/packages/lang/golang && echo "Update golang latest version"
git clone --depth=1 https://github.com/sbwml/packages_lang_golang feeds/packages/lang/golang

# Rust：21.02 的 feeds 里没有 rust 包（21.02 时代它还没进 packages），
# 而附加插件集里仍有需要 host rustc 的包，所以克隆 sbwml 维护的版本到
# package/lang/rust 提供它。
git clone https://github.com/sbwml/packages_lang_rust package/lang/rust

# ---------------------------------------------------------------------------
# 附加插件集（工作流输入 ADDITIONAL_PACKAGES）
# ---------------------------------------------------------------------------
# 每个仓库克隆到 package/ 下自己的目录（构建会递归扫描 package/）。feeds 里
# 安装过的同名包会被删掉，保证本地这份是唯一的一份。
ADDITIONAL_PACKAGES="${ADDITIONAL_PACKAGES:-none}"
# toolchain.config 放的是构建时才有的绝对路径（宿主 Go 的 GOROOT），
# 由工作流的 Configure golang-bootstrap 两步提前写进这个片段。
# 它跟档位无关、所有档位都要带。排在第一位，片段内容顺序不影响取值。
ADDITIONAL_CONFIGS=(toolchain.config)

# 本脚本的工作目录是 ImmortalWrt/（工作流先 cd 进去再调用），但 CONFIG_FILE
# 是 Actions-MT7981 仓库根目录下 configs/ 里的文件名。这里一次性解析成绝对
# 路径，下面的 sed/cat 与存在性检查就不用关心当前目录。
WORKSPACE="${GITHUB_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CONFIG_PATH="$WORKSPACE/configs/$CONFIG_FILE"
[ -f "$CONFIG_PATH" ] || { echo "错误：找不到配置文件 $CONFIG_PATH" >&2; exit 1; }

case "$ADDITIONAL_PACKAGES" in
  helloworld)
    # 克隆上游面板仓库，再替换需要交叉编译的核心包
    ADDITIONAL_CONFIGS+=(helloworld.config)
    git clone --depth=1 -b dev "$SSRP_REPO" package/helloworld
    # 这个子包依赖 firewall4，21.02 里没有该包，直接删掉（配置里对应的选项也已关闭）
    rm -rf package/helloworld/shadowsocks-libev && echo "removed package/helloworld/shadowsocks-libev"
    # 需要 Rust/Go 交叉编译的核心换成 small 仓库的预编译版，CI 上就不必再编 Rust/Go
    # （small 仓库没有 kcptun，不再覆盖；保留 feeds/packages 自带的 kcptun 20210922）
    replace_from_repo "$SMALL_REPO" package/helloworld v2ray-geodata shadowsocks-rust shadow-tls tuic-client naiveproxy
    # 这两个核心的 Makefile 里带 upx 压缩，去掉后既省一次宿主工具构建，也免了运行时解压
    remove_upx_calls package/helloworld/mihomo package/helloworld/xray-core
    git clone --depth=1 -b openwrt-21.02 "$MosDNS_REPO" package/mosdns
    # 上游仓库里也带一份 mosdns，与刚克隆的 package/mosdns 重名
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
    replace_from_repo "$SMALL_REPO" package/passwall-packages shadowsocks-rust shadow-tls shadowsocksr-libev
    # 21.02 里没有 libopenssl-legacy 这个包，留着这个依赖会在依赖检查阶段报错
    sed -i 's/ +libopenssl-legacy//g' package/passwall-packages/shadowsocksr-libev/Makefile
    remove_feed_duplicates package/passwall-packages
    ;;
  passwall2)
    ADDITIONAL_CONFIGS+=(passwall2.config)
    git clone --depth=1 "$PW2_REPO" package/passwall-luci
    git clone --depth=1 "$PWP_REPO" package/passwall-packages
    # 与上一档同样的处理：去掉重名包与 21.02 里不存在的依赖
    rm -rf package/passwall-packages/smartdns && echo "Removed passwall-packages/smartdns"
    rm -rf feeds/luci/applications/{luci-app-passwall,luci-app-passwall2}
    replace_from_repo "$SMALL_REPO" package/passwall-packages shadowsocks-rust shadow-tls shadowsocksr-libev
    sed -i 's/ +libopenssl-legacy//g' package/passwall-packages/shadowsocksr-libev/Makefile
    remove_feed_duplicates package/passwall-packages
    ;;
  all-small)
    # 一次装齐：四份片段按顺序追加，后追加的同名项覆盖先追加的
    ADDITIONAL_CONFIGS+=(helloworld.config passwall.config passwall2.config extra-small.config)
    git clone --depth=1 "$SMALL_REPO" package/small
    # small 仓库自带 mosdns / luci-app-mosdns / geo2txt，统一使用 MosDNS_REPO openwrt-21.02分支
    rm -rf package/small/{geo2txt,luci-app-mosdns,mosdns}
    git clone --depth=1 -b openwrt-21.02 "$MosDNS_REPO" package/mosdns
    remove_feed_duplicates package/mosdns
    # 以下包依赖 21.02 没有的 firewall4 / nftables 内核模块或 bpf-headers：
    # dae/daed 系（含合并面板 luci-app-daede）、honk 系、clashoo、momo、nikki、homeproxy、fchomo
    rm -rf package/small/{dae,daed,luci-app-daede,honk,luci-app-honk,clashoo,luci-app-clashoo,momo,luci-app-momo,nikki,luci-app-nikki,luci-app-homeproxy,luci-app-fchomo}
    # 21.02 里没有 libopenssl-legacy 这个包
    sed -i 's/ +libopenssl-legacy//g' package/small/shadowsocksr-libev/Makefile
    remove_feed_duplicates package/small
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
