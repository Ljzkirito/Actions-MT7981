#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# https://github.com/P3TERX/Actions-OpenWrt
# 文件名：diy-part1.sh
# 作用：feeds update 之前的定制（改动只在这里做，feeds 拉下来后再执行）
#

# 取消 dnsmasq 缓存、把 DNS 交给 smartdns；不修改 TTL。
# 当前未启用：需要时去掉注释即可。
#sed -i 's/cachesize\t8000/cachesize\t0/g' package/network/services/dnsmasq/files/dhcp.conf
#sed -i 's/mini_ttl\t3600/mini_ttl\t0/g' package/network/services/dnsmasq/files/dhcp.conf
