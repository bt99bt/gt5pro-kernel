# 在 GT5 Pro (Android 16) 上运行 Ubuntu 24.04 + Docker Engine 指南

本指南基于本仓库实机验证通过的 `core-device` 内核（6.1.141 + HMBIRD + KernelSU 3.3.2），记录在真我 GT5 Pro 上部署 Ubuntu 24.04 ARM64 chroot 与 Docker Engine 29.9.3 的完整方案和实机踩坑总结。

---

## 一、准备 Ubuntu 24.04 ARM64 Rootfs 与 Docker

1. 从 [Ubuntu Base 24.04 Releases](https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/) 下载 `ubuntu-base-24.04.*-base-arm64.tar.gz`，解压到手机 `/data/adb/gt5pro-ubuntu/rootfs/`。
2. 推送本仓库的启动脚本：
   - 轻量 chroot 入口：[scripts/ubuntu.sh](../scripts/ubuntu.sh)
   - Docker 一键启停入口：[scripts/docker-ubuntu.sh](../scripts/docker-ubuntu.sh)
3. 进入 Ubuntu 后，按 Docker 官方 Ubuntu ARM64 仓库安装 `containerd.io`、`docker-ce`、`docker-ce-cli`、`docker-buildx-plugin`、`docker-compose-plugin`（以及强烈建议安装的 `iptables` 与 `fuse-overlayfs`）：
   ```bash
   apt update && apt install -y ca-certificates curl iptables iproute2 fuse-overlayfs
   ```
   可使用 [scripts/verify-userspace.sh](../scripts/verify-userspace.sh) 在部署前校验离线安装包签名与 SHA-256。

---

## 二、Android 上跑通 Docker 的 3 个关键适配（已内置于 `docker-ubuntu.sh`）

### 1. 挂载 `/sys/fs/bpf` + 切换 `iptables-legacy`
- **现象**：不挂 `/sys/fs/bpf` 时，Ubuntu 内的 `iptables -t filter -N DOCKER` 会报 `iptables: No chain/target/match by that name.`。
- **原因**：原厂 `netd` 在 `filter` 表里插入了引用 `/sys/fs/bpf/prog_oplus-netd_*` 的 BPF 匹配规则。`iptables-legacy` 提交新链时会重校验整张表，chroot 里看不到 `/sys/fs/bpf` 就会返回 `ENOENT`。
- **解决**：启动前执行 `mount --bind /sys/fs/bpf "$ROOT/sys/fs/bpf"`，并将 Ubuntu 的 `iptables` 切为 `iptables-legacy`（因为 `core-device` 为保 KABI 未启用 `CONFIG_NF_TABLES`）。

### 2. Android 策略路由（打通 Bridge NAT 出网）
- **现象**：`--network host` 容器能通外网，但默认 `bridge` 容器（`172.17.0.x`）发包无回包。
- **原因**：Android 的默认网关（`default via ... dev wlan0`）不在 `main` 路由表，而在独立接口表（`table wlan0` / `table rmnet_data0`）；同时 `main` 表里才有 `172.17.0.0/16 dev docker0`。
- **解决**：开启 `net.ipv4.ip_forward=1`，并添加两条策略路由（[scripts/docker-ubuntu.sh](../scripts/docker-ubuntu.sh) 会自动识别当前默认网口并添加/清理）：
  ```bash
  ip rule add to 172.17.0.0/16 lookup main pref 10499
  ip rule add from 172.17.0.0/16 lookup wlan0 pref 10500
  ```
  *(若从 Wi-Fi 切换到蜂窝数据，重新执行 `docker-ubuntu.sh start` 即可刷新路由表指向。)*

### 3. 存储驱动：`vfs` 或 `fuse-overlayfs`
- **现象**：直接在 `/data` 上使用 `--storage-driver=overlay2` 会报 `failed to mount overlay: invalid argument`。
- **原因**：Android `/data` 分区使用带硬件文件加密（`inlinecrypt` / `fscrypt`）的 F2FS，Linux 内核 `overlayfs` 拒绝将 `fscrypt` 目录作为 `upperdir`/`workdir`。
- **解决**：
  - 安装 `fuse-overlayfs` 后，`docker-ubuntu.sh` 会自动选用 `--storage-driver=fuse-overlayfs`（利用内核 `/dev/fuse`，支持持久化和写时复制，空间开销小）；
  - 未安装 `fuse-overlayfs` 时自动回退到 `--storage-driver=vfs`（开箱即用，实测稳定，但镜像层占用空间较大）。

---

## 三、常用命令

```bash
# 启动 Docker Engine
adb shell "su -c 'sh /data/adb/gt5pro-ubuntu/docker-ubuntu.sh start'"

# 查看运行状态
adb shell "su -c 'sh /data/adb/gt5pro-ubuntu/docker-ubuntu.sh status'"

# 进入 Ubuntu 终端
adb shell -t "su -c 'sh /data/adb/gt5pro-ubuntu/docker-ubuntu.sh shell'"

# 停止 Docker 并清理策略路由
adb shell "su -c 'sh /data/adb/gt5pro-ubuntu/docker-ubuntu.sh stop'"
```

## 四、已知边界（为保持原厂 KABI 零冲突）

因避免破坏原厂模块 ABI，`core-device` 保持关闭以下选项：
- `CONFIG_BRIDGE_NETFILTER`、`CONFIG_CGROUP_PIDS`、`CONFIG_CGROUP_DEVICE`、`CONFIG_CFS_BANDWIDTH`、`CONFIG_NF_TABLES`、`CONFIG_IP_VS`、`CONFIG_IPVLAN`、`CONFIG_SYSVIPC`、`CONFIG_IP6_NF_NAT`。
- 实际影响：常规单机 Docker 容器、镜像构建、Compose、端口映射、卷挂载、Bridge IPv4 NAT 与 Host 网络均可用；但不支持 `--pids-limit`、`--cpus`（CFS 配额硬限制）、IPVS Swarm 路由、IPvlan 网络驱动与传统 IPv6 NAT。
