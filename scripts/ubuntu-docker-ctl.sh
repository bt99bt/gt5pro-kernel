#!/bin/bash
# Manage Docker Engine inside Ubuntu on Android (GT5 Pro).
# Install to /usr/local/bin/docker-ctl inside Ubuntu rootfs.
# Usage: docker-ctl {start|stop|restart|status|fix-route}
set -euo pipefail

DOCKER_SUBNET="${DOCKER_SUBNET:-172.17.0.0/16}"
RULE_PREF_TO=10499
RULE_PREF_FROM=10500

detect_uplink_table() {
    # Prefer wlan0, then rmnet_data*, reading numeric table ID from kernel routing table
    local tbl=""
    tbl=$(ip -4 route show table all 2>/dev/null | awk '/^default / && /dev wlan0/ {for(i=1;i<=NF;i++) if($i=="table") {print $(i+1); exit}}')
    if [[ -z "$tbl" ]]; then
        tbl=$(ip -4 route show table all 2>/dev/null | awk '/^default / && /dev rmnet_data/ {for(i=1;i<=NF;i++) if($i=="table") {print $(i+1); exit}}')
    fi
    echo "${tbl:-main}"
}

fix_route() {
    local tbl
    tbl=$(detect_uplink_table)
    ip rule del to "$DOCKER_SUBNET" pref "$RULE_PREF_TO" 2>/dev/null || true
    ip rule del from "$DOCKER_SUBNET" pref "$RULE_PREF_FROM" 2>/dev/null || true
    ip rule add to "$DOCKER_SUBNET" lookup main pref "$RULE_PREF_TO"
    ip rule add from "$DOCKER_SUBNET" lookup "$tbl" pref "$RULE_PREF_FROM"
    echo 1 > /proc/sys/net/ipv4/ip_forward
    echo "Android policy route updated: $DOCKER_SUBNET -> table $tbl"
}

clear_route() {
    ip rule del to "$DOCKER_SUBNET" pref "$RULE_PREF_TO" 2>/dev/null || true
    ip rule del from "$DOCKER_SUBNET" pref "$RULE_PREF_FROM" 2>/dev/null || true
}

start_docker() {
    if command -v iptables-legacy >/dev/null 2>&1; then
        update-alternatives --set iptables /usr/sbin/iptables-legacy >/dev/null 2>&1 || true
        update-alternatives --set ip6tables /usr/sbin/ip6tables-legacy >/dev/null 2>&1 || true
    fi
    fix_route

    if ! pgrep -x containerd >/dev/null 2>&1; then
        nohup containerd >/var/log/containerd.log 2>&1 </dev/null &
        sleep 2
    fi
    if ! pgrep -x dockerd >/dev/null 2>&1; then
        # DOCKER_RAMDISK=true makes runc use --no-pivot inside Android chroot
        nohup env DOCKER_RAMDISK=true dockerd >/var/log/dockerd.log 2>&1 </dev/null &
    fi

    for _ in $(seq 1 20); do
        if docker info >/dev/null 2>&1; then
            docker info --format 'Docker {{.ServerVersion}} ready (driver={{.Driver}}, cgroup=v{{.CgroupVersion}})'
            return 0
        fi
        sleep 1
    done
    echo "dockerd failed to start; tail /var/log/dockerd.log:" >&2
    tail -n 30 /var/log/dockerd.log >&2 || true
    return 1
}

stop_docker() {
    pkill -TERM dockerd 2>/dev/null || true
    pkill -TERM containerd 2>/dev/null || true
    sleep 2
    pkill -KILL dockerd containerd 2>/dev/null || true
    clear_route
    echo "Docker stopped."
}

case "${1:-}" in
    start)     start_docker ;;
    stop)      stop_docker ;;
    restart)   stop_docker; start_docker ;;
    fix-route) fix_route ;;
    status)
        if pgrep -x dockerd >/dev/null 2>&1; then
            docker info --format 'Docker {{.ServerVersion}} | Driver={{.Driver}} | Cgroup=v{{.CgroupVersion}} | Containers={{.ContainersRunning}}/{{.Containers}}'
        else
            echo "dockerd is not running."
            exit 1
        fi
        ;;
    *)
        echo "Usage: docker-ctl {start|stop|restart|status|fix-route}" >&2
        exit 2
        ;;
esac
