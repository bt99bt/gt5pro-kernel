# 在 GT5 Pro (Android 16) 上运行 Ubuntu 24.04 + Docker Engine + SSH 实战指南

本指南基于本仓库实机验证通过的 `core-device` 内核（6.1.141 + HMBIRD + KernelSU 3.3.2），记录在真我 GT5 Pro 上部署 **Ubuntu 24.04 ARM64 chroot、开机自启、OpenSSH 无线登录与 Docker Engine 29.9.3（`fuse-overlayfs` + Bridge NAT）** 的完整方案。

---

## 一、职责分层设计（Android 与 Ubuntu 解耦）

由于 Android 的 PID 1 是 `/system/bin/init` 而非 Ubuntu 的 `systemd`，Ubuntu 里的 `systemctl enable` 不会随手机开机自动触发。本方案将两层职责彻底分开：

- **Android 侧（极薄一层，部署后基本无需改动）**：
  - `/data/adb/gt5pro-ubuntu/mount-ubuntu.sh`（源码：[scripts/mount-ubuntu.sh](../scripts/mount-ubuntu.sh)）：基于 `/proc/self/mountinfo` 做幂等挂载（含 `$ROOT` 私有根挂载、`/sys/fs/cgroup`、`/sys/fs/bpf`、`/run`），保证开机后台与所有终端共享同一个 `/run/docker.sock`。
  - `/data/adb/gt5pro-ubuntu/ubuntu.sh`（源码：[scripts/ubuntu.sh](../scripts/ubuntu.sh)）：调用 `mount-ubuntu.sh` 进入 Ubuntu 交互终端。
  - `/data/adb/service.d/90-gt5pro-ubuntu.sh`（源码：[scripts/90-gt5pro-ubuntu.sh](../scripts/90-gt5pro-ubuntu.sh)）：KernelSU 开机服务，等待系统开机和网络就绪后挂载 Ubuntu 并执行 Ubuntu 内的 `/etc/rc.local`。
- **Ubuntu 侧（全部服务均在 Ubuntu 内部管理）**：
  - `/etc/docker/daemon.json`（模板：[configs/docker-daemon.json](../configs/docker-daemon.json)）：配置 `fuse-overlayfs`、`iptables` NAT 与日志轮转。
  - `/usr/local/bin/docker-ctl`（源码：[scripts/ubuntu-docker-ctl.sh](../scripts/ubuntu-docker-ctl.sh)）：在 Ubuntu 内启停 Docker、设置 `DOCKER_RAMDISK=true`、切 `iptables-legacy` 与更新 Android 策略路由。
  - `/etc/rc.local`（模板：[scripts/ubuntu-rc.local](../scripts/ubuntu-rc.local)）：Ubuntu 开机自启总入口，默认拉起 `sshd` 和 `docker-ctl start`。

---

## 二、部署步骤

### 1. 准备 Ubuntu 24.04 ARM64 Rootfs 与基础软件
1. 从 [Ubuntu Base 24.04 Releases](https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/) 下载 `ubuntu-base-24.04.*-base-arm64.tar.gz`，解压到手机 `/data/adb/gt5pro-ubuntu/rootfs/`。
2. 推送 Android 侧脚本：
   ```bash
   adb push scripts/mount-ubuntu.sh scripts/ubuntu.sh scripts/90-gt5pro-ubuntu.sh /data/local/tmp/
   adb shell "su -c '
     mkdir -p /data/adb/gt5pro-ubuntu /data/adb/service.d
     install -m 700 /data/local/tmp/mount-ubuntu.sh /data/adb/gt5pro-ubuntu/mount-ubuntu.sh
     install -m 700 /data/local/tmp/ubuntu.sh /data/adb/gt5pro-ubuntu/ubuntu.sh
     install -m 755 /data/local/tmp/90-gt5pro-ubuntu.sh /data/adb/service.d/90-gt5pro-ubuntu.sh
     rm -f /data/local/tmp/mount-ubuntu.sh /data/local/tmp/ubuntu.sh /data/local/tmp/90-gt5pro-ubuntu.sh
   '"
   ```
3. 进入 Ubuntu，安装 Docker 官方 ARM64 包及推荐组件（`fuse-overlayfs`、`iproute2`、`iptables`、`openssh-server`）：
   ```bash
   apt update && apt install -y ca-certificates curl iptables iproute2 procps fuse-overlayfs openssh-server
   ```
   *(注：安装 `openssh-server` 会附带 `systemd-resolved` 将 `/etc/resolv.conf` 改为符号链接；重新运行 `mount-ubuntu.sh` 或重写 `/etc/resolv.conf` 即可恢复 DNS。)*
4. 推送 Ubuntu 侧配置文件：
   ```bash
   adb push configs/docker-daemon.json scripts/ubuntu-docker-ctl.sh scripts/ubuntu-rc.local /data/local/tmp/
   adb shell "su -c '
     ROOT=/data/adb/gt5pro-ubuntu/rootfs
     mkdir -p \$ROOT/etc/docker \$ROOT/usr/local/bin
     install -m 644 /data/local/tmp/docker-daemon.json \$ROOT/etc/docker/daemon.json
     install -m 755 /data/local/tmp/ubuntu-docker-ctl.sh \$ROOT/usr/local/bin/docker-ctl
     install -m 755 /data/local/tmp/ubuntu-rc.local \$ROOT/etc/rc.local
     rm -f /data/local/tmp/docker-daemon.json /data/local/tmp/ubuntu-docker-ctl.sh /data/local/tmp/ubuntu-rc.local
   '"
   ```

### 2. 配置 OpenSSH（默认开机自启，推荐公钥登录）
在 Ubuntu 内写入 `/etc/ssh/sshd_config.d/99-gt5pro.conf`（Android chroot 下无 `systemd`，建议设置 `UsePAM no`）：
```text
Port 22
PermitRootLogin prohibit-password
PubkeyAuthentication yes
PasswordAuthentication no
UsePAM no
PrintMotd no
```
将电脑的公钥（如 `~/.ssh/id_ed25519.pub`）写入 `/root/.ssh/authorized_keys`（权限 `600`），运行 `/etc/rc.local` 即可同时拉起 `sshd` 和 Docker，之后同局域网直接 `ssh root@<手机Wi-Fi-IP>` 登录。

---

## 三、Android 上跑通 Docker 的 4 个实机关键坑（均已在脚本中解决）

1. **挂载 `/sys/fs/bpf` + 切换 `iptables-legacy`**：原厂 `netd` 的 `filter` 表包含 `/sys/fs/bpf/prog_oplus-netd_*` 规则，chroot 内不挂载 `/sys/fs/bpf` 会导致 `iptables -N DOCKER` 报 `No chain/target/match by that name`。
2. **Android 策略路由（打通 Bridge NAT）**：Android 的默认路由在接口独立表（如 `wlan0` 对应数字表 ID）而非 `main`。`docker-ctl` 会自动从内核路由表读取活动网口表 ID，为 `172.17.0.0/16` 配置 `to ... lookup main` 与 `from ... lookup <table_id>`。Wi-Fi/蜂窝切换后执行 `docker-ctl fix-route` 即可刷新。
3. **存储驱动 `fuse-overlayfs`**：虽然本内核原生开启了 `CONFIG_OVERLAY_FS=y`，但 Android `/data` 为 `fscrypt`/`inlinecrypt` 加密 F2FS，Linux 内核 `overlayfs` 硬性禁止加密目录作为 `upperdir`。使用 `fuse-overlayfs` 可在 `/data` 上实现持久化按层写时复制（比 `vfs` 省空间且快得多）。
4. **chroot 下 `runc` 的 `pivot_root` 报错**：在 Android `/data`（共享传播）下的 chroot 内运行容器时，`runc` 默认 `pivot_root .` 会报 `EINVAL`。在 `docker-ctl` 启动 `dockerd` 时传入 `DOCKER_RAMDISK=true`（触发 `--no-pivot`）即可完美解决。

---

## 四、Ubuntu 内部日常管理命令

```bash
docker-ctl status      # 查看 Docker 状态与存储驱动
docker-ctl start       # 启动 containerd + dockerd + 路由
docker-ctl restart     # 重启 Docker
docker-ctl stop        # 停止 Docker 并清理策略路由
docker-ctl fix-route   # 切换 Wi-Fi / 5G 后刷新容器出网路由
```

## 五、已知边界（为保持原厂 KABI 零冲突）

`core-device` 保持关闭会破坏原厂模块 KABI 的选项：`BRIDGE_NETFILTER`、`CGROUP_PIDS`、`CGROUP_DEVICE`、`CFS_BANDWIDTH`、`NF_TABLES`、`IP_VS`、`IPVLAN`、`SYSVIPC`、`IP6_NF_NAT`。常规单机容器、镜像构建、Compose、端口映射、卷挂载、Bridge IPv4 NAT 与 Host 网络均实测可用；不支持 `--pids-limit`、`--cpus` 硬限额、IPVS Swarm、IPvlan 与传统 IPv6 NAT。
