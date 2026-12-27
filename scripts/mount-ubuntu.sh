#!/system/bin/sh
# Idempotent mount helper for GT5 Pro Ubuntu chroot (shared with autostart & shells).
set -eu
export PATH=/system/bin:/system/xbin
BB=/data/adb/ksu/bin/busybox
ROOT=/data/adb/gt5pro-ubuntu/rootfs

[ "$(id -u)" = 0 ] || { echo "Root is required" >&2; exit 1; }
[ -x "$BB" ] && [ -x "$ROOT/bin/bash" ] || { echo "Missing BusyBox or Ubuntu rootfs" >&2; exit 1; }

is_mounted() {
    awk -v target="$1" '$5 == target {found=1; exit} END {exit !found}' /proc/self/mountinfo
}

# Give chroot its own private root mountpoint (required by runc/containerd)
# Remount with suid,dev so setuid binaries like sudo work for non-root users inside Ubuntu
if ! is_mounted "$ROOT"; then
    "$BB" mount --bind "$ROOT" "$ROOT"
    "$BB" mount --make-private "$ROOT"
    "$BB" mount -o remount,bind,suid,dev "$ROOT"
fi

mkdir -p "$ROOT/dev/pts" "$ROOT/proc" "$ROOT/sys" "$ROOT/run" "$ROOT/tmp" \
         "$ROOT/var/lib/docker" "$ROOT/var/lib/containerd" "$ROOT/var/log"

is_mounted "$ROOT/dev"           || "$BB" mount --bind /dev "$ROOT/dev"
is_mounted "$ROOT/dev/pts"       || "$BB" mount --bind /dev/pts "$ROOT/dev/pts"
is_mounted "$ROOT/proc"          || "$BB" mount -t proc proc "$ROOT/proc"
is_mounted "$ROOT/sys"           || "$BB" mount -t sysfs sysfs "$ROOT/sys"
is_mounted "$ROOT/sys/fs/cgroup" || "$BB" mount --bind /sys/fs/cgroup "$ROOT/sys/fs/cgroup"
is_mounted "$ROOT/sys/fs/bpf"    || "$BB" mount --bind /sys/fs/bpf "$ROOT/sys/fs/bpf"
is_mounted "$ROOT/run"           || "$BB" mount -t tmpfs -o mode=0755,size=64m tmpfs "$ROOT/run"
is_mounted "$ROOT/tmp"           || "$BB" mount -t tmpfs -o mode=1777,size=256m tmpfs "$ROOT/tmp"
mkdir -p "$ROOT/run/lock" "$ROOT/run/sshd"
chmod 0755 "$ROOT/run/sshd"

if [ ! -s "$ROOT/etc/resolv.conf" ] || [ -L "$ROOT/etc/resolv.conf" ]; then
    rm -f "$ROOT/etc/resolv.conf"
    printf "nameserver 223.5.5.5\nnameserver 8.8.8.8\n" > "$ROOT/etc/resolv.conf"
fi
