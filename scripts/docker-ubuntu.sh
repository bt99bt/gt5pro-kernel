#!/system/bin/sh
# On-device Ubuntu 24.04 chroot + Docker Engine launcher for Realme GT5 Pro.
# Run as root (KernelSU). Designed for Android 16 + build-core-device kernel.
#
# Key Android adaptations handled automatically:
#   1. Private mount namespace (unshare -m) with /sys/fs/cgroup and /sys/fs/bpf
#      bind-mounted so Ubuntu's iptables-legacy works alongside Oplus netd BPF rules.
#   2. Android policy routing rules for docker0 (172.17.0.0/16) pointing return
#      traffic to `main` and outbound traffic to the active default interface
#      table (e.g. wlan0 or rmnet_data0).
#   3. Storage driver auto-selection: uses fuse-overlayfs if installed in Ubuntu,
#      otherwise falls back to vfs (Android /data f2fs inlinecrypt rejects native
#      overlay2 upperdir).
#
# Usage:
#   sh docker-ubuntu.sh start    # Start containerd + dockerd in background
#   sh docker-ubuntu.sh stop     # Stop dockerd + containerd and remove ip rules
#   sh docker-ubuntu.sh status   # Check daemon status and docker info
#   sh docker-ubuntu.sh shell    # Enter Ubuntu shell (with Docker CLI ready)
set -eu

export PATH=/system/bin:/system/xbin
BB=/data/adb/ksu/bin/busybox
ROOT=/data/adb/gt5pro-ubuntu/rootfs
STATE=/data/adb/gt5pro-ubuntu/docker-state
DOCKER_SUBNET=172.17.0.0/16
RULE_PREF_TO=10499
RULE_PREF_FROM=10500

[ "$(id -u)" = 0 ] || { echo "Root is required" >&2; exit 1; }
[ -x "$BB" ] && [ -x "$ROOT/bin/bash" ] || { echo "Missing BusyBox ($BB) or Ubuntu rootfs ($ROOT)" >&2; exit 1; }

detect_uplink_table() {
    # Prefer active wlan0 if it has a default route in its table, else first active rmnet_data*
    for iface in wlan0 rmnet_data0 rmnet_data1 rmnet_data2; do
        if ip route show table "$iface" 2>/dev/null | grep -q "^default "; then
            echo "$iface"
            return 0
        fi
    done
    echo "main"
}

setup_routes() {
    uplink=$(detect_uplink_table)
    ip rule del to "$DOCKER_SUBNET" pref "$RULE_PREF_TO" 2>/dev/null || true
    ip rule del from "$DOCKER_SUBNET" pref "$RULE_PREF_FROM" 2>/dev/null || true
    ip rule add to "$DOCKER_SUBNET" lookup main pref "$RULE_PREF_TO"
    ip rule add from "$DOCKER_SUBNET" lookup "$uplink" pref "$RULE_PREF_FROM"
    echo 1 > /proc/sys/net/ipv4/ip_forward
    mkdir -p "$STATE"
    echo "$uplink" > "$STATE/uplink"
    echo "Routing configured: $DOCKER_SUBNET -> table $uplink"
}

clear_routes() {
    ip rule del to "$DOCKER_SUBNET" pref "$RULE_PREF_TO" 2>/dev/null || true
    ip rule del from "$DOCKER_SUBNET" pref "$RULE_PREF_FROM" 2>/dev/null || true
}

prepare_mounts() {
    mkdir -p "$ROOT/run" "$ROOT/tmp" "$ROOT/var/lib/docker" "$ROOT/var/lib/containerd"
    mountpoint -q "$ROOT/dev" || "$BB" mount --bind /dev "$ROOT/dev"
    mountpoint -q "$ROOT/dev/pts" || "$BB" mount --bind /dev/pts "$ROOT/dev/pts"
    mountpoint -q "$ROOT/proc" || "$BB" mount -t proc proc "$ROOT/proc"
    mountpoint -q "$ROOT/sys" || "$BB" mount -t sysfs sysfs "$ROOT/sys"
    mountpoint -q "$ROOT/sys/fs/cgroup" || "$BB" mount --bind /sys/fs/cgroup "$ROOT/sys/fs/cgroup"
    mountpoint -q "$ROOT/sys/fs/bpf" || "$BB" mount --bind /sys/fs/bpf "$ROOT/sys/fs/bpf"
    mountpoint -q "$ROOT/run" || "$BB" mount -t tmpfs -o mode=0755,size=64m tmpfs "$ROOT/run"
    mountpoint -q "$ROOT/tmp" || "$BB" mount -t tmpfs -o mode=1777,size=256m tmpfs "$ROOT/tmp"
    mkdir -p "$ROOT/run/lock"
    if [ ! -s "$ROOT/etc/resolv.conf" ] || [ -L "$ROOT/etc/resolv.conf" ]; then
        rm -f "$ROOT/etc/resolv.conf"
        printf "nameserver 223.5.5.5\nnameserver 8.8.8.8\n" > "$ROOT/etc/resolv.conf"
    fi
}

run_in_ubuntu() {
    "$BB" chroot "$ROOT" /usr/bin/env -i \
        HOME=/root USER=root LOGNAME=root SHELL=/bin/bash \
        TERM="${TERM:-xterm-256color}" LANG=C.UTF-8 \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
        /bin/bash "$@"
}

cmd_start() {
    prepare_mounts
    setup_routes

    run_in_ubuntu -c '
        set -eu
        if command -v iptables-legacy >/dev/null 2>&1; then
            update-alternatives --set iptables /usr/sbin/iptables-legacy >/dev/null 2>&1 || true
            update-alternatives --set ip6tables /usr/sbin/ip6tables-legacy >/dev/null 2>&1 || true
        fi
        driver=vfs
        if command -v fuse-overlayfs >/dev/null 2>&1 && [ -c /dev/fuse ]; then
            driver=fuse-overlayfs
        fi
        if ! pgrep -x containerd >/dev/null 2>&1; then
            nohup containerd >/var/log/containerd.log 2>&1 </dev/null &
            sleep 2
        fi
        if ! pgrep -x dockerd >/dev/null 2>&1; then
            nohup dockerd --iptables=true --ip-masq=true --ip6tables=false \
                --storage-driver="$driver" >/var/log/dockerd.log 2>&1 </dev/null &
        fi
        for i in $(seq 1 20); do
            if docker info >/dev/null 2>&1; then
                echo "Docker Engine ready (storage-driver=$driver)"
                exit 0
            fi
            sleep 1
        done
        echo "dockerd failed to start; tail /var/log/dockerd.log:" >&2
        tail -n 30 /var/log/dockerd.log >&2 || true
        exit 1
    '
}

cmd_stop() {
    pkill -TERM dockerd 2>/dev/null || true
    pkill -TERM containerd 2>/dev/null || true
    sleep 2
    pkill -KILL dockerd containerd 2>/dev/null || true
    clear_routes
    echo "Docker stopped and policy routes removed."
}

cmd_status() {
    if pgrep -x dockerd >/dev/null 2>&1; then
        run_in_ubuntu -c 'docker info --format "Docker {{.ServerVersion}} | Driver={{.Driver}} | Cgroup=v{{.CgroupVersion}} | Containers={{.ContainersRunning}}/{{.Containers}}"'
    else
        echo "dockerd is not running."
        exit 1
    fi
}

cmd_shell() {
    prepare_mounts
    shift || true
    if [ "$#" -gt 0 ]; then
        exec "$BB" chroot "$ROOT" /usr/bin/env -i \
            HOME=/root USER=root LOGNAME=root SHELL=/bin/bash \
            TERM="${TERM:-xterm-256color}" LANG=C.UTF-8 \
            PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
            /usr/bin/env -C /root "$@"
    else
        exec "$BB" chroot "$ROOT" /usr/bin/env -i \
            HOME=/root USER=root LOGNAME=root SHELL=/bin/bash \
            TERM="${TERM:-xterm-256color}" LANG=C.UTF-8 \
            PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
            /usr/bin/env -C /root /bin/bash -l
    fi
}

case "${1:-}" in
    start)  cmd_start ;;
    stop)   cmd_stop ;;
    status) cmd_status ;;
    shell)  cmd_shell "$@" ;;
    *)
        echo "Usage: $0 {start|stop|status|shell [cmd...]}" >&2
        exit 2
        ;;
esac
