# GT5 Pro 内核实验

目标是在真我 GT5 Pro 原厂 Android 16 上运行 KernelSU、Ubuntu 24.04 ARM64 chroot 和 Docker Engine。内核系列为 `android14-6.1`，目标版本为 `6.1.141`。

**当前禁止试启动。** 此仓库只生成离线分析用的 ARM64 Image。缺失原厂调度接口，尚未通过驱动兼容性检查。没有安装包、刷写脚本或设备自动操作。

[四版编译结果与兼容性分析](RESULTS.md) · [基础配置](configs/core.fragment) · [Docker 目标配置](configs/docker.fragment)

## 实验设计

| 配置 | 用途 |
| --- | --- |
| `control` | 基于本地原厂配置解析候选源码，关闭 KernelSU，定位源码本身的差异 |
| `core` | KernelSU、PID / IPC / 用户隔离、BBR，保持原厂桥接过滤设置 |
| `isolation` | 原版 KernelSU、命名空间、桥接过滤、BBR，保留原厂资源控制器配置 |
| `docker` | 增加 PID 和设备控制器、CPU 配额、IPVS、nftables、IPvlan、Macvlan、VXLAN 等 |

四个配置使用同一份 SM8650 候选源码。基础内核来自 OnePlus 12 同平台分支，不能视为真我原厂源代码。真我公开的 Android 16 [Makefile](https://github.com/realme-kernel-opensource/realme_GT5pro-AndroidB-kernel-source/blob/3b11afaa1d9dad9344377c844bd9681681eb6108/Makefile) 对应 6.1.118。

## 在 Linux 或 WSL 2 构建

使用 Linux 原生文件系统和无空格的工作路径。构建目录为空且位于仓库外。需要 Python 3.10+、GNU make、系统 C 开发头文件和链接库、binutils、bison、flex、m4、bc、OpenSSL 与 ELF 开发包、zlib、pahole、cpio、xz、Perl、curl 和 tar。Ubuntu 24.04 可安装 build-essential、libssl-dev、libelf-dev、zlib1g-dev、dwarves 等对应软件包。

脚本固定 [SM8650 内核](https://github.com/OnePlusOSS/android_kernel_common_oneplus_sm8650/tree/ebdd1643cfdbf719fb59c6573ce0abe6e794a5cc)、[厂商依赖](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8650/tree/c951f93ec63fbee49d468ee2f9d93ac0e807da67)、[KernelSU v3.3.2](https://github.com/tiann/KernelSU/releases/tag/v3.3.2) 和 Android Clang r487747c 的压缩包 SHA-256。校验不符时先核查上游归档。原厂 config.gz、启动镜像、三个分区解出的模块和构建结果均留在本机。

```bash
# 在本仓库根目录执行，按实际路径设置变量
export LAB=/path/to/empty-linux-workspace
export INPUTS=/path/to/local-stock-inputs
bash scripts/sources.sh "$LAB"
python3 -B -m unittest discover -s tests
CONFIG_ONLY=1 bash scripts/build.sh "$LAB" "$INPUTS/config.gz" docker
JOBS=8 bash scripts/build.sh "$LAB" "$INPUTS/config.gz" control
JOBS=8 bash scripts/build.sh "$LAB" "$INPUTS/config.gz" core
JOBS=8 bash scripts/build.sh "$LAB" "$INPUTS/config.gz" isolation
JOBS=8 bash scripts/build.sh "$LAB" "$INPUTS/config.gz" docker
```

已有本地校验过的四个原始压缩包时，可在 sources.sh 前设置 LOCAL_ARCHIVES 指向它们的绝对目录。上游归档与外部组件的版权、许可及再分发要求由各自项目规定，脚本不会向 GitHub 上传这些文件。

## 检查每个构建

```bash
bash scripts/audit.sh "$LAB/build-docker" "$INPUTS/boot.img" \
  "$INPUTS/vendor_boot" "$INPUTS/vendor_dlkm" "$INPUTS/system_dlkm"
```

将 build-docker 换成 build-control、build-core 或 build-isolation 即可检查另外三版。输入要求是含未压缩 Image 和 BTF 的 v4 启动镜像、三个分别含未压缩 ARM64 .ko 的目录。结果放在各自构建目录下的 audit-* 子目录。有差异时命令按设计返回非零。

- `configcheck.py` 在 olddefconfig 后核对每个显式设置，包括禁用项。
- `modules.py` 读取模块版本表和强引用，核对内核导出与 CRC，单独标出由其他模块提供的符号。它不验证模块加载顺序、签名和模块间 CRC。
- `layout.py` 从 BTF 对照 19 个结构的大小、字段位偏移和位域宽度。它不验证所有类型语义和运行行为。

通过静态检查也不能保证能开机。后续需要核对原厂调度器、存储、网络、温控与 SELinux，再单独确认临时引导测试。Docker 验收包括容器执行、镜像构建、Compose、DNS、端口、IPv4 和 IPv6、持久卷、资源限制及重启恢复。为保持系统兼容性，当前配置仍禁用 SysV IPC 和传统 ip6tables NAT，不承诺所有工作负载可用。

## 定位冲突和校验安装包

生成 control 和 isolation 配置后，运行 `bash scripts/probe.sh "$LAB"` 可在独立目录对比 12 组配置的 5 个内核对象。输出的符号版本只用于缩小排查范围。完整检查仍使用 audit.sh 和原厂模块文件。

在 Ubuntu 上运行 `bash scripts/verify-userspace.sh /path/to/cache` 可验证本地 Ubuntu Base 24.04.5 和 Docker ARM64 软件包缓存。输入为 [Ubuntu Base 镜像与签名](https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/)、[Docker 官方 Ubuntu 软件源](https://download.docker.com/linux/ubuntu/dists/noble/) 的 InRelease、stable/binary-arm64/Packages.gz、Docker 公钥 docker.asc 与五个 deb 包。目录不含全部 Ubuntu 依赖。脚本仅验证来源、架构和完整性，不安装软件。
