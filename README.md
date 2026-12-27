# Realme GT5 Pro (RMX3888) · 6.1.141 HMBIRD 内核移植、KernelSU 与 Docker 实战

[![License: GPL v2](https://img.shields.io/badge/License-GPL_v2-blue.svg)](https://www.gnu.org/licenses/old-licenses/gpl-2.0.en.html)

在 **真我 GT5 Pro（RMX3888，骁龙 8 Gen 3 / SM8650）原厂 Android 16（`RMX3888_16.0.10.500(CN01)` / F.35）** 上，完整复现可编译、可审计、已真机冷启动验证的 **`android14-6.1.141`** 自定义内核，并支持 **KernelSU 3.3.2、Ubuntu 24.04 ARM64 chroot 与 Docker Engine 29.9.3（含 Bridge NAT 容器网络）**。

---

## 项目背景：为什么要做这个仓库？

1. **原厂内核限制**：GT5 Pro F.35 原厂运行 `6.1.141-android14-11-o-g6ed3e67335d5`，未开启 Docker / Linux 容器所需的多项命名空间（`PID_NS`、`USER_NS`、`IPC_NS`）、`OVERLAY_FS` 等关键特性，无法直接运行标准 Docker 容器。
2. **开源源码滞后**：真我官方公开的 GT5 Pro Android 16 源码仓库（`realme_GT5pro-AndroidB-kernel-source`）停留在 `6.1.118`，与 F.35 实机 `6.1.141` 的原厂模块存在 KMI/ABI 鸿沟。
3. **同平台 6.1.141 源码缺 HMBIRD 调度接口**：采用同平台 SM8650 的 `OnePlusOSS/android_kernel_common_oneplus_sm8650`（`6.1.141`）作为上游基线时，虽能匹配绝大多数原厂模块，但缺失真我闭源调度驱动 `oplus_bsp_sched_ext.ko` 与 `oplus_bsp_game_opt.ko` 导入的 **16 个 HMBIRD 调度器符号**，且 `task_struct`、`rq`、`task_group` 结构体缺少 `scx` 相关字段。
4. **原厂模块兼容性与 KABI 边界**：
   - 全量开启传统桌面 Docker 的 94 项内核选项（如 `BRIDGE_NETFILTER`、`CGROUP_DEVICE`/`PIDS`、`CFS_BANDWIDTH`、`IP_VS`、`NF_TABLES`、`IPVLAN`）会破坏 8 个核心内核结构体布局，导致 **1,229 个符号 CRC 失配**，无法兼容原厂闭源 `.ko`。
   - 经逐项拆解与实机测试，**保留 KABI 零冲突的 `core-device` 配置已覆盖 56/91 项 Docker 核心依赖**（全部命名空间、`OVERLAY_FS`、`VETH`、`BRIDGE`、`iptables NAT/MASQUERADE`、`SECCOMP`、`CGROUP_BPF/MEMCG/BLK_CGROUP`、`BBR`、`WireGuard`、`KVM` 等），配合用户态适配即可真机跑通 Docker 29.9.3。
   - 实机首测还定位并解决了两个关键真机问题：
     1. 关闭 `CONFIG_MODULE_SIG_PROTECT`（保留 `MODVERSIONS` 与 `SELinux Enforcing`），使原厂 `/system_dlkm` 签名模块（`rfkill.ko`、`bluetooth.ko`、`nfc.ko` 等）无需重刷 `/system_dlkm` 即可全部加载，恢复 Wi-Fi 与蓝牙。
     2. 清理 HMBIRD 内置代码中与 `oplus_bsp_sched_ext.ko` 重复注册的 5 个 `/proc/hmbird_sched/*` 节点。

---

## 真机实测验证状态

**目标机型与系统**：Realme GT5 Pro (`RMX3888`) · `RMX3888_16.0.10.500(CN01)` (`RMX3888_11.F.35_2350_202608121732`) · Android 16 · 安全补丁 2026-08-01

| 验证项 | 结果 |
| --- | --- |
| 离线静态审计（1,037 个原厂 `.ko` / 5,621 个独立导入） | **0 缺失 / 0 CRC 不匹配 / 0 BTF 结构体差异** |
| `fastboot boot` 临时引导 & `fastboot flash boot_b` 冷启动 | **通过**（~20–24 秒完整开机，`sys.boot_completed=1`） |
| 实机驱动模块加载 | **627 / 627 全加载，0 报错**（Wi-Fi `qca_cld3_kiwi_v2`、蓝牙、NFC、`rfkill`、相机、显示、HMBIRD 调度器全部正常） |
| 安全状态 | SELinux `Enforcing`，原厂 `vbmeta` / `system_dlkm` / `vendor_dlkm` 均未改动 |
| KernelSU 3.3.2 | **正常**（`CONFIG_KSU=y` 内核内置 GKI 模式；若偏好 LKM 模式，可关闭 `CONFIG_KSU` 并仅修补 `init_boot`） |
| Ubuntu 24.04 ARM64 + Docker 29.9.3 + SSH | **通过**（KernelSU 开机自启 + OpenSSH 无线登录 + `fuse-overlayfs` + Bridge NAT/Host 容器均已实测通过） |

详细对比数据见 [RESULTS.md](RESULTS.md)、HMBIRD 移植细节见 [docs/HMBIRD.md](docs/HMBIRD.md)、Docker 运行指南见 [docs/DOCKER.md](docs/DOCKER.md)。

---

## 仓库目录结构

```text
.
├── README.md                         # 项目背景、快速上手与完整构建指南
├── RESULTS.md                        # 移植前后多配置离线审计与真机测试结果
├── docs/
│   ├── HMBIRD.md                     # GT5 Pro F.35 HMBIRD 调度器 6.1.141 移植技术记录
│   └── DOCKER.md                     # GT5 Pro 运行 Ubuntu 24.04 + Docker 29.9.3 实战指南
├── configs/
│   ├── core-device.fragment          # ✅ 实机可用配置（HMBIRD + KSU + 容器核心 + 兼容原厂 system_dlkm）
│   ├── core.fragment                 # 离线对照基线（保留 MODULE_SIG_PROTECT=y）
│   ├── isolation.fragment            # 单变量对照（仅多开 BRIDGE_NETFILTER=y，用于定位 ABI 破坏）
│   ├── docker.fragment               # 完整桌面 Docker 目标配置（含 8 项 KABI 破坏项，仅离线对比用）
│   └── docker-daemon.json            # Ubuntu 侧 /etc/docker/daemon.json 模板（fuse-overlayfs + NAT）
├── patches/
│   └── gt5pro-hmbird-6.1.141.patch   # ✅ HMBIRD 6.1.141 移植补丁（含 16 项 KMI 保留清单与 proc 去重）
├── scripts/
│   ├── sources.sh                    # 拉取并校验固定版本上游内核、KernelSU 3.3.2 与 Clang r487747c
│   ├── apply-hmbird.sh               # 拉取固定版本 SCX 源码并应用 HMBIRD 补丁
│   ├── build.sh                      # 统一编译脚本（生成未压缩 ARM64 Image）
│   ├── audit.sh                      # 离线兼容性审计（1,037 模块导出/CRC + 19 个 BTF 结构体布局）
│   ├── repack-boot.py                # 基于原厂 v4 boot.img 头重新打包实验/实机 boot.img
│   ├── configcheck.py                # 核对 olddefconfig 后每个显式内核配置项
│   ├── modules.py                    # 解析 .ko 版本表与强引用并比对 vmlinux.symvers
│   ├── layout.py                     # 基于 BTF 对比 19 个关键结构体的大小、位偏移与位域宽度
│   ├── probe.sh                      # 12 组单变量内核对象对照实验脚本
│   ├── verify-userspace.sh           # 校验 Ubuntu Base 24.04.5 与 Docker ARM64 官方包签名/哈希
│   ├── mount-ubuntu.sh               # Android 侧幂等挂载脚本（私有根挂载 + /sys/fs/bpf + 共享 /run）
│   ├── ubuntu.sh                     # 进入 Ubuntu 24.04 chroot 入口（与开机后台共享 Docker socket）
│   ├── 90-gt5pro-ubuntu.sh           # KernelSU /data/adb/service.d/ 开机自启脚本（调起 Ubuntu /etc/rc.local）
│   ├── ubuntu-docker-ctl.sh          # Ubuntu 内部 Docker 管理命令（docker-ctl，含自动策略路由与 DOCKER_RAMDISK）
│   ├── ubuntu-rc.local               # Ubuntu 内部 /etc/rc.local 开机服务模板（自启 sshd + docker-ctl）
│   ├── docker-ubuntu.sh              # 单脚本版启停入口（可选）
│   └── Start-Ubuntu.cmd              # Windows 端一键通过 ADB 进入手机 Ubuntu 的快捷脚本
└── tests/
    ├── test_checks.py                # modules.py / configcheck.py / layout.py 单元测试
    └── test_profiles.py              # 各配置 fragment 差异不变量测试
```

---

## 方式一：直接使用预编译镜像（仅限 RMX3888 F.35）

> **⚠️ 安全前提**：
> 1. 仅适用于 **真我 GT5 Pro (`RMX3888`) · `RMX3888_16.0.10.500(CN01)` (F.35)**，且已解锁 Bootloader。不同固件版本请勿直接混刷，请使用方式二自行适配编译。
> 2. 操作前务必保留与你当前系统同版本的**原厂 `boot.img`**（可从同版本全量 OTA 提取）。
> 3. **强烈建议先执行 `fastboot boot` 临时引导测试**（只载入内存、不改动分区，重启即回原厂），确认 Wi-Fi、蓝牙、相机、通话均正常后再决定是否刷写。

1. 从本仓库 **Releases** 下载 `boot-core-hmbird-ksu-F35.img` 并核对 `SHA256SUMS.txt`。
2. 手机进入 Bootloader，先临时测试：
   ```bash
   adb reboot bootloader
   fastboot boot boot-core-hmbird-ksu-F35.img
   ```
3. 开机后验证内核版本与模块正常，再确认当前活跃槽位后刷入（假设当前为 `b` 槽）：
   ```bash
   adb reboot bootloader
   fastboot getvar current-slot
   # 按实际槽位选择 boot_a 或 boot_b
   fastboot flash boot_b boot-core-hmbird-ksu-F35.img
   fastboot reboot
   ```
4. **随时还原原厂内核**：
   ```bash
   adb reboot bootloader
   fastboot flash boot_b stock_boot.img
   fastboot reboot
   ```

*(说明：预编译镜像内置了 KernelSU 3.3.2，管理器首页会显示「GKI 工作模式」及官方 v3.0+ 针对内置模式的固定提示横幅，属正常现象。如偏好 LKM 模式，可按方式二构建并在配置中关闭 `CONFIG_KSU`，单独用 KernelSU 管理器修补 `init_boot.img`。)*

---

## 方式二：在 Linux / WSL 2 从零复现编译、审计与打包

### 1. 环境要求
使用 Linux 原生文件系统（无空格路径），推荐 Ubuntu 24.04（或 WSL 2 Ubuntu 24.04）：
```bash
sudo apt update && sudo apt install -y \
  build-essential bc bison flex m4 libssl-dev libelf-dev zlib1g-dev \
  dwarves cpio xz-utils perl curl tar git python3
```

准备本地原厂参考输入目录 `$INPUTS`（来自你本机或同版本全量 OTA，切勿上传到公开仓库）：
- `$INPUTS/config.gz`（手机 `/proc/config.gz`）
- `$INPUTS/boot.img`（原厂未修改的 v4 `boot.img`）
- `$INPUTS/vendor_boot/`、`$INPUTS/vendor_dlkm/`、`$INPUTS/system_dlkm/`（三个分区解出的未压缩 ARM64 `.ko` 文件目录）

### 2. 拉取源码、打 HMBIRD 补丁并编译
```bash
export LAB=/var/tmp/gt5pro-lab
export INPUTS=/path/to/local-stock-inputs

# 1) 拉取并 SHA-256 校验固定版本 SM8650 内核、厂商依赖、KernelSU 3.3.2 和 Clang r487747c
bash scripts/sources.sh "$LAB"

# 2) 拉取固定版本 SCX 源码并应用 HMBIRD 6.1.141 补丁（自动合并 16 项 KMI 保留清单）
bash scripts/apply-hmbird.sh "$LAB"

# 3) 运行脚本单元测试
python3 -B -m unittest discover -s tests

# 4) 编译实机版内核（core-device）
JOBS=$(nproc) bash scripts/build.sh "$LAB" "$INPUTS/config.gz" core-device

# 5) 对照 1,037 个原厂模块做离线 ABI/CRC 与 19 个 BTF 结构体布局审计
bash scripts/audit.sh "$LAB/build-core-device" "$INPUTS/boot.img" \
  "$INPUTS/vendor_boot" "$INPUTS/vendor_dlkm" "$INPUTS/system_dlkm"

# 6) 打包为 Android Boot v4 镜像
python3 scripts/repack-boot.py "$INPUTS/boot.img" \
  "$LAB/build-core-device/arch/arm64/boot/Image" \
  "$LAB/boot-core-hmbird-ksu-F35.img"
```

---

## 在手机上启动 Ubuntu 24.04 与 Docker Engine

完成上述内核部署后，可按 [docs/DOCKER.md](docs/DOCKER.md) 准备 Ubuntu 24.04 ARM64 rootfs 并使用 [scripts/docker-ubuntu.sh](scripts/docker-ubuntu.sh)：

```bash
# 将脚本推送到手机 /data/adb/gt5pro-ubuntu/
adb push scripts/docker-ubuntu.sh /data/local/tmp/
adb shell "su -c 'install -m 700 /data/local/tmp/docker-ubuntu.sh /data/adb/gt5pro-ubuntu/docker-ubuntu.sh'"

# 启动 containerd + dockerd（自动挂载 /sys/fs/bpf、切换 iptables-legacy、配置 Android 策略路由）
adb shell "su -c 'sh /data/adb/gt5pro-ubuntu/docker-ubuntu.sh start'"
adb shell "su -c 'sh /data/adb/gt5pro-ubuntu/docker-ubuntu.sh status'"

# 进入 Ubuntu 交互终端使用 docker / docker compose
adb shell -t "su -c 'sh /data/adb/gt5pro-ubuntu/docker-ubuntu.sh shell'"
```

---

## 上游致谢与开源许可

- 本仓库内核补丁与构建脚本采用 **GPL-2.0-only** 许可；不包含任何 OEM 私有固件、原厂镜像、签名私钥或设备序列号。
- 上游源码与工具参考（均在脚本中固定提交哈希与 SHA-256）：
  - [OnePlusOSS/android_kernel_common_oneplus_sm8650](https://github.com/OnePlusOSS/android_kernel_common_oneplus_sm8650) (`ebdd1643cfdbf719fb59c6573ce0abe6e794a5cc`)
  - [OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8650](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8650) (`c951f93ec63fbee49d468ee2f9d93ac0e807da67`)
  - [ferstar/realme_GT5pro-AndroidV-common-source (`scx` 分支)](https://github.com/ferstar/realme_GT5pro-AndroidV-common-source) (`392b985b77b1ce7f9082520be71073d5f09243db`)
  - [tiann/KernelSU v3.3.2](https://github.com/tiann/KernelSU/releases/tag/v3.3.2)
  - AOSP Clang `r487747c`
