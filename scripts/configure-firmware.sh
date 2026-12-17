#!/bin/bash
#
# 按工作流输入配置固件选项（Actions-MT7981）。
#
# 由 .github/workflows/Build_mt7981.yml 的 "Configure firmware options" 步骤调用。
#
# 需要的环境变量：
#   CONFIG_FILE            仓库根目录 configs/ 下的构建配置文件名
#   LAN_IP                 CIDR 形式的 LAN IPv4 地址（仅 RFC 1918 私有地址，
#                          如 192.168.6.1/24）；前缀决定
#                          package/base-files/files/bin/config_generate 里的 LAN 掩码
#   MEMORY_SHRINK_AGGRESS  true/false
#   ZRAM_SWAP              true/false
#   IPTV_PACKAGES          true/false
#   MTKHQOS                true/false
#
# LAN_IP 必须是 RFC 1918 私有地址（10.0.0.0/8、172.16.0.0/12 或 192.168.0.0/16）
# 且带 /N 前缀；config_generate 里的掩码由该前缀推导（例如 /24 → 255.255.255.0）。
# 前缀不能小于该网段的块前缀（/8、/12、/16），否则子网会跨出 RFC 1918；最大 /30。
# 主机位不能全 0（网络地址）或全 1（广播地址），要用子网内可分配的主机地址。
#
# LAN_IP 非法时（格式错、不是 RFC 1918、前缀越界、或取了该子网的网络/广播地址），
# 脚本打印警告并回退到 DEFAULT_LAN_IP（192.168.6.1/24），而不是让构建失败。
#
# 在 Actions-MT7981 仓库根目录运行（GitHub Actions 就是这样）。设了
# $GITHUB_WORKSPACE 时脚本会切到该目录，否则保持当前目录；
# configs/CONFIG_FILE 与 ImmortalWrt/ 都相对它解析。
#
# 只改两层东西：
#   1. configs/<CONFIG_FILE> 里与下面几个选项有关的行（先删旧行再按输入重写，
#      所以输入永远压过配置文件里的默认值）
#   2. 源码树的 package/base-files/files/bin/config_generate —— 首次启动生成
#      /etc/config/network 的模板，LAN IP 与静态接口的默认掩码都在这里
set -euo pipefail

# GitHub Actions 总是在仓库根目录、且带 GITHUB_WORKSPACE 运行这一步；
# 没设该变量时保持当前目录，这样在本地仓库根目录直接跑也能用。
cd "${GITHUB_WORKSPACE:-$(pwd)}"

[ -n "${CONFIG_FILE:-}" ] || { echo "错误：未设置 CONFIG_FILE" >&2; exit 1; }
CONFIG_PATH="configs/$CONFIG_FILE"
[ -f "$CONFIG_PATH" ] || { echo "错误：找不到配置文件 $CONFIG_PATH" >&2; exit 1; }

# 先删掉下面这些选项的旧行，再重新追加，避免同一选项在配置里留下互相矛盾的副本。
# kmod-zram 只删不写：它是 zram-swap 的依赖，选中 zram-swap 时会被自动带上，
# 单独写 =y 反而会让"关掉 zram-swap"后还留一个没用的内核模块。
for cfg in \
  CONFIG_MTK_MEMORY_SHRINK_AGGRESS \
  CONFIG_PACKAGE_kmod-zram \
  CONFIG_PACKAGE_zram-swap \
  CONFIG_PACKAGE_luci-app-msd_lite \
  CONFIG_PACKAGE_luci-app-omcproxy \
  CONFIG_PACKAGE_mtkhqos_util \
  CONFIG_PACKAGE_luci-app-eqos-mtk \
  CONFIG_PACKAGE_tc-tiny \
  CONFIG_PACKAGE_kmod-ebtables-ipv6 \
  CONFIG_PACKAGE_ip6tables-nft \
  CONFIG_PACKAGE_iptables-mod-ipopt; do
  sed -i "/$cfg/d" "$CONFIG_PATH"
done

# 原文件末尾没有换行时也保证新追加的内容从新的一行开始
printf '\n' >> "$CONFIG_PATH"

# CONFIG_MTK_MEMORY_SHRINK_AGGRESS
if [ "${MEMORY_SHRINK_AGGRESS:-false}" = "true" ]; then
  echo "CONFIG_MTK_MEMORY_SHRINK_AGGRESS=y" >> "$CONFIG_PATH"
else
  echo "# CONFIG_MTK_MEMORY_SHRINK_AGGRESS is not set" >> "$CONFIG_PATH"
fi

# zram-swap（kmod-zram 作为它的依赖会被自动带上）
if [ "${ZRAM_SWAP:-false}" = "true" ]; then
  echo "CONFIG_PACKAGE_zram-swap=y" >> "$CONFIG_PATH"
else
  echo "# CONFIG_PACKAGE_zram-swap is not set" >> "$CONFIG_PATH"
fi

# IPTV（luci-app-msd_lite + luci-app-omcproxy）
if [ "${IPTV_PACKAGES:-false}" = "true" ]; then
  echo "CONFIG_PACKAGE_luci-app-msd_lite=y" >> "$CONFIG_PATH"
  echo "CONFIG_PACKAGE_luci-app-omcproxy=y" >> "$CONFIG_PATH"
else
  echo "# CONFIG_PACKAGE_luci-app-msd_lite is not set" >> "$CONFIG_PATH"
  echo "# CONFIG_PACKAGE_luci-app-omcproxy is not set" >> "$CONFIG_PATH"
fi

# MTK HQoS（luci-app-eqos-mtk + mtkhqos_util）
# eqos 的 Makefile 声明 +wget-ssl +tc +kmod-sched-core +kmod-ifb +ebtables-legacy(+utils)；
# 虚拟包 tc 由 tc-tiny（默认变体，精简版 tc）和 tc-full 提供，这里显式钉住 tc-tiny。
# eqos 实际还会调用 `iptables -j DSCP`（xt_DSCP 在 IPT_IPOPT 里）、
# `ebtables -p ipv6 -j mark`（ebt_ip6 在 kmod-ebtables-ipv6）和 `ip6tables` 命令；
# 24.10 的 iptables-mod-* 只 +libxtables +kmod-ipt-*，不再拉 iptables 二进制，
# ip6tables-nft 也不在默认包里，所以 MTKHQOS=true 时一并写入 tc-tiny /
# kmod-ebtables-ipv6 / ip6tables-nft / iptables-mod-ipopt，关闭时不留。
# （ebtables-legacy 由 eqos 自动拉取；tc-mod-iptables 在 24.10 已无此包。）
if [ "${MTKHQOS:-false}" = "true" ]; then
  echo "CONFIG_PACKAGE_luci-app-eqos-mtk=y" >> "$CONFIG_PATH"
  echo "CONFIG_PACKAGE_mtkhqos_util=y" >> "$CONFIG_PATH"
  echo "CONFIG_PACKAGE_tc-tiny=y" >> "$CONFIG_PATH"
  echo "CONFIG_PACKAGE_kmod-ebtables-ipv6=y" >> "$CONFIG_PATH"
  echo "CONFIG_PACKAGE_ip6tables-nft=y" >> "$CONFIG_PATH"
  echo "CONFIG_PACKAGE_iptables-mod-ipopt=y" >> "$CONFIG_PATH"
else
  echo "# CONFIG_PACKAGE_luci-app-eqos-mtk is not set" >> "$CONFIG_PATH"
  echo "# CONFIG_PACKAGE_mtkhqos_util is not set" >> "$CONFIG_PATH"
  echo "# CONFIG_PACKAGE_tc-tiny is not set" >> "$CONFIG_PATH"
  echo "# CONFIG_PACKAGE_kmod-ebtables-ipv6 is not set" >> "$CONFIG_PATH"
  echo "# CONFIG_PACKAGE_ip6tables-nft is not set" >> "$CONFIG_PATH"
  echo "# CONFIG_PACKAGE_iptables-mod-ipopt is not set" >> "$CONFIG_PATH"
fi

grep -n -E "CONFIG_(MTK_MEMORY_SHRINK_AGGRESS|PACKAGE_(kmod-zram|zram-swap|luci-app-msd_lite|luci-app-omcproxy|luci-app-eqos-mtk|mtkhqos_util|tc-tiny|kmod-ebtables-ipv6|ip6tables-nft|iptables-mod-ipopt))" "$CONFIG_PATH" || true

# LAN IP：CIDR 形式（RFC 1918 私有地址 + 前缀），例如 192.168.6.1/24。
DEFAULT_LAN_IP="192.168.6.1/24"
LAN_CIDR_RE='^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])/[0-9]{1,2}$'

# 把「私有 IPv4/前缀」解析成 LAN_ADDR、PREFIX、NETMASK。
# 输入非法时打印中文警告并返回 1。
lan_parse() {
  local input=$1 addr prefix ip1 ip2 ip3 ip4 min_prefix mask
  local ip_int host_bits host_mask host_part

  if ! printf '%s\n' "$input" | grep -Eq "$LAN_CIDR_RE"; then
    echo "警告：LanIP '$input' 格式不正确，应为 CIDR 形式（IPv4/前缀，例如 $DEFAULT_LAN_IP）" >&2
    return 1
  fi

  addr="${input%/*}"
  prefix="${input##*/}"

  IFS=. read -r ip1 ip2 ip3 ip4 <<< "$addr"
  case "$ip1.$ip2" in
    10.*)                            min_prefix=8 ;;
    172.1[6-9]|172.2[0-9]|172.3[01]) min_prefix=12 ;;
    192.168)                         min_prefix=16 ;;
    *)
      echo "警告：LanIP '$input' 中的地址 $addr 不是 RFC 1918 私有地址，仅支持 10.0.0.0/8、172.16.0.0/12、192.168.0.0/16" >&2
      return 1
      ;;
  esac

  prefix=$((10#$prefix))
  if [ "$prefix" -lt "$min_prefix" ] || [ "$prefix" -gt 30 ]; then
    echo "警告：LanIP '$input' 的前缀 /$prefix 无效，该网段允许 /$min_prefix 到 /30（前缀过小会超出 RFC 1918 网段，超过 /30 不可用）" >&2
    return 1
  fi

  # 主机位不能全为 0（网络地址）或全为 1（广播地址）。
  host_bits=$((32 - prefix))
  host_mask=$(( (1 << host_bits) - 1 ))
  ip_int=$(( (ip1 << 24) | (ip2 << 16) | (ip3 << 8) | ip4 ))
  host_part=$(( ip_int & host_mask ))
  if [ "$host_part" -eq 0 ]; then
    echo "警告：LanIP '$input' 中的地址 $addr 是该子网的网络地址（主机位全 0），请改用子网内可分配的主机地址" >&2
    return 1
  fi
  if [ "$host_part" -eq "$host_mask" ]; then
    echo "警告：LanIP '$input' 中的地址 $addr 是该子网的广播地址（主机位全 1），请改用子网内可分配的主机地址" >&2
    return 1
  fi

  LAN_ADDR="$addr"
  PREFIX="$prefix"
  mask=$(( (0xFFFFFFFF << (32 - PREFIX)) & 0xFFFFFFFF ))
  NETMASK="$(( (mask >> 24) & 255 )).$(( (mask >> 16) & 255 )).$(( (mask >> 8) & 255 )).$(( mask & 255 ))"
  return 0
}

# 输入非法时回退到默认值，而不是让构建失败。
LAN_INPUT="${LAN_IP:-$DEFAULT_LAN_IP}"
if ! lan_parse "$LAN_INPUT"; then
  echo "警告：LanIP 输入无效，已回退到默认值 $DEFAULT_LAN_IP" >&2
  LAN_INPUT="$DEFAULT_LAN_IP"
  lan_parse "$LAN_INPUT" || { echo "错误：默认值 $LAN_INPUT 无效" >&2; exit 1; }
fi

CONFIG_GENERATE="ImmortalWrt/package/base-files/files/bin/config_generate"
[ -f "$CONFIG_GENERATE" ] || { echo "错误：找不到 $CONFIG_GENERATE" >&2; exit 1; }
grep -qE '192\.168\.[0-9]{1,3}\.1' "$CONFIG_GENERATE" || {
  echo "错误：$CONFIG_GENERATE 中找不到可替换的 192.168.x.1 默认 LAN IP" >&2
  exit 1
}

# 替换默认 LAN IP 与默认静态接口掩码。
sed -i -E "s/192\.168\.[0-9]{1,3}\.1\b/$LAN_ADDR/g" "$CONFIG_GENERATE"
sed -i -E 's|netm=\$\{netmask:-"255\.255\.255\.0"\}|netm=${netmask:-"'"$NETMASK"'"}|' "$CONFIG_GENERATE"
grep -qF "netm=\${netmask:-\"$NETMASK\"}" "$CONFIG_GENERATE" || {
  echo "错误：未能把 $CONFIG_GENERATE 中的默认掩码改为 $NETMASK" >&2
  exit 1
}

echo "LAN IP 已设置为 $LAN_ADDR/$PREFIX（掩码 $NETMASK）："
grep -nF "$LAN_ADDR" "$CONFIG_GENERATE" || true
grep -nF "netm=\${netmask:-\"$NETMASK\"}" "$CONFIG_GENERATE" || true
