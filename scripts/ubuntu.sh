#!/system/bin/sh
# Run as root via KernelSU. For trusted programs only. chroot shares Android's
# kernel, process tree and network. Never change the parent mount namespace.
set -eu
export PATH=/system/bin:/system/xbin
bb=/data/adb/ksu/bin/busybox
root=/data/adb/gt5pro-ubuntu/rootfs
[ "$(id -u)" = 0 ] || { echo 'Root is required' >&2; exit 1; }
[ -x "$bb" ] && [ -x "$root/bin/bash" ] || { echo 'Missing BusyBox or Ubuntu' >&2; exit 1; }
export bb root
parent=$(readlink /proc/self/ns/mnt)
export parent
exec /system/bin/unshare -m /system/bin/sh -eu -c '
[ -n "$parent" ] && [ "$(readlink /proc/self/ns/mnt)" != "$parent" ] || exit 2
cd /
"$bb" mount --make-rprivate /
if grep -qE " (shared|master):[0-9]+" /proc/self/mountinfo; then
  echo "Unexpected shared mount" >&2
  exit 3
fi
# Give chroot its own root mount so tools can set mount propagation on "/".
"$bb" mount --bind "$root" "$root"
for sub in dev proc sys run; do
  [ -d "$root/$sub" ] && [ ! -L "$root/$sub" ] || exit 4
done
"$bb" mount -t tmpfs -o nosuid,noexec,mode=0755,size=4m tmpfs "$root/dev"
for name in null zero full tty random urandom; do
  touch "$root/dev/$name"
  "$bb" mount --bind "/dev/$name" "$root/dev/$name"
done
mkdir -p "$root/dev/pts" "$root/dev/shm"
"$bb" mount -t devpts -o newinstance,nosuid,noexec,gid=5,mode=620,ptmxmode=0666 devpts "$root/dev/pts"
"$bb" mount -t tmpfs -o nosuid,nodev,noexec,mode=1777,size=128m tmpfs "$root/dev/shm"
ln -s pts/ptmx "$root/dev/ptmx"
ln -s /proc/self/fd "$root/dev/fd"
ln -s /proc/self/fd/0 "$root/dev/stdin"
ln -s /proc/self/fd/1 "$root/dev/stdout"
ln -s /proc/self/fd/2 "$root/dev/stderr"
"$bb" mount -t proc -o ro,nosuid,nodev,noexec proc "$root/proc"
"$bb" mount --bind /sys "$root/sys"
"$bb" mount -o remount,bind,ro,nosuid,nodev,noexec /sys "$root/sys"
"$bb" mount -t tmpfs -o nosuid,nodev,noexec,mode=0755,size=32m tmpfs "$root/run"
mkdir -p "$root/run/lock"
# Prefer explicit Ubuntu DNS settings. With an empty resolv.conf, use IPv4
# resolvers of the current default network only for the life of this session.
if [ -f "$root/etc/resolv.conf" ] && [ ! -s "$root/etc/resolv.conf" ] && [ ! -L "$root/etc/resolv.conf" ]; then
  state=$(dumpsys connectivity 2>/dev/null | grep -E "^Active default network:|network\{[0-9]+\}.*DnsAddresses:" || :)
  active=$(echo "$state" | sed -n "s/^Active default network: \([0-9]*\)$/\1/p" | head -1)
  if [ -n "$active" ]; then
    net=$(echo "$state" | grep -F "network{$active}" | head -1)
    if ! echo "$net" | grep -qiE "PrivateDnsActive|PrivateDnsServerName|TRANSPORT_VPN|Transports: VPN"; then
      echo "$net" | sed -n "s/.*DnsAddresses: \[\([^]]*\)\].*/\1/p" | tr "," "\n" | tr -d " /" | grep -E "^[0-9]{1,3}(\.[0-9]{1,3}){3}$" | head -3 | sed "s/^/nameserver /" > "$root/run/resolv.conf"
      if [ -s "$root/run/resolv.conf" ]; then
        "$bb" mount --bind "$root/run/resolv.conf" "$root/etc/resolv.conf"
      fi
    fi
  fi
fi
[ "$#" -gt 0 ] || set -- /bin/bash -l
exec "$bb" chroot "$root" /usr/bin/env -i HOME=/root USER=root LOGNAME=root SHELL=/bin/bash TERM=xterm-256color LANG=C.UTF-8 PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /usr/bin/env -C /root "$@"
' gt5pro-ubuntu "$@"
