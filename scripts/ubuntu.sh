#!/system/bin/sh
# Enter Ubuntu 24.04 chroot (shares mounts & Docker socket with KernelSU autostart).
set -eu
export PATH=/system/bin:/system/xbin
BB=/data/adb/ksu/bin/busybox
ROOT=/data/adb/gt5pro-ubuntu/rootfs

/system/bin/sh /data/adb/gt5pro-ubuntu/mount-ubuntu.sh
[ "$#" -gt 0 ] || set -- /bin/bash -l
exec "$BB" chroot "$ROOT" /usr/bin/env -i \
    HOME=/root USER=root LOGNAME=root SHELL=/bin/bash \
    TERM="${TERM:-xterm-256color}" LANG=C.UTF-8 \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    /usr/bin/env -C /root "$@"
