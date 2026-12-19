# Actions-MT7981

[![Build mt7981](https://github.com/Ljzkirito/Actions-MT7981/actions/workflows/Build_mt7981.yml/badge.svg)](https://github.com/Ljzkirito/Actions-MT7981/actions/workflows/Build_mt7981.yml)

使用 GitHub Actions 云编译 **ImmortalWrt**（MediaTek MT7981 / Filogic 820）固件。一次构建同时产出 **360 T7** 与 **小米 WR30U** 两台设备的固件，并自动发布到 Releases。

- 源码：[padavanonly/immortalwrt-mt798x-6.6](https://github.com/padavanonly/immortalwrt-mt798x-6.6)、[Yuzhii0718/immortalwrt-mt798x-6.6-padavanonly](https://github.com/Yuzhii0718/immortalwrt-mt798x-6.6-padavanonly)，分支 `openwrt-24.10-6.6`。
- 基于 ImmortalWrt 24.10 + MTK SDK（Linux 6.6 内核、MTK 闭源 Wi-Fi 驱动），**不是** OpenWrt 主线，请勿与官方 ImmortalWrt/OpenWrt 固件混用。
- 工作流派生自 [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)。

## 固件特性

- **双源码可选**：`padavanonly` 原版或 `Yuzhii0718` 分支（两者分支都是 `openwrt-24.10-6.6`）。
- **双设备单次构建**：同时生成 360 T7 与 WR30U 的 sysupgrade 固件。
- **可配固件选项**：LAN IP/掩码、512M 内存设备 DTS 补丁、256M 内存压缩、zram-swap、IPTV（msd_lite + omcproxy）、MTK EQoS。
- **默认基础包**：SmartDNS（预编译 `smartdns-lite` + WebUI）、Argon 主题、UPnP、WOL、定时重启、MTK Wi-Fi 配置页。
- **构建加速**：可选 `cachewrtbuild` 缓存 toolchain；Go 直接复用 runner 的工具链作为 bootstrap，跳过 golang 包的自举编译。
- **自动发布**：Release 标签为时间戳，附带构建信息与 `build.config`；自动清理旧 Release 与旧 workflow 运行记录。

## 支持的设备

| 设备 | 设备 profile | ubi 分区 |
| --- | --- | --- |
| 360 T7（Qihoo） | `qihoo_360t7` | 108M（0x6c00000） |
| 小米 WR30U | `xiaomi_mi-router-wr30u-ubootmod` | 112M（0x7000000） |

> **刷机前提**：两台设备都要先刷入配套的 BL2 + U-Boot，固件只适配上表的 108M/112M ubi 布局。
> - [hanwckf/bl-mt798x](https://github.com/hanwckf/bl-mt798x)
> - [Yuzhii0718/bl-mt798x-dhcpd](https://github.com/Yuzhii0718/bl-mt798x-dhcpd)：Variant 要与固件 profile 对应（WR30U 是 `ubootmod`，360 T7 用 `default`），Version 用 `2025`（或 `SP1`/`SP2`）；具体以该仓库 README 的板型说明为准。
>
> 分区不一致时固件能刷入但起不来，务必先确认板型与变体。

## 快速开始

1. Fork 本仓库。
2. 在 Fork 后的仓库进入 **Actions** 页，启用 workflows。
3. 选择左侧 **Build mt7981** → **Run workflow**，按需填写参数后运行。
4. 构建完成后在 **Releases** 下载固件。

工作流**仅支持手动触发**（`workflow_dispatch`）。

## 输入参数

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `REPO` | `Yuzhii0718` | 源码仓库：`padavanonly` 或 `Yuzhii0718` |
| `ADDITIONAL_PACKAGES` | `none` | 是否附加插件集；`none` 表示只编基础固件，其余档位按需选择，取值见运行时的下拉项 |
| `LanIP` | `192.168.6.1/24` | LAN 地址（CIDR）。仅接受 RFC 1918 私有地址，前缀需在 `/8`、`/12`、`/16`（按网段）到 `/30` 之间，且不能是网络/广播地址；非法输入会告警并回退默认值 |
| `MEMORY_512M` | `false` | 512M 内存设备：勾选后应用 `patch/512m/0001-dts-memory-512m.patch`，把 360 T7 与 WR30U 的 DTS `memory` 节点从 256M 改为 512M；默认关闭。勾选时建议同时关闭仅针对 256M 的 `MEMORY_SHRINK_AGGRESS` |
| `MEMORY_SHRINK_AGGRESS` | `true` | `CONFIG_MTK_MEMORY_SHRINK_AGGRESS`，256M 内存设备建议开启 |
| `ZRAM_SWAP` | `false` | 安装 `zram-swap`（自动带上 `kmod-zram`） |
| `IPTV_PACKAGES` | `false` | 安装 `luci-app-msd_lite` + `luci-app-omcproxy` |
| `MTKEQOS` | `false` | 安装 `luci-app-eqos-mtk`，并带上它实际需要的 `tc-tiny`、`kmod-ebtables-ipv6`、`ip6tables-nft`、`iptables-mod-ipopt` |
| `Cache` | `false` | 使用 `HiGarfield/cachewrtbuild` 缓存 toolchain |

> 表中 `MEMORY_SHRINK_AGGRESS`、`ZRAM_SWAP`、`IPTV_PACKAGES`、`MTKEQOS` 四个布尔参数**永远优先于** `configs/mt7981-*.config` 里的同名条目：`scripts/configure-firmware.sh` 会先删掉配置中的旧行再按参数重写。所以配置文件里写着 `zram-swap=y`，只要 `ZRAM_SWAP=false`，最终固件里就没有它。

## 构建流程

| 步骤 | 内容 | 超时 |
| --- | --- | --- |
| Check Server Performance | 打印 CPU/内存/磁盘信息（整盘按 `lsblk -d` 计数） | - |
| Checkout | 检出本仓库 | - |
| Initialization environment | 先删掉 runner 上无关的预装 SDK（约 20 GB），再由 `scripts/init.sh` 装依赖：固定 `gcc-13`、74 个 apt 包，现场编译 `padjffs2` 与 `po2lmo`；仅支持 Ubuntu 24.04 (noble) | 15 min |
| Setup Go toolchain | `actions/setup-go@v7`，`go-version: oldstable`；只取 `GOROOT` 供下一步使用（脚本不再装 Go） | - |
| Configure golang-bootstrap | `scripts/golang.sh` 把 setup-go 的 `GOROOT` 写进 `configs/toolchain.config` 的 `CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT`，跳过 golang 包的五级自举 | - |
| Install / Verify LLVM toolchain | 仅 `all-small` / `daede-kenzok8` 档执行：`sbwml/actions@install-llvm` 把 clang 解到 `/opt/clang`，随后校验 `llc/opt/llvm-dis/llvm-strip` 与 `--target=bpfel` 可用；`CONFIG_BPF_TOOLCHAIN_HOST(_PATH)` 静态写在 `configs/toolchain.config` | - |
| Install latest UPX | `crazy-max/ghaction-upx@v4`（latest），供上游 Makefile 里仍保留 `upx` 调用的包使用 | - |
| Clone source code | 按 `REPO` 选仓库与配置，`git clone -b openwrt-24.10-6.6 --depth=1` 到 `/workdir/ImmortalWrt` 并软链回工作区 | - |
| Apply patches | 按文件名顺序对 `patch/<REPO>/*.patch` 执行 `patch -p1 --batch --forward`；目录不存在或没有 `.patch` 时打印提示并跳过（当前仓库未按源码仓库放补丁） | - |
| Apply 512M RAM device patch | 仅 `MEMORY_512M=true` 时执行：应用 `patch/512m/0001-dts-memory-512m.patch`，并校验两个 DTS 的 512M 范围 | - |
| Cache Toolchain | 仅 `Cache=true` 时执行 | - |
| Load custom feeds (DIY_P1) | 仓库根有 `feeds.conf.default` 时先替换；再执行 `scripts/diy-part1.sh` | - |
| Update feeds | `./scripts/feeds update -a` | - |
| Install feeds | `./scripts/feeds install -a` | - |
| Load custom configuration (DIY_P2) | `scripts/diy-part2.sh`：替换 SmartDNS、Argon 主题、Go/Rust 工具链，克隆所选插件集；先追加各档共用的 `toolchain.config`，再追加所选片段 | - |
| Configure firmware options | `scripts/configure-firmware.sh`：重写固件选项并替换 `config_generate` 中的 LAN IP/掩码 | - |
| Download package | 把配置移成 `.config`，`make defconfig`，`make download -j8`，清理 `dl/` 中小于 1KB 的失败下载 | 90 min |
| Compile the firmware | `make -j$(nproc)`，失败时回退 `make -j1 V=s` | 240 min |
| Check space usage | 打印磁盘占用（取消时也执行） | - |
| Upload bin directory | 仅 `UPLOAD_BIN_DIR=true` 时上传完整 `bin/` | - |
| Organize files | 删除 `bin/.../packages`，定位固件目录 | - |
| Upload firmware directory | 上传固件目录 artifact | - |
| Generate release tag | 标签 `YYYY.MM.DD-HHMM`，生成 `release.txt`（含源码仓库/分支/commit、配置、内核版本、输入参数、BL2/U-Boot 说明） | - |
| Upload firmware to release | 上传 `immortalwrt*.bin` 与 `build.config` | - |
| Remove old Releases and Workflows | 保留最近 10 个 Release，删除 10 天前的 workflow 运行记录（仅本次编译成功时执行） | - |

## 构建产物

- **Artifact**
  - `ImmortalWrt_firmware_mt7981_<YYYYMMDDHHMM>`：固件目录（默认）。
  - `ImmortalWrt_bin_mt7981_<YYYYMMDDHHMM>`：完整 `bin/`，仅当仓库变量 `UPLOAD_BIN_DIR=true` 时上传（默认 `false`）。
- **Release**
  - 标签：`YYYY.MM.DD-HHMM`。
  - 资产：`immortalwrt*.bin`、`build.config`（本次构建使用的完整配置，便于复现）。
  - 说明：包含内核版本（从 `include/kernel-6.6` 解析）、源码 commit 链接、各输入参数与 BL2/U-Boot 搭配建议。

## 仓库结构

```
.
├── .github/workflows/Build_mt7981.yml  # 唯一的工作流，手动触发
├── .gitattributes                      # 统一 LF 行尾
├── configs/
│   ├── mt7981-Yuzhii0718.config        # Yuzhii0718 源码的构建配置
│   ├── mt7981-padavanonly.config       # padavanonly 源码的构建配置
│   └── *.config                        # 各档附加插件集的配置片段，按选择追加到主配置
├── patch/
│   └── 512m/0001-dts-memory-512m.patch # MEMORY_512M=true 时应用，与源码仓库无关
├── scripts/
│   ├── init.sh                         # 构建依赖安装（Ubuntu 24.04、root）
│   ├── diy-part1.sh                    # feeds update 之前执行
│   ├── diy-part2.sh                    # feeds install 之后执行（换包 + 追加插件集）
│   ├── golang.sh                       # 指定 golang 包的外部 bootstrap 根目录
│   └── configure-firmware.sh           # 固件选项 / LAN IP 处理
└── LICENSE                             # MIT
```

### configs 说明

`mt7981-*.config` 是**差分式配置**（类似 `diffconfig.sh` 的输出），只记录与上游默认值的差异，最终由 `make defconfig` 补全。因此其中看不到 `dnsmasq`、`firewall` 等默认包属于正常现象。

其余 `*.config` 是**配置片段**，由 `diy-part2.sh` 追加到主配置尾部，顺序即 `ADDITIONAL_CONFIGS` 里的顺序；`none` 档只追加 `toolchain.config`，并会从主配置里删掉 `kmod-tun`、`kmod-warp`。

`toolchain.config` 比较特殊：`CONFIG_BPF_TOOLCHAIN_HOST(_PATH)` 是**静态**两行（前缀固定 `/opt/clang`，由工作流的 `sbwml/actions@install-llvm` 决定），`CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT` 由 `golang.sh` 在构建时追加（GOROOT 只有跑起来才知道），所以它排在 `ADDITIONAL_CONFIGS` 第一位、所有档位都带。

### 补丁说明

| 目录 | 补丁 | 作用 |
| --- | --- | --- |
| `512m` | `0001` | 可选：把 360 T7 与 WR30U DTS 的 `memory` 范围由 256M 改为 512M，仅 `MEMORY_512M=true` 时应用 |
| `<REPO>` | `*.patch` | 按源码仓库存放，目录名需与 `REPO` 取值一致（`padavanonly` / `Yuzhii0718`），按文件名顺序应用；当前仓库未放置 |

## 自定义指南

### 1. 修改默认配置

直接编辑 `configs/mt7981-<REPO>.config`，或在本地 `make menuconfig` 后执行 `./scripts/diffconfig.sh > seed.config`，将差异合并进去。

```bash
git clone -b openwrt-24.10-6.6 --depth=1 https://github.com/Yuzhii0718/immortalwrt-mt798x-6.6-padavanonly.git
cd immortalwrt-mt798x-6.6-padavanonly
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

新增档位时记得同步 `configs/<档位>.config` 与 `ADDITIONAL_PACKAGES` 的 `options`。

### 3. 新增补丁

把 `git format-patch` 生成的补丁放进 `patch/<REPO>/`，以 `NNN-描述.patch` 命名（按文件名排序应用）。补丁必须能 `patch -p1` 应用；应用失败会因 `set -e` 直接终止构建。与源码仓库无关的补丁（例如 `512m`）单独放一个目录，由对应步骤显式应用。

### 4. 自定义 feeds

在仓库根目录放置 `feeds.conf.default`，工作流会在执行 `diy-part1.sh` 前用它替换上游同名文件。

### 5. 切换产物策略

编辑 `.github/workflows/Build_mt7981.yml` 的 `env`：

- `UPLOAD_BIN_DIR: true`：额外上传完整 `bin/`。
- `UPLOAD_RELEASE: false`：只上传 artifact，不发布 Release。
- `REPO_BRANCH`：上游分支（需与源码仓库实际分支一致）。

## 注意事项

1. **仅手动触发**：工作流没有 `push`/`schedule` 触发器。
2. **构建时长**：全量编译通常 1.5–2.5 小时，插件越多越慢；编译步骤上限 240 分钟。
3. **首次登录**：默认 LAN 为 `192.168.6.1`，root 密码为空，请首次登录后立即设置。
4. **固件不通用**：ImmortalWrt 24.10 + Linux 6.6 内核 + 闭源 Wi-Fi 驱动，仅适配上述两台设备及对应的 U-Boot/分区布局。
5. **上游漂移**：feeds、插件仓库或分支变更可能导致构建失败，需同步更新 `diy-part2.sh` 中的地址/提交。
6. **Release 清理**：仅保留最近 10 个 Release；更早的固件请自行备份。
7. **512M 补丁**：只改 DTS 的 `memory` 节点，不改 U-Boot；设备实际内存不足 512M 时不要勾选。

## 参考与致谢

- [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt) 与[中文教程](https://p3terx.com/archives/build-openwrt-with-github-actions.html)
- [padavanonly/immortalwrt-mt798x-6.6](https://github.com/padavanonly/immortalwrt-mt798x-6.6)、[Yuzhii0718/immortalwrt-mt798x-6.6-padavanonly](https://github.com/Yuzhii0718/immortalwrt-mt798x-6.6-padavanonly)
- [jerrykuku/luci-theme-argon](https://github.com/jerrykuku/luci-theme-argon)、[Ljzkirito/smartdns-openwrt](https://github.com/Ljzkirito/smartdns-openwrt)（`lite` 分支，预编译包取自 PikuZheng 的 `with_ui` 发行版）
- [kenzok8/small](https://github.com/kenzok8/small)（附加插件集 / 代理插件仓库，`all-small` 档）
- [sbwml/packages_lang_golang](https://github.com/sbwml/packages_lang_golang)、[sbwml/packages_lang_rust](https://github.com/sbwml/packages_lang_rust)
- [HiGarfield/cachewrtbuild](https://github.com/HiGarfield/cachewrtbuild)、[ophub/delete-releases-workflows](https://github.com/ophub/delete-releases-workflows)
- [softprops/action-gh-release](https://github.com/softprops/action-gh-release)、[actions/upload-artifact](https://github.com/actions/upload-artifact)
- [OpenWrt](https://github.com/openwrt/openwrt)、[ImmortalWrt](https://github.com/immortalwrt/immortalwrt)
- 差分配置思路：[coolsnowwolf/lede#2288](https://github.com/coolsnowwolf/lede/issues/2288)
- 磁盘清理：[klttr/ActionsBuildOpenWRT](https://github.com/klttr/ActionsBuildOpenWRT)

## License

[MIT](LICENSE) © 2023 Ljzkirito；工作流骨架基于 [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)（MIT）。
