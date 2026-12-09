#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part1.sh
# 用途：OpenWrt DIY 脚本第 1 部分（feeds update 之前执行）
#
# 由工作流 step "Load custom feeds (DIY_P1_SH)" 调用：工作流先 cd 进
# ImmortalWrt/，再执行本脚本，所以下面的路径都是相对源码树根目录的。
# 此时 feeds 还没 update/install，改的是源码树自带的文件（include/、
# package/ 下的原包），因此这些改动对后续所有 feeds 包都生效。
#

# 取消Dnsmasq缓存，由smartdns负责。不修改ttl
#sed -i 's/cachesize\t8000/cachesize\t0/g' package/network/services/dnsmasq/files/dhcp.conf
#sed -i 's/mini_ttl\t3600/mini_ttl\t0/g' package/network/services/dnsmasq/files/dhcp.conf

# ---------------------------------------------------------------------------
# IPv6：拉平默认包，只保留 RA + SLAAC
# ---------------------------------------------------------------------------
# 上游 include/target.mk 的 DEFAULT_PACKAGES.router 里带的是 ipv6helper
# （它会往 DHCPv6 混合模式里塞一堆东西）。这里换成两个更小的包：
#   odhcp6c       —— WAN 侧 DHCPv6 client（前缀/地址）
#   odhcpd-ipv6only —— 只做 NDP/RA 的 odhcpd，DHCPv4 交给 dnsmasq
# 替换失败（上游改了写法）时只告警不中断：IPv6 是全量刷机才用得到的功能，
# 不值得让整个构建失败。
sed -i -E 's/^([[:space:]]*)ipv6helper(.*)$/\1odhcp6c odhcpd-ipv6only\2/' include/target.mk || \
echo "警告：未能替换 include/target.mk 中的 ipv6helper，继续构建" >&2

# 关闭 LAN 的 DHCPv6（保持 RA 为 server，仅用 SLAAC）；ipv6helper 已不在
# 默认包中，60-ipv6-hybrid 不会再把它覆盖回 hybrid。
# odhcpd.defaults 首次启动时生成 /etc/config/dhcp，所以直接改这个脚本：
#   1. dhcp.lan.dhcpv6 的行 → disabled（v4/v6/ra 三个值由同一个 case 决定，
#      V6MODE 是 static 时才 server，这里强制把它落成 disabled）
#   2. 删掉 ra_flags 的 managed-config 行与 other-config 行，不再额外写死标志位
#      （注意 odhcpd 在未显式配置 ra_flags 时仍默认带 O 标志，客户端只用
#      SLAAC 取地址、DHCPv6 取其它信息的需求本来也不需要 M 标志）
ODHCPD_DEFAULTS=package/network/services/odhcpd/files/odhcpd.defaults
sed -i -E 's|^(set dhcp\.lan\.dhcpv6=).*|\1disabled|' "$ODHCPD_DEFAULTS"
sed -i '/^add_list dhcp\.lan\.ra_flags=/d' "$ODHCPD_DEFAULTS"
