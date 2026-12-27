# 离线兼容性审计与真机测试结果

本页完整记录 **HMBIRD 移植前**、**HMBIRD 移植后** 以及 **真机实测** 三个阶段的量化结果。所有离线数据均基于 RMX3888 F.35 原厂三组模块目录合计 **1,037 个 `.ko` 文件**（含跨目录重复模块；共 5,621 个独立导入名，其中 2,040 个由模块间提供，3,581 个按内核导出核对 CRC）和 **19 个核心 BTF 结构体**。

---

## 一、HMBIRD 移植前 vs 移植后离线审计对比

### 1. HMBIRD 移植前（纯 OnePlus SM8650 6.1.141 基线）

| 配置 | 缺少的内核导出 | CRC 不同的符号 | 19 个 BTF 结构中有差异数 | 审计结论 |
| --- | ---: | ---: | ---: | --- |
| `control` | 16 | 0 | 3 (`task_struct`, `rq`, `task_group`) | BLOCKED |
| `core` | 16 | 0 | 3 (`task_struct`, `rq`, `task_group`) | BLOCKED |
| `isolation` | 16 | 535 | 4 (+ `skb_ext`) | BLOCKED |
| `docker` | 16 | 1,228 | 9 (+ `cfs_rq`, `cgroup`, `css_set`, `net`, `net_device`) | BLOCKED |

### 2. HMBIRD 移植后（应用 `patches/gt5pro-hmbird-6.1.141.patch`）

| 配置 | 缺少的内核导出 | CRC 不同的符号 | 19 个 BTF 结构中有差异数 | 审计结论 |
| --- | ---: | ---: | ---: | --- |
| `core` | **0** | **0** | **0** | **PASS（离线 0 差异）** |
| `core-device`（关 `MODULE_SIG_PROTECT`） | **0** | **0** | **0** | **PASS（已真机刷入验证）** |
| `docker`（94 项全开） | **0** | 1,229 | 8 (`cfs_rq`, `cgroup`, `css_set`, `net`, `net_device`, `rq`, `skb_ext`, `task_group`) | BLOCKED |

**关键结论**：
- 应用 HMBIRD 补丁并将 16 个导出加入 KMI 保留清单后，`core` 和 `core-device` 的缺失符号、CRC 失配与 BTF 结构体差异**全部归零**。
- 在 `docker` 配置中，HMBIRD 16 项已全部导出（15 项 CRC 一致，仅 `task_is_scx` 因参数链依赖的 `cgroup`/`css_set` 布局改变由 `0xb3071c68` 变为 `0x1ae0912a`），`task_struct` 差异消失；但剩余 8 个结构体布局改变和 1,229 项 CRC 失配是由 `docker.fragment` 的破坏性 Kconfig 选项直接引起的，**不能**用于加载原厂闭源模块。

---

## 二、为什么 `docker.fragment` 会破坏 KABI？（单变量定位实验）

在 `net/core/skbuff.o`、`net/core/dev.o`、`net/core/sock.o`、`kernel/fork.o` 和 `kernel/sched/core.o` 中核对 529 个共同导出的 CRC（相对 `control` 基线，计数可重叠）：

| 试验配置 | CRC 变化数 | 受影响的核心结构体 |
| --- | ---: | --- |
| `control` 或 `core`（关闭 `BRIDGE_NETFILTER`） | **0** | 无 |
| `isolation`（仅多开 `BRIDGE_NETFILTER`） | 408（整核 535） | `skb_ext`（`chunks` 偏移 5B→6B） |
| `core` + `CGROUP_DEVICE` + `CGROUP_PIDS` | 415 | `cgroup`、`css_set` |
| `core` + `CFS_BANDWIDTH` | 55 | `cfs_rq`、`rq`、`task_group` |
| `core` + `NF_TABLES` / `IP_VS` / `IPVLAN`（单项） | 各 407 | `net`、`net_device` |

同时对照 `configs/docker.fragment`（91 个启用项）与 `core-device` 实际 `.config` 发现：**`core-device` 已经原生具备 56 / 91 项 Docker 核心选项（且 0 KABI 冲突）**，包括：
- 全部命名空间：`PID_NS`、`USER_NS`、`UTS_NS`、`NET_NS`、`IPC_NS`、`POSIX_MQUEUE`
- 存储与安全：`OVERLAY_FS`、`BLK_DEV_LOOP`、`EXT4_FS` (+ xattr/acl/security)、`SECCOMP` / `SECCOMP_FILTER`、`KEYS`
- Cgroup v2 与控制器：`CGROUPS`、`CGROUP_BPF`（cgroup v2 设备控制走 eBPF，不强制依赖旧 `CGROUP_DEVICE`）、`MEMCG`、`BLK_CGROUP`、`BLK_DEV_THROTTLING`、`CPUACCT`、`CPUSETS`、`FREEZER`、`CGROUP_SCHED`
- 容器网络：`VETH`、`DUMMY`、`BRIDGE`、`NF_CONNTRACK`、`NF_NAT`、`IP_NF_IPTABLES`（`FILTER`/`RAW`/`MANGLE`/`NAT`/`MASQUERADE`）、`IP6_NF_IPTABLES`、`XT_MATCH_ADDRTYPE`/`CONNTRACK`/`MARK`、`BBR`、`WIREGUARD`、`TUN`

---

## 三、真机实测结果（RMX3888 F.35）

### 阶段 1：初版 `build-core` 首次 `fastboot boot`（定位出 2 个真机问题）
- 12 秒出 ADB，成功进入完整 Android（`sys.boot_completed=1`，SELinux `Enforcing`）。
- 抓到两个实机问题：
  1. 开启 `CONFIG_MODULE_SIG_PROTECT=y` 时，本机自签密钥与原厂 `/system_dlkm` 模块签名密钥不一致，导致 `rfkill.ko`、`bluetooth.ko`、`nfc.ko` 等 56 个 GKI 模块报 `Permission denied`（`-EACCES`），连带 `cfg80211` 缺 `rfkill_*` 符号使 Wi-Fi 和蓝牙不可用（仅加载 572 个模块）。
  2. `hmbird_sched_proc_main.c` 与原厂 `oplus_bsp_sched_ext.ko` 重复创建了 5 个 `/proc/hmbird_sched/*` 节点，产生 `already registered` 警告。

### 阶段 2：修复版 `core-device` 再次 `fastboot boot` 与正式刷入 `boot_b` 冷启动
- 关闭 `CONFIG_MODULE_SIG_PROTECT`（保留 `CONFIG_MODVERSIONS=y`、`CONFIG_MODULE_SIG=y`、`CONFIG_SECURITY_SELINUX=y`），并移除 5 项重复 `/proc` 注册后重新构建，离线审计依然 **0 / 0 / 0**。
- `fastboot flash boot_b` 后正常冷启动（24 秒进入系统）：
  - 加载模块数：**627 个**（与原厂 628 仅差已内置的 `kernelsu.ko`），**`modprobe` 失败数：0**。
  - HMBIRD 重复 `/proc` 警告：**0**。
  - Wi-Fi（`qca_cld3_kiwi_v2` / `wlan0` 正常连接获取 IPv4+IPv6）、蓝牙、NFC、`rfkill`、相机（`camera`）、显示（`msm_drm`）、`oplus_bsp_sched_ext`、`oplus_bsp_game_opt`、KernelSU 3.3.2、SELinux `Enforcing` **全部正常**。

### 阶段 3：真机 Ubuntu 24.04.5 + Docker Engine 29.9.3 实测
- `containerd v2.4.3` + `dockerd 29.9.3` 启动成功（`Cgroup Version: 2`、`--iptables=true --ip-masq=true`）。
- 通过绑定挂载 `/sys/fs/bpf` + 切换 `iptables-legacy` 解决了 Oplus `netd` BPF 规则导致的 `iptables` 链创建报错。
- 通过为 `172.17.0.0/16` 添加 Android 策略路由规则（回包 `lookup main`、出网 `lookup wlan0`）打通容器 NAT：
  - Host 网络容器：`ping 223.5.5.5` 成功（36.2 ms，0% 丢包）。
  - Bridge NAT 容器：自动分配 `172.17.0.2/16`，`ping 223.5.5.5` 成功（26.5 ms）。
- 确认 Android `/data` 的 `inlinecrypt` F2FS 拒绝原生 `overlay2` upperdir，实测 `--storage-driver=vfs` 直接可用，且 `/dev/fuse` 可用（可安装 `fuse-overlayfs` 提升性能）。
