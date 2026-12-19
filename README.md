# Actions-MT7981

[![Build mt7981](https://github.com/Ljzkirito/Actions-MT7981/actions/workflows/Build_mt7981.yml/badge.svg)](https://github.com/Ljzkirito/Actions-MT7981/actions/workflows/Build_mt7981.yml)

使用 GitHub Actions 云编译 **ImmortalWrt**（MediaTek MT7981 / Filogic 820）固件。一次构建同时产出 **360 T7** 与 **小米 WR30U** 两台设备的固件，并自动发布到 Releases。

- 源码：[hanwckf/immortalwrt-mt798x](https://github.com/hanwckf/immortalwrt-mt798x)、[Yuzhii0718/immortalwrt-mt798x-hanwckf](https://github.com/Yuzhii0718/immortalwrt-mt798x-hanwckf)，分支 `openwrt-21.02`。
- 基于 MTK SDK（Linux 5.4 内核——`hanwckf` 源为 5.4.284、`Yuzhii0718` 源为 5.4.302；MTK Wi-Fi 驱动 7673），**不是** OpenWrt 主线，请勿与官方 23.05/24.10 固件混用。
- 工作流派生自 [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)。

## 固件特性

- **双源码可选**：`hanwckf` 原版或 `Yuzhii0718` 分支（后者已在源码里合入若干 iwinfo/mt_wifi 修复，默认）。
- **双设备单次构建**：同时生成 360 T7 与 WR30U 的 sysupgrade 固件（`CONFIG_TARGET_MULTI_PROFILE`）。
- **可配固件选项**：LAN IP/掩码、256M 内存压缩、zram-swap、IPTV（msd_lite + omcproxy）、MTK EQoS。
- **默认基础包**：SmartDNS（`luci-app-smartdns-lite` + 预编译 smartdns）、Argon 主题、UPnP、WOL、定时重启、`mtwifi-cfg`、`turboacc-mtk`。
- **IPv6 精简**：用 `odhcp6c` + `odhcpd-ipv6only` 取代 `ipv6helper`，LAN 只做 RA + SLAAC，不开 DHCPv6。
- **MTK 加速**：HNAT / WARP v2 编入内核，turboacc 的 flow offloading 默认关闭（`NO_FASTPATH`）。
- **构建加速**：可选 `cachewrtbuild` 缓存 toolchain；Go 直接复用 runner 的 Go 作为 bootstrap，省掉一次 Go 自举编译。
- **自动发布**：Release 标签为时间戳，附带构建信息与 `build.config`；自动清理旧 Release 与旧 workflow 运行记录。

## 支持的设备

| 设备 | 设备 profile | 分区 |
| --- | --- | --- |
| 360 T7（Qihoo） | `qihoo-360-t7-108M` | 108M |
| 小米 WR30U | `xiaomi_mi-router-wr30u-112m` | 112M |

> **刷机前提**：仅适用于 108M/112M 大分区（stock/custom partition layout + MTK-NMBM）。请先刷入配套的 BL2 + U-Boot：
> - [hanwckf/bl-mt798x](https://github.com/hanwckf/bl-mt798x)
> - [Yuzhii0718/bl-mt798x-dhcpd](https://github.com/Yuzhii0718/bl-mt798x-dhcpd)（Variant：`default`，Version：`SP1`或`2025`）

## 快速开始

1. Fork 本仓库。
2. 在 Fork 后的仓库进入 **Actions** 页，启用 workflows。
3. 选择左侧 **Build mt7981** → **Run workflow**，按需填写参数后运行。
4. 构建完成后在 **Releases** 下载固件。

工作流**仅支持手动触发**（`workflow_dispatch`）。

## 输入参数

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `REPO` | `Yuzhii0718` | 源码仓库：`hanwckf` 或 `Yuzhii0718`，同时决定用哪个补丁目录与 `configs/mt7981-*.config` |
| `ADDITIONAL_PACKAGES` | `none` | 是否附加插件集；可选值见运行时的下拉项，`none` 表示只编基础固件 |
| `LanIP` | `192.168.6.1/24` | LAN 地址（CIDR）。仅接受 RFC 1918 私有地址，前缀需在 `/8`、`/12`、`/16`（按网段）到 `/30` 之间，且不能是网络/广播地址；非法输入会告警并回退默认值 |
| `MEMORY_SHRINK_AGGRESS` | `true` | `CONFIG_MTK_MEMORY_SHRINK_AGGRESS`，256M 内存设备建议开启 |
| `ZRAM_SWAP` | `false` | 安装 `zram-swap`（自动带上 `kmod-zram`） |
| `IPTV_PACKAGES` | `false` | 安装 `luci-app-msd_lite` + `luci-app-omcproxy` |
| `MTKEQOS` | `false` | 安装 `luci-app-eqos-mtk`，并带上它实际需要的 `tc-tiny`、`ebtables`、`kmod-ebtables-ipv6`、`ip6tables`、`iptables-mod-ipopt` |
| `Cache` | `false` | 使用 `HiGarfield/cachewrtbuild` 缓存 toolchain |

两点容易被忽略的行为：

- `ADDITIONAL_PACKAGES=none` 时，`scripts/diy-part2.sh` 会从配置里删掉 `CONFIG_PACKAGE_kmod-tun`、`CONFIG_PACKAGE_kmod-warp`（不附加插件集就没人用它们，能省一点内核体积）。
- `LanIP`、`MEMORY_SHRINK_AGGRESS`、`ZRAM_SWAP`、`IPTV_PACKAGES`、`MTKEQOS` 这五项**永远优先于** `configs/mt7981-*.config` 里的同名条目：`scripts/configure-firmware.sh` 会先删掉配置中的旧行再按参数重写。所以配置文件里写着 `zram-swap=y`，只要 `ZRAM_SWAP=false`，最终固件里就没有它。

## 构建环境

runner 固定 `ubuntu-24.04`（AMD64），各工具来源如下：

| 组件 | 来源 | 说明 |
| --- | --- | --- |
| 宿主 GCC | `scripts/init.sh`，apt 钉 `gcc-13` | 固件里的交叉编译器与此无关（由源码树 `toolchain/gcc/Config.version` 决定，8.4.0） |
| Go | `actions/setup-go`，`go-version: oldstable` | 兼作 golang 的 bootstrap 根，见[自定义指南](#3-go-引导golangsh) |
| UPX | `crazy-max/ghaction-upx`，`version: latest` | 当前 5.3.x，只装不用（见下方 `remove_upx_calls`） |
| Node.js | 随 apt 的 `uglifyjs` 一起装 | noble 的 `uglifyjs` 依赖 `nodejs`，所以没有单独的 `setup-node` 步骤 |
| LLVM / Clang | 不安装 | 镜像自带 16–18；本链路（arm64 musl + 5.4 内核）不调用 clang，只有编 BPF/native-tools 才需要 |
| `padjffs2`、`po2lmo` | `init.sh` 现场从 `openwrt-21.02` 源码编译 | 与 21.02 的镜像布局/ LuCI 分支对齐 |
| apt 依赖 | `init.sh`（约 80 个包，含钉版本的 `gcc-13`/`g++-13`） | `scripts/init.sh` 硬性检查：Ubuntu 24.04 + x86_64 + root |

另外工作流在初始化前会删掉 runner 上与本构建无关的预装 SDK（dotnet / android / ghc / CodeQL / chromium 等，约 20 GB），并把源码克隆到 `/workdir`（nvme，速度更快）。

## 构建流程

| # | 步骤 | 内容 | 超时 |
| --- | --- | --- | --- |
| 1 | Check Server Performance | 打印 CPU 型号/核心数、内存、磁盘、`df -hT`（提示自选插件过多时的 CPU 压力） | - |
| 2 | Checkout | `actions/checkout@v7` | - |
| 3 | Initialization environment | 清理预装 SDK → `scripts/init.sh` 装依赖 → 设时区 → 建 `/workdir` | 15 min |
| 4 | Setup Go toolchain | `actions/setup-go@v7`，`oldstable`，关闭自带缓存 | - |
| 5 | Install latest UPX | `crazy-max/ghaction-upx@v4`，`install-only` | - |
| 6 | Clone source code | `git clone -b openwrt-21.02 --depth=1` 到 `/workdir/ImmortalWrt`，并软链回工作区 | - |
| 7 | Configure golang-bootstrap | `scripts/golang.sh`：把 runner 的 `GOROOT` 写进配置，跳过 bootstrap 编译 | - |
| 8 | Apply patches | 按文件名顺序对 `patch/<REPO>/*.patch` 执行 `patch -p1 --batch --forward`；目录为空则跳过 | - |
| 9 | Cache Toolchain | 仅 `Cache=true` 时执行 | - |
| 10 | Load custom feeds (DIY_P1) | 可选替换 `feeds.conf.default`；执行 `scripts/diy-part1.sh` | - |
| 11 | Update feeds | `./scripts/feeds update -a` | - |
| 12 | Install feeds | `./scripts/feeds install -a` | - |
| 13 | Load custom configuration (DIY_P2) | 执行 `scripts/diy-part2.sh`：换 SmartDNS/Argon/Go/Rust，克隆所选插件集并追加配置片段 | - |
| 14 | Configure firmware options | `scripts/configure-firmware.sh`：按输入重写固件选项，替换 `config_generate` 中的 LAN IP/掩码 | - |
| 15 | Download package | 配置移入 `.config`，`make defconfig`，`make download -j8`，清理 `dl/` 中 <1KB 的失败下载 | 90 min |
| 16 | Compile the firmware | `make -j$(nproc)`，失败时回退 `make -j1 V=s` | 240 min |
| 17 | Check space usage | `df -hT` | - |
| 18 | Upload bin directory | 仅 `UPLOAD_BIN_DIR=true` 时上传完整 `bin/` | - |
| 19 | Organize files | 删除 `bin/.../packages`，记录固件目录 | - |
| 20 | Upload firmware directory | 上传固件目录 artifact | - |
| 21 | Generate release tag | 标签 `YYYY.MM.DD-HHMM`，生成 `release.txt`（源码/分支/commit、配置、内核版本、输入参数、BL2/U-Boot 说明） | - |
| 22 | Upload firmware to release | 上传 `immortalwrt*.bin` 与 `build.config` | - |
| 23 | Remove old Releases and Workflows | 保留最近 10 个 Release，删除 10 天前的 workflow 运行记录 | - |

## 构建产物

- **Artifact**
  - `ImmortalWrt_firmware_mt7981_<YYYYMMDDHHMM>`：固件目录（默认）。
  - `ImmortalWrt_bin_mt7981_<YYYYMMDDHHMM>`：完整 `bin/`，仅当仓库变量 `UPLOAD_BIN_DIR=true` 时上传（默认 `false`）。
- **Release**
  - 标签：`YYYY.MM.DD-HHMM`。
  - 资产：`immortalwrt*.bin`、`build.config`（本次构建使用的完整配置，便于复现）。
  - 说明：包含内核版本（从 `include/kernel-5.4` 的 `LINUX_KERNEL_HASH-5.4.x` 解析）、源码 commit 链接、各输入参数与 BL2/U-Boot 搭配建议。

## 仓库结构

```
.
├── .github/workflows/Build_mt7981.yml  # 唯一的工作流，手动触发
├── .gitattributes                      # 统一 LF 行尾
├── configs/
│   ├── mt7981-Yuzhii0718.config        # Yuzhii0718 源码的构建配置
│   ├── mt7981-hanwckf.config           # hanwckf 源码的构建配置
│   └── *.config                        # 各档附加插件集的配置片段
├── patch/
│   ├── Yuzhii0718/*.patch              # 选择 Yuzhii0718 时按序应用
│   ├── hanwckf/*.patch                 # 选择 hanwckf 时按序应用
│   └── delete/*.patch                  # 已撤下的补丁，仅存档，不参与构建
├── scripts/
│   ├── init.sh                         # 构建依赖安装（Ubuntu 24.04、root）
│   ├── diy-part1.sh                    # feeds update 之前执行（IPv6 默认包）
│   ├── diy-part2.sh                    # feeds install 之后执行（包源替换 / 插件集）
│   ├── configure-firmware.sh           # 固件选项 / LAN IP 处理
│   └── golang.sh                       # 把 runner 的 Go 写成 golang 的 bootstrap 根
└── LICENSE                             # MIT
```

### configs 说明

- `mt7981-*.config` 是**差分式配置**（类似 `diffconfig.sh` 的输出），只记录与上游默认值的差异，最终由 `make defconfig` 补全。因此其中看不到 `dnsmasq`、`firewall` 等默认包属于正常现象。
- 两份主配置只差一行：Wi-Fi 固件来源。`hanwckf` 用驱动内置默认固件（`CONFIG_MTK_MT_WIFI_MT7981_DEFAULT_FIRMWARE=y`），`Yuzhii0718` 用带日期的固件版本（`CONFIG_MTK_MT_WIFI_MT7981_20260601=y`）。
- `configs/` 下其余 `.config` 是**配置片段**，由 `diy-part2.sh` 按所选档位顺序追加到主配置尾部。

### 补丁说明

按文件名顺序应用，`999-*` 固定最后执行（它会删掉前面补丁所在文件的上下文，必须放在最后才能无偏移应用）。

| 目录 | 补丁 | 作用 |
| --- | --- | --- |
| `Yuzhii0718` | `006` | luci-app-turboacc-mtk：修复 CPU 使用率显示（后端首次采样无基线时短间隔重采样、缓存容错；前端在轮询回调里刷新 CPU 行）。Yuzhii0718 上游已包含 conntrack / CPU 两个功能提交（对应 `hanwckf/004`、`005`），所以目录里没有这两条 |
| | `999` | luci-app-turboacc-mtk：移除 MT798x 用不到的 Flow offloading 死代码（`hasFLOWOFFLOADING`、`fastpath_fo_hw` 等）。**必须最后应用** |
| `hanwckf` | `001` | autocore：给 `luci-mod-status-autocore` 的 ACL 补上 switch 端口状态等 ubus 权限 |
| | `002` | autocore：issue #353，GSW 交换机改用 `swconfig` 逐口读取真实流量 |
| | `003` | 把 `mt7981-360-t7(-108M)` 改名为 `qihoo-360-t7(-108M)`，厂商改为 Qihoo。**只有 hanwckf 需要**：Yuzhii0718 上游已自行改名，所以它的目录里没有这条 |
| | `004` | luci-app-turboacc-mtk：移植上游 `250eb8cb`，加速状态页增加活动连接（conntrack）显示 |
| | `005` | luci-app-turboacc-mtk：移植上游 `38406e08`，加速状态页增加 CPU 使用率显示 |
| | `006` | luci-app-turboacc-mtk：修复 CPU 使用率显示（内容同 `Yuzhii0718/006`，在 `005` 之后应用） |
| | `999` | luci-app-turboacc-mtk：移除 Flow offloading 死代码（内容同 `Yuzhii0718/999`）。**必须最后应用** |
| `delete` | `000` | PPP 拆除时轮询等待 `wan_6` 消失（已撤下） |

## 自定义指南

### 1. 修改默认配置

直接编辑 `configs/mt7981-<REPO>.config`，或在本地 `make menuconfig` 后执行 `./scripts/diffconfig.sh > seed.config`，将差异合并进去。

```bash
git clone -b openwrt-21.02 --depth=1 https://github.com/Yuzhii0718/immortalwrt-mt798x-hanwckf.git
cd immortalwrt-mt798x-hanwckf
./scripts/feeds update -a && ./scripts/feeds install -a
cp defconfig/mt7981-ax3000.config .config
make menuconfig && make defconfig
./scripts/diffconfig.sh > seed.config
```

### 2. 换包源 / 增删插件

`scripts/diy-part2.sh` 顶部集中了所有上游地址，改这里即可切换镜像或分支。

脚本提供的辅助函数：

- `replace_from_repo <repo> <dest> <pkg>...`：用上游同名包覆盖本地包，可配合 `REPO_REF` 指定分支/标签；上游没有的包会跳过而不报错。
- `remove_feed_duplicates <dir>`：删除 feeds 中与本地克隆重名的包，并清理失效软链。
- `remove_upx_calls <dir>...`：删除 Makefile 中的 `upx` 调用与 `upx/host` 依赖（去掉后既省一次 host 工具构建，也不必在运行时解压）。

### 3. Go 引导（golang.sh）

`diy-part2.sh` 把 `feeds/packages/lang/golang` 换成了 [sbwml/packages_lang_golang](https://github.com/sbwml/packages_lang_golang)（单包新布局，当前 Go 1.27.5）。新布局默认要下载 `go1.24.6` 源码包并先编一遍它当 bootstrap；`scripts/golang.sh` 把 runner 上的 Go 写进 `CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT`，直接拿它编译 1.27.5，省掉这一步。

```bash
GOLANG_BOOTSTRAP_ROOT="$(go env GOROOT)" bash scripts/golang.sh configs/mt7981-Yuzhii0718.config
```

`GOROOT` 必须完整（有 `bin/go` 和 `src/`）。改工作流里 `setup-go` 的 `go-version` 换的只是 bootstrap 用的 Go；最终编进固件的 Go 版本由 `diy-part2.sh` 里克隆的 sbwml 仓库决定。

### 4. 新增补丁

把 `git format-patch` 生成的补丁放进 `patch/<REPO>/`，以 `NNN-描述.patch` 命名（按文件名排序应用）。补丁必须能 `patch -p1` 应用；应用失败会因 `set -e` 直接终止构建。

### 5. 自定义 feeds

在仓库根目录放置 `feeds.conf.default`，工作流会在执行 `diy-part1.sh` 前用它替换上游同名文件。

### 6. 切换产物策略

编辑 `.github/workflows/Build_mt7981.yml` 的 `env`：

- `UPLOAD_BIN_DIR: true`：额外上传完整 `bin/`。
- `UPLOAD_RELEASE: false`：只上传 artifact，不发布 Release。
- `REPO_BRANCH`：上游分支（需与源码仓库实际分支一致）。

## 注意事项

1. **仅手动触发**：工作流没有 `push`/`schedule` 触发器。
2. **构建时长**：全量编译通常 1.5–2.5 小时，插件越多越慢；编译步骤上限 240 分钟。
3. **首次登录**：默认 LAN 为 `192.168.6.1`，root 密码为空，请首次登录后立即设置。
4. **固件不通用**：MTK SDK 5.4 内核 + 闭源 Wi-Fi 驱动，仅适配上述两台设备及对应 U-Boot/分区布局。
5. **上游漂移**：feeds、插件仓库或分支变更可能导致构建失败，需同步更新 `diy-part2.sh` 中的地址/提交。目前 `luci-theme-argon` 钉了 commit，其余按分支最新。
6. **Release 清理**：仅保留最近 10 个 Release；更早的固件请自行备份。

## 参考与致谢

- [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt) 与[中文教程](https://p3terx.com/archives/build-openwrt-with-github-actions.html)
- [hanwckf/immortalwrt-mt798x](https://github.com/hanwckf/immortalwrt-mt798x)、[Yuzhii0718/immortalwrt-mt798x-hanwckf](https://github.com/Yuzhii0718/immortalwrt-mt798x-hanwckf)
- [kenzok8/small](https://github.com/kenzok8/small)（附加插件集 / 代理插件仓库，`all-small` 档）
- [sbwml/luci-app-mosdns](https://github.com/sbwml/luci-app-mosdns)（MosDNS 包源）
- [sbwml/packages_lang_golang](https://github.com/sbwml/packages_lang_golang)、[sbwml/packages_lang_rust](https://github.com/sbwml/packages_lang_rust)
- [jerrykuku/luci-theme-argon](https://github.com/jerrykuku/luci-theme-argon)
- [Ljzkirito/smartdns-openwrt](https://github.com/Ljzkirito/smartdns-openwrt)（`prebuilt` 分支，源码来自 [PikuZheng/smartdns](https://github.com/PikuZheng/smartdns) 的 `with_ui` 预编译包）
- [HiGarfield/cachewrtbuild](https://github.com/HiGarfield/cachewrtbuild)、[ophub/delete-releases-workflows](https://github.com/ophub/delete-releases-workflows)
- [softprops/action-gh-release](https://github.com/softprops/action-gh-release)、[actions/upload-artifact](https://github.com/actions/upload-artifact)、[crazy-max/ghaction-upx](https://github.com/crazy-max/ghaction-upx)
- [OpenWrt](https://github.com/openwrt/openwrt)、[ImmortalWrt](https://github.com/immortalwrt/immortalwrt)
- 差分配置思路：[coolsnowwolf/lede#2288](https://github.com/coolsnowwolf/lede/issues/2288)
- 磁盘清理：[klttr/ActionsBuildOpenWRT](https://github.com/klttr/ActionsBuildOpenWRT)

## License

[MIT](LICENSE) © 2023 Ljzkirito；工作流骨架基于 [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)（MIT）。
