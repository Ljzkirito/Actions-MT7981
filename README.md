# Actions-MT7981

[![Build mt7981](https://github.com/Ljzkirito/Actions-MT7981/actions/workflows/Build_mt7981.yml/badge.svg)](https://github.com/Ljzkirito/Actions-MT7981/actions/workflows/Build_mt7981.yml)

使用 GitHub Actions 云编译 **ImmortalWrt**（MediaTek MT7981 / Filogic 820）固件。一次构建同时产出 **360 T7**（全盘 UBI / 原厂 108M 两种布局）与 **小米 WR30U**（ubootmod / mtkuboot）的固件，并自动发布到 Releases。

- 源码：[chasey-dev/immortalwrt-mt798x-rebase](https://github.com/chasey-dev/immortalwrt-mt798x-rebase)，分支 `25.12`。
- 基于 ImmortalWrt 25.12 + MTK SDK（Linux 6.12 内核、MTK 闭源 Wi-Fi 驱动），**不是** OpenWrt 主线，请勿与官方 ImmortalWrt/OpenWrt 固件混用。
- 工作流派生自 [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)。

## 固件特性

- **单一上游**：固定跟随 `chasey-dev/immortalwrt-mt798x-rebase` 的 `25.12` 分支。
- **双设备单次构建**：一次构建产出 360 T7（全盘 UBI / 108M）与 WR30U（ubootmod / mtkuboot）共四个 sysupgrade 固件。
- **可配固件选项**：LAN IP/掩码、512M 内存设备 DTS 补丁、256M 内存压缩、zram-swap、IPTV（msd_lite + omcproxy）、MTK EQoS。
- **默认基础包**：SmartDNS（`smartdns-lite` + WebUI）、Argon 主题、UPnP、WOL、定时重启、MTK Wi-Fi 配置页。
- **构建加速**：可选 `cachewrtbuild` 缓存 toolchain；关掉 `golang-bootstrap`，直接用 runner 上的 Go 编 `golang1.27`，省掉五级自举。
- **自动发布**：Release 标签为时间戳，附带构建信息与 `build.config`；自动清理旧 Release 与旧 workflow 运行记录。

## 支持的设备

| 设备 | 设备 profile | 固件产物 | 分区布局 | 坏块管理 |
| --- | --- | --- | --- | --- |
| 360 T7（Qihoo） | `qihoo_360t7` | `*-qihoo_360t7-squashfs-sysupgrade.itb` | 原厂 108M：`bl2 1M` + 固定 `u-boot-env` / `Factory` / `fip` + `ubi@0x580000`（108M） | UBI 原生（关闭 MTK-NMBM） |
| 360 T7（Qihoo） | `qihoo_360t7-ubi` | `*-qihoo_360t7-ubi-squashfs-sysupgrade.itb` | 全盘 UBI：`bl2 1M` + `ubi 127M` | UBI 原生（关闭 MTK-NMBM） |
| 小米 WR30U | `xiaomi_mi-router-wr30u-ubootmod` | `*-wr30u-ubootmod-squashfs-sysupgrade.itb` | ubootmod：`ubi@0x600000`，112M | 关闭 MTK-NMBM |
| 小米 WR30U | `xiaomi_mi-router-wr30u-mtkuboot` | `*-wr30u-mtkuboot-squashfs-sysupgrade.bin` | stock/custom：`ubi@0x600000`，112M | 启用 MTK-NMBM |

> **刷机前提**：四种固件的 BL2 / U-Boot 互不通用，必须与分区布局成套使用，混刷必然变砖。
> - `360t7`（108M）：本项目自带 `preloader.bin`（`mt7981-bl2 spim-nand-ddr3-1866`）+ `bl31-uboot.fip`（`mt7981_qihoo-360t7`）。**必须用这一套**——它的 U-Boot 只从 UBI 的 `fit` 卷启动，原厂/hanwckf U-Boot 读不懂。
> - `360t7-ubi`：[Yuzhii0718/uboot-airoha-mediatek](https://github.com/Yuzhii0718/uboot-airoha-mediatek)，布局 `spi-nand0:1024k(bl2),-(ubi)`，关闭 MTK-NMBM；或用构建产出的 `preloader.bin`（`spim-nand-ubi-ddr3-1866`）+ `bl31-uboot.fip`。
> - `wr30u-ubootmod`：[Yuzhii0718/bl-mt798x-dhcpd](https://github.com/Yuzhii0718/bl-mt798x-dhcpd)，Variant `ubootmod`，Version `2025` 或 `SP2`。
> - `wr30u-mtkuboot`：[hanwckf/bl-mt798x](https://github.com/hanwckf/bl-mt798x) 或 [Yuzhii0718/bl-mt798x-dhcpd](https://github.com/Yuzhii0718/bl-mt798x-dhcpd)，Variant `default`，Version `SP1`/`2025`/`SP2`。
>
> 从 21.02 分支（108M / 112M 布局）升级前，请先读完[分区布局与刷写](#分区布局与刷写重要)。

## 分区布局与刷写（重要）

本项目基于 ImmortalWrt 25.12（Linux 6.12），与上游 21.02 分支（Linux 5.4，`Yuzhii0718/immortalwrt-mt798x-hanwckf`）在**分区表、引导方式、转发架构**三处都不同。这一节把差异和升级动作写清楚，避免按老教程刷机变砖。

### 1. 360 T7：本项目提供两种布局

360 T7 是 128 MiB SPI NAND（128 KiB 擦除块 / 2 KiB 页）。两种布局的 `bl2` 都在 `0x0`（1 MiB），区别只在 **UBI 从哪里开始**：全盘 UBI 从 `0x100000` 起（127 MiB），108M 从 `0x580000` 起（108 MiB），中间那段保持原厂的固定 MTD 分区。

| 偏移 | 大小 | `qihoo_360t7-ubi`（全盘 UBI） | `qihoo_360t7`（原厂 108M） | 21.02 `360T7-108M` |
| --- | --- | --- | --- | --- |
| `0x000000` | 1 MiB | `bl2`（只读） | `bl2`（只读） | `BL2` |
| `0x100000` | 512 KiB | —（并入 UBI） | `u-boot-env`（只读） | `u-boot-env` |
| `0x180000` | 2 MiB | —（并入 UBI，卷 `factory`） | `Factory`（只读） | `Factory` |
| `0x380000` | 2 MiB | —（并入 UBI，卷 `fip`） | `fip`（只读） | `FIP` |
| `0x100000`–`0x8000000` | 127 MiB | **`ubi`**（`linux,ubi`）：卷 `factory` / `fip` / `fit` / `ubootenv` / `ubootenv2` | — | — |
| `0x580000` | 108 MiB | — | **`ubi`**（`linux,ubi`）：卷 `fit`，U-Boot 另建 `recovery` / `ubootenv` / `ubootenv2` / `rootfs_data` | **`ubi`**（经典 UBI）：`kernel` / `rootfs` / `rootfs_data` |
| `0x7180000` / `0x7280000` / `0x7300000` | 1 / 0.5 / 4 MiB | —（并入 UBI） | `config` / `factory` / `log`（只读） | `stock-config` / `stock-factory` / `stock-log` |
| `0x7700000`–`0x8000000` | 9 MiB | 可用（无 BMT 预留） | 未映射（BMT 预留池） | 未映射（BMT 预留池） |

要点：

- **全盘 UBI**：MTD 分区从 8 个减到 2 个，`u-boot-env`、`Factory`、`FIP` 全部变成 UBI 卷——`fip` 卷装 U-Boot FIP，`ubootenv` ×2 为冗余环境变量，`fit` 卷装 FIT（内核 + squashfs），`factory` 卷装原厂 Factory 数据。**引导器自己住在 UBI 里**，所以必须换成 UBI 版 BL2（`spim-nand-ubi-ddr3-1866`）。
- **108M**：分区偏移与原厂一致，`Factory` / `fip` / 尾部三个小分区都留在固定位置，只把 UBI 起点定在 `0x580000`。命名由来：stock 的 `ubi` + `firmware-1` + `plugin` 三段各 36 MiB 合并成 108 MiB。BL2 也是固定布局版（`spim-nand-ddr3-1866`），FIP 写回 `0x380000`。
- **根文件系统交付方式两代不同**：本项目的两种布局都用 `fit` 卷 + `root=/dev/fit0`（内核与 squashfs 打成 FIT，由 `fitblk` 暴露为根盘）；21.02 是经典 UBI（`kernel` / `rootfs` 卷 + `ubiblock`）。所以**即使分区表看起来一样，21.02 的固件与本项目的固件也不能互刷 sysupgrade**。
- **108M 的引导器不等于原厂**：本项目为 `qihoo_360t7` 单独构建 U-Boot（`package/boot/uboot-mediatek` 里的 `mt7981_qihoo-360t7`），启动流程是 `ubi read $loadaddr fit` → `bootm`，环境变量也存在 UBI 里（`CONFIG_ENV_UBI_PART="ubi"`）；MTD 里的 `u-boot-env` 分区在 U-Boot 视角下叫 `orig-env`，只作原厂环境备份。原厂/hanwckf U-Boot 找的是 `kernel` 卷，刷上去会停在 bootmenu 起不来。
- **Factory 数据偏移不变**：`eeprom@0x0`、MAC `@0x8000`，改变的是宿主（固定分区 vs UBI 卷），MAC 派生规则（LAN / WAN / 2.4G / 5G）一致。
- **尾部 9 MiB**：108M/21.02 留给 BMT 保留块池、不映射给内核；全盘 UBI 不使用 NMBM，坏块由 UBI 自己按 PEB 预留，因此能把 127 MiB 全部用上。

### 2. WR30U：三个变体的分区表完全一致，差异在“垫层”

`wr30u-ubootmod`、`wr30u-mtkuboot` 与 21.02 的 `112m` **偏移逐行相同**，换布局不涉及分区搬移。

| 偏移 | 大小 | `wr30u-ubootmod` | `wr30u-mtkuboot` | 21.02 `112m` |
| --- | --- | --- | --- | --- |
| `0x000000` | 1 MiB | `BL2`（只读） | `BL2` | `BL2` |
| `0x100000` | 256 KiB | `Nvram` | `Nvram` | `Nvram` |
| `0x140000` | 256 KiB | `Bdata` | `Bdata` | `Bdata` |
| `0x180000` | 2 MiB | `Factory`（只读，nvmem） | `Factory` | `Factory` |
| `0x380000` | 2 MiB | `FIP`（只读） | `FIP` | `FIP` |
| `0x580000` | 256 KiB | `crash`（只读） | `crash` | `crash` |
| `0x5c0000` | 256 KiB | `crash_log`（只读） | `crash_log` | `crash_log` |
| `0x600000` | 112 MiB | `ubi` + `linux,ubi`，仅 `fit` 卷 | `ubi`（经典分区） | `ubi`（经典分区） |
| `0x7600000` | 256 KiB | `KF`（只读） | `KF` | `KF` |
| `0x7640000`–`0x8000000` | 9.75 MiB | 未映射 | 未映射 | 未映射 |

| 维度 | `wr30u-ubootmod` | `wr30u-mtkuboot` | 21.02 `112m` |
| --- | --- | --- | --- |
| 坏块层 | 无（裸 MTD，UBI 自己管） | `mediatek,nmbm`（驱动内 BMT，参数对齐原厂） | `generic,nmbm`（独立 NMBM 虚拟 MTD，`forced-create`） |
| UBI 类型 | `linux,ubi` + `fit` 卷，`root=/dev/fit0` | 经典 UBI（kernel/rootfs 卷 + `ubiblock`） | 经典 UBI |
| 引导固件 | OpenWrt U-Boot | MTK U-Boot | hanwckf U-Boot |

### 3. 从 21.02 分支升级：刷写注意事项

**360 T7（108M → 本项目 108M，推荐）：偏移不变，但引导器与 rootfs 格式都变了。**

1. 备份 `Factory`（`eeprom@0x0`、MAC `@0x8000`）——它在本布局里仍是固定分区，刷机不会碰它，但先备份总没错。
2. 换引导器：写入 `preloader.bin`（`spim-nand-ddr3-1866`），再通过 Web recovery 写入 `bl31-uboot.fip`（落到 `0x380000` 的 `fip` 分区）。21.02 的 hanwckf BL2/U-Boot 找的是 `kernel` 卷，读不懂 `fit` 卷。
3. U-Boot 起来后在 bootmenu 里执行 `Initialize environment`（`ubi_create_env`），或直接 `run ubi_format`（`ubi detach` → `mtd erase ubi` → 重建），把经典 UBI 换成空的 UBI。
4. 用 Web recovery / TFTP 刷 `*-qihoo_360t7-squashfs-sysupgrade.itb`，U-Boot 的 `ubi_write_production` 会建 `fit` 卷并写入，首次启动自动建 `rootfs_data`。

> 因为 `Factory` 在固定分区，这条路径**不需要** `ubi_factory.bin` 转换，是 360 T7 各条迁移路径里最省事的一条。代价是可用空间仍是 108 MiB（尾部 9 MiB 留给 BMT）。

**360 T7（108M → 全盘 UBI）：不能直接 sysupgrade，需要转换分区。**

1. **先备份整片闪存**，至少单独备份 `Factory`（`eeprom@0x0`、MAC `@0x8000`）、`stock-config`、`stock-factory`、`stock-log`。UBI 转换不可逆，回退只能整片写回。
2. 写入 **UBI 版 BL2**（`spim-nand-ubi-ddr3-1866`）：108M 布局的 BL2 只认固定位置的 FIP，读不懂“FIP 在 UBI 卷里”的新布局。
3. 通过 U-Boot 的 Web recovery 写入 U-Boot FIP，之后 FIP 常驻 `fip` 卷。
4. 用本次构建产出的 `*-qihoo_360t7-ubi-recovery.itb`（initramfs）临时启动，进入内存系统。
5. 在 recovery 中整片建立 UBI，创建 `factory` / `fip` / `fit` / `ubootenv` / `ubootenv2` 五个卷，并把原 Factory 数据打包成 `ubi_factory.bin` 写入 `factory` 卷（卷内偏移保持 `0x0` / `0x8000` 不变）。
6. 最后刷 `*-qihoo_360t7-ubi-squashfs-sysupgrade.itb`。

> 转换细节以下游文档为准：[openwrt@b7af9b4](https://github.com/openwrt/openwrt/commit/b7af9b49f892f30a011f5cd5f7574a2e11fbb63e)、[Yuzhii0718/uboot-airoha-mediatek](https://github.com/Yuzhii0718/uboot-airoha-mediatek)。缺少第 5 步的 `factory` 卷，开机会因取不到 eeprom/MAC 而反复重启。

**360 T7（两个 profile 之间互转）**：从 108M 换到全盘 UBI 走上面第二条路径；从全盘 UBI 退回 108M 需要重写固定布局的 BL2（`spim-nand-ddr3-1866`）、把 FIP 写回 `0x380000`、并先从 `factory` 卷里导出 eeprom/MAC 再写回固定 `Factory` 分区——比正向更麻烦，动手前确认备份完整。

**WR30U（112M → `wr30u-ubootmod`）：偏移相同，但 rootfs 格式变了。** 21.02 是经典 UBI（`kernel`/`rootfs` 卷 + `ubiblock`），本项目是 FIT + `/dev/fit0`。必须同时更换为 `ubootmod` 版 BL2/U-Boot，旧固件的 sysupgrade 镜像不能沿用；`Factory` / `Bdata` 不需要动，但仍建议先备份。

**WR30U（112M → `wr30u-mtkuboot`）：布局最接近，但 NMBM 实现不同。** 两者都是经典 UBI、都启用 NMBM、偏移逐行一致，区别是 21.02 用 `generic,nmbm`（独立驱动），本项目用 `mediatek,nmbm`（SPI-NAND 驱动内置 BMT）。两者的 NMBM 签名/BMT 表**不保证互认**，升级时请由匹配的 BL2/U-Boot 重新初始化，或整片擦除后让首次启动重建坏块表，并保留 `Factory` / `Bdata` 备份。

**通用注意：**

- 四种固件之间都不能互刷 sysupgrade；跨机型、跨布局刷写必砖。
- 救砖需要 UART 或 MTK 下载工具，动手前确认手上有线。
- 升级完成后接口名会变（见下节），依赖 `eth0`/`eth1` 的脚本、mwan3 规则、防火墙 zone 需要同步修改。

### 4. 转发架构差异：DSA vs 厂商 gsw + HNAT

| 项目 | 21.02 / 5.4 | 25.12 / 6.12（本项目） |
| --- | --- | --- |
| 交换机驱动 | `gsw@0 = "mediatek,mt753x"`（厂商私有驱动） | `mdio` 下 `switch@1f = "mediatek,mt7531"`，DSA |
| GMAC | `gmac0` + `gmac1`（两个 CPU port） | 仅 `gmac0`（单一 CPU port） |
| 硬件 NAT | `&hnat`：`mtketh-wan = "eth1"`、`mtketh-lan = "eth0"`、`mtketh-max-gmac = <2>` | 无 `hnat` 节点，走 firewall4 的 flow offload |
| 接口命名 | `eth0` / `eth1`（WAN 是 `eth1`） | `wan` / `lan1`–`lan3`（DSA user port） |
| 交换机页 | LuCI「网络 → 交换机」（swconfig） | 无 swconfig，VLAN 写在 `/etc/config/network` 的 `bridge-vlan` |
| MAC / EEPROM | DTS 不声明，靠驱动与 `board.d` 约定读 Factory | `nvmem-cells` 显式声明 + `label-mac-device = &wan` |

实际影响：

- **接口名变了**，`eth1` 不再存在，按老名字写死的多拨/分流规则会失效；好处是 DSA 下接口名稳定，不随交换机端口映射漂移。
- **没有“交换机”页面了**，端口 VLAN、镜像、限速要改用 `bridge-vlan` 配置或 `bridge` 命令。
- **NAT 加速路径不同**：21.02 把 WAN 固定绑到 `eth1` 交给 HNAT，硬件里完成 NAT；本项目没有 HNAT 节点，靠 flow offload（软件路径 + 新内核 offload 机制）。开 flow offload 后吞吐接近，但与 SQM/QoS 同时启用时表现不同，需要实测。
- **LED 名从 `360t7:green` 变成 `green:status`**，自定义 LED 规则需跟着改。
- 内核从 5.4 升到 6.12，`earlycon` 不再由 DTS 注入，串口早期日志取决于 U-Boot 的 `bootargs`——救砖时别误判为“完全没启动”。

## 快速开始

1. Fork 本仓库。
2. 在 Fork 后的仓库进入 **Actions** 页，启用 workflows。
3. 选择左侧 **Build mt7981** → **Run workflow**，按需填写参数后运行。
4. 构建完成后在 **Releases** 下载固件。

工作流**仅支持手动触发**（`workflow_dispatch`）。

## 输入参数

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `ADDITIONAL_PACKAGES` | `none` | 是否附加插件集；`none` 表示只编基础固件，其余档位按需选择，取值见运行时的下拉项 |
| `LanIP` | `192.168.6.1/24` | LAN 地址（CIDR）。仅接受 RFC 1918 私有地址，前缀需在 `/8`、`/12`、`/16`（按网段）到 `/30` 之间，且不能是网络/广播地址；非法输入会告警并回退默认值 |
| `MEMORY_512M` | `false` | 512M 内存设备：勾选后应用 `patch/512m/0001-dts-memory-512m.patch`，将 360 T7 与 WR30U 的 DTS `memory` 节点从 256M 改为 512M；默认关闭。勾选时建议同时关闭仅针对 256M 的 `MEMORY_SHRINK_AGGRESS` |
| `MEMORY_SHRINK_AGGRESS` | `true` | `CONFIG_MTK_MEMORY_SHRINK_AGGRESS`，256M 内存设备建议开启 |
| `ZRAM_SWAP` | `false` | 安装 `zram-swap`（自动带上 `kmod-zram`） |
| `IPTV_PACKAGES` | `false` | 安装 `luci-app-msd_lite` + `luci-app-omcproxy` |
| `MTKEQOS` | `false` | 安装 `luci-app-eqos-mtk`，并带上它实际需要的 `tc-tiny` |
| `Cache` | `false` | 使用 `HiGarfield/cachewrtbuild` 缓存 toolchain |

## 构建流程

| 步骤 | 内容 | 超时 |
| --- | --- | --- |
| Check Server Performance | 打印 CPU/内存/磁盘信息（`lshw` 缺失时跳过） | - |
| Checkout | 检出本仓库 | - |
| Initialization environment | 先删掉 runner 上无关的预装 SDK（约 20 GB），再由 `scripts/init.sh` 装依赖：固定 `gcc-15`、现场编译 `padjffs2` 与 `po2lmo`（不装 llvm；dae/daed 要的 clang 由后面的 Install LLVM toolchain 步骤提供）；仅支持 Ubuntu 26.04 (resolute) | 15 min |
| Setup Go toolchain | `actions/setup-go@v7`，`go-version: oldstable`；只取 `GOROOT` 供下一步使用（脚本不再装 Go） | - |
| Configure golang-bootstrap | `scripts/golang.sh` 把 `CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT` 与 `CONFIG_GOLANG_BUILD_BOOTSTRAP=n` 写进 `configs/toolchain.config`，跳过 `golang-bootstrap` 的五级自举 | - |
| Install LLVM toolchain / Verify | 仅 `all-small` / `daede-kenzok8` 档执行：`sbwml/actions@install-llvm` 把 clang 解到 `/opt/clang`（跟随上游分支，版本随上游变），随后一步校验 `llc/opt/llvm-dis/llvm-strip` 与 `--target=bpfel` 可用；`CONFIG_BPF_TOOLCHAIN_HOST(_PATH)` 静态写在 `configs/toolchain.config` | - |
| Install latest UPX | `crazy-max/ghaction-upx@v4`（latest），供上游 Makefile 里仍保留 `upx` 调用的包使用 | - |
| Clone source code | `git clone -b 25.12 --depth=1` 到 `/workdir/ImmortalWrt` 并软链回工作区 | - |
| Apply patches | 按文件名顺序对 `patch/mt7981/*.patch` 执行 `patch -p1 --batch --forward`；目录不存在或没有 `.patch` 时打印提示并跳过（当前仓库未放置） | - |
| Apply 512M RAM device patch | 仅 `MEMORY_512M=true` 时执行：应用 `patch/512m/0001-dts-memory-512m.patch`，并校验两个 DTSI 的 512M 范围 | - |
| Cache Toolchain | 仅 `Cache=true` 时执行 | - |
| Load custom feeds (DIY_P1) | 仓库根有 `feeds.conf.default` 时先替换；再执行 `scripts/diy-part1.sh`（当前只保留注释掉的 dnsmasq 缓存改动） | - |
| Update feeds | `./scripts/feeds update -a` | - |
| Install feeds | `./scripts/feeds install -a` | - |
| Load custom configuration (DIY_P2) | `scripts/diy-part2.sh`：替换 SmartDNS、Argon 主题、Rust 工具链，切换 `golang/host` 默认版本，克隆所选插件集并追加配置片段；把各档共用的 `toolchain.config`（运行时工具链路径）与所选片段依次追加到主配置 | - |
| Configure firmware options | `scripts/configure-firmware.sh`：重写固件选项并替换 `config_generate` 中的 LAN IP/掩码 | - |
| Download package | 把配置移成 `.config`，`make defconfig`，`make download -j8`，清理 `dl/` 中小于 1KB 的失败下载 | 90 min |
| Compile the firmware | `make -j$(nproc)`，失败时回退 `make -j1 V=s` | 240 min |
| Check space usage | 打印磁盘占用（取消时也执行） | - |
| Upload bin directory | 仅 `UPLOAD_BIN_DIR=true` 时上传完整 `bin/` | - |
| Organize files | 删除 `bin/.../packages`，定位固件目录 | - |
| Upload firmware directory | 上传固件目录 artifact | - |
| Generate release tag | 标签 `YYYY.MM.DD-HHMM`，生成 `release.txt`（含源码仓库/分支/commit、配置、内核版本、输入参数、BL2/U-Boot 说明） | - |
| Upload firmware to release | 上传 `*sysupgrade*`、`*initramfs*`（360 T7 的 `*-recovery.itb`）与 `build.config`；`preloader.bin`、`bl31-uboot.fip` 随 artifact 上传 | - |
| Remove old Releases and Workflows | 保留最近 10 个 Release，删除 10 天前的 workflow 运行记录（仅本次编译成功时执行） | - |

## 构建产物

- **Artifact**
  - `ImmortalWrt_firmware_mt7981_<YYYYMMDDHHMM>`：固件目录（默认）。
  - `ImmortalWrt_bin_mt7981_<YYYYMMDDHHMM>`：完整 `bin/`，仅当仓库变量 `UPLOAD_BIN_DIR=true` 时上传（默认 `false`）。
- **Release**
  - 标签：`YYYY.MM.DD-HHMM`。
  - 资产：`immortalwrt*-sysupgrade.*`（360T7 的两个布局与 WR30U-ubootmod 为 `.itb`，WR30U-mtkuboot 为 `.bin`）、`immortalwrt*-recovery.itb`（initramfs，用于 360T7 的 UBI 转换）、`build.config`（本次构建使用的完整配置，便于复现）；`preloader.bin`、`bl31-uboot.fip` 等引导文件随 artifact 目录上传（每个 360T7 布局各一套，文件名带设备名）。
  - 说明：包含内核版本（从 `target/linux/generic/kernel-6.12` 解析）、源码 commit 链接、各输入参数与 BL2/U-Boot 搭配建议。

## 仓库结构

```
.
├── .github/workflows/Build_mt7981.yml  # 唯一的工作流，手动触发
├── .gitattributes                      # 统一 LF 行尾
├── configs/
│   ├── mt7981.config                   # 构建配置（上游 25.12 差分式配置）
│   └── *.config                        # 各档附加插件集的配置片段，按选择追加到主配置
├── patch/
│   └── 512m/0001-dts-memory-512m.patch # MEMORY_512M=true 时应用，与源码仓库无关
├── scripts/
│   ├── init.sh                         # 构建依赖安装（Ubuntu 26.04、root）
│   ├── diy-part1.sh                    # feeds update 之前执行
│   ├── diy-part2.sh                    # feeds install 之后执行（换包 + 追加插件集）
│   ├── golang.sh                       # 指定 golang 包的外部 bootstrap 根目录
│   └── configure-firmware.sh           # 固件选项 / LAN IP 处理
└── LICENSE                             # MIT
```

### configs 说明

`mt7981.config` 是**差分式配置**（类似 `diffconfig.sh` 的输出），只记录与上游默认值的差异，最终由 `make defconfig` 补全。因此其中看不到 `dnsmasq`、`firewall` 等默认包属于正常现象。

其余 `*.config` 是**配置片段**，由 `diy-part2.sh` 追加到主配置尾部，顺序即 `ADDITIONAL_CONFIGS` 里的顺序；`none` 档只追加 `toolchain.config`，并会从主配置里删掉 `kmod-tun`、`kmod-warp`。

`toolchain.config` 比较特殊：`CONFIG_BPF_TOOLCHAIN_HOST(_PATH)` 是**静态**两行（前缀固定 `/opt/clang`，由工作流的 `sbwml/actions@install-llvm` 解包决定），而 `CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT` 由 `golang.sh` 在构建时追加（GOROOT 只有跑起来才知道），所以它排在 `ADDITIONAL_CONFIGS` 第一位、所有档位都带。

### 补丁说明

| 目录 | 补丁 | 作用 |
| --- | --- | --- |
| `512m` | `0001` | 可选：把 360 T7 与 WR30U 共用 DTSI 的 `memory` 范围由 256M 改为 512M，仅 `MEMORY_512M=true` 时应用 |
| `mt7981` | `*.patch` | 需要给上游打补丁时在此放 `NNN-描述.patch`，按文件名顺序应用；当前仓库未放置 |

> 24.10 时代的 iwinfo / autocore / mt_wifi / 设备改名补丁已随上游合入或撤下，25.12 上不再需要。

## 自定义指南

### 1. 修改默认配置

直接编辑 `configs/mt7981.config`，或在本地 `make menuconfig` 后执行 `./scripts/diffconfig.sh > seed.config`，将差异合并进去。

```bash
git clone -b 25.12 --depth=1 https://github.com/chasey-dev/immortalwrt-mt798x-rebase.git
cd immortalwrt-mt798x-rebase
./scripts/feeds update -a && ./scripts/feeds install -a
cp defconfig/mt7981-ax3000.config .config
make menuconfig && make defconfig
./scripts/diffconfig.sh > seed.config
```

### 2. 换包源 / 增删插件

`scripts/diy-part2.sh` 顶部集中了所有上游地址，改这里即可切换镜像或分支。

脚本提供的辅助函数：

- `replace_from_repo <repo> <dest> <pkg>...`：用上游同名包覆盖本地包，可配合 `REPO_REF` 指定分支/标签。
- `remove_feed_duplicates <dir>`：删除 feeds 中与本地克隆重名的包及失效软链。
- `remove_upx_calls <dir>...`：删除 Makefile 中的 `upx` 调用与 `upx/host` 依赖（省掉一次 host 工具编译，也避免压缩产物在部分内核/文件系统上出错）。

### 3. Go 工具链 / 编译时间

Go 由 `actions/setup-go` 提供（`go-version: oldstable`），不走 apt；runner 的 tool cache 命中时零下载。

- **跳过五级自举**。`golang-bootstrap` 原本要用 1.4 → 1.17.13 → 1.20.14 → 1.22.12 → 1.24.13 连续编译五遍 Go，一次干净构建多花 60~100 分钟。`golang1.27/Makefile` 的 `Host/Compile` 里写的是 `GOROOT_BOOTSTRAP="$(BOOTSTRAP_DIR)"`，而 `golang-version.mk` 在 `CONFIG_GOLANG_BUILD_BOOTSTRAP=n` 时把 `BOOTSTRAP_DIR` 指向 `CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT`，于是脚本往配置写入：

  ```
  # CONFIG_GOLANG_BUILD_BOOTSTRAP is not set
  CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="/opt/hostedtoolcache/go/<版本>/x64"
  ```

  这样 `golang-bootstrap` 变成空包（依赖链仍在，警告消失、一次都不编译），`golang1.27/host` 用 setup-go 那份 Go 编一遍。路径取自 `steps.setup-go.outputs.GOROOT`，写入前会先删掉已有条目。
- **前置校验**：`bin/go` 可执行且 `src/` 存在（`make.bash` 要重编标准库），不会带着坏 GOROOT 编译十几分钟后才失败。
- 脚本也可本地单跑：`bash scripts/golang.sh configs/toolchain.config "$(go env GOROOT)"`，不传 GOROOT 时会自己问 `go env`。LLVM 那部分本地要自己解：`sudo mkdir -p /opt/clang && sudo tar --strip-components=1 -C /opt/clang -xf clang-23.0.1-x86_64-unknown-linux-gnu.tar.xz`（`/opt/clang` 是配置里写死的前缀）。

### 4. 新增补丁

把 `git format-patch` 生成的补丁放进 `patch/mt7981/`，以 `NNN-描述.patch` 命名（按文件名排序应用）。补丁必须能 `patch -p1` 应用；应用失败会因 `set -e` 直接终止构建。

### 5. 自定义 feeds

在仓库根目录放置 `feeds.conf.default`，工作流会在执行 `diy-part1.sh` 前用它替换上游同名文件。

### 6. 切换产物策略

编辑 `.github/workflows/Build_mt7981.yml` 的 `env`：

- `UPLOAD_BIN_DIR: true`：额外上传完整 `bin/`。
- `UPLOAD_RELEASE: false`：只上传 artifact，不发布 Release。
- `REPO_URL` / `REPO_BRANCH` / `CONFIG_FILE`：上游仓库、上游分支与使用的配置文件名（三者需互相匹配）。

## 注意事项

1. **仅手动触发**：工作流没有 `push`/`schedule` 触发器。
2. **构建时长**：全量编译通常 1.5–2.5 小时，插件越多越慢；编译步骤上限 240 分钟。
3. **首次登录**：默认 LAN 为 `192.168.6.1`，root 密码为空，请首次登录后立即设置。
4. **固件不通用**：ImmortalWrt 25.12 + Linux 6.12 内核 + 闭源 Wi-Fi 驱动，仅适配上表四种 profile 及各自对应的 BL2/U-Boot 与分区布局；跨布局、跨机型刷写会变砖，详见[分区布局与刷写](#分区布局与刷写重要)。
5. **上游漂移**：feeds、插件仓库或分支变更可能导致构建失败，需同步更新 `diy-part2.sh` 中的地址/提交。
6. **Release 清理**：仅保留最近 10 个 Release；更早的固件请自行备份。

## 参考与致谢

- [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt) 与[中文教程](https://p3terx.com/archives/build-openwrt-with-github-actions.html)
- [chasey-dev/immortalwrt-mt798x-rebase](https://github.com/chasey-dev/immortalwrt-mt798x-rebase)（继承 [padavanonly/immortalwrt-mt798x-6.6](https://github.com/padavanonly/immortalwrt-mt798x-6.6) 的 MTK 支持）
- [kenzok8/small](https://github.com/kenzok8/small)（附加插件集 / 代理插件仓库，`all-small` 档）
- [jerrykuku/luci-theme-argon](https://github.com/jerrykuku/luci-theme-argon)、[Ljzkirito/smartdns-openwrt](https://github.com/Ljzkirito/smartdns-openwrt)（`lite` 分支，预编译包取自 PikuZheng 的 `with_ui` 发行版）
- [HiGarfield/cachewrtbuild](https://github.com/HiGarfield/cachewrtbuild)、[ophub/delete-releases-workflows](https://github.com/ophub/delete-releases-workflows)
- [softprops/action-gh-release](https://github.com/softprops/action-gh-release)、[actions/upload-artifact](https://github.com/actions/upload-artifact)
- [OpenWrt](https://github.com/openwrt/openwrt)、[ImmortalWrt](https://github.com/immortalwrt/immortalwrt)
- 差分配置思路：[coolsnowwolf/lede#2288](https://github.com/coolsnowwolf/lede/issues/2288)
- 磁盘清理： [klttr/ActionsBuildOpenWRT](https://github.com/klttr/ActionsBuildOpenWRT)

## License

[MIT](LICENSE) © 2023 Ljzkirito；工作流骨架基于 [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)（MIT）。
