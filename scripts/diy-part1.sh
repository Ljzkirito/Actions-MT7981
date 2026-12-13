#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# https://github.com/P3TERX/Actions-OpenWrt
# 文件名：diy-part1.sh
# 用途：OpenWrt DIY 脚本第 1 部分（feeds update 之前执行）
#
# 由工作流 step "Load custom feeds (diy-part1.sh)" 调用：工作流先 cd 进
# ImmortalWrt/，再执行本脚本，所以下面的路径都是相对源码树根目录的。
# 此时 feeds 还没 update/install，改的是源码树自带的文件（include/、
# package/ 下的原包），因此这些改动对后续所有 feeds 包都生效。
#

# 取消Dnsmasq缓存，由smartdns负责。不修改ttl
#sed -i 's/cachesize\t8000/cachesize\t0/g' package/network/services/dnsmasq/files/dhcp.conf
#sed -i 's/mini_ttl\t3600/mini_ttl\t0/g' package/network/services/dnsmasq/files/dhcp.conf
