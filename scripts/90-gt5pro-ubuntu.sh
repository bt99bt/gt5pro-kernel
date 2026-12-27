#!/system/bin/sh
# KernelSU boot service (/data/adb/service.d/90-gt5pro-ubuntu.sh):
# Mounts Ubuntu chroot after Android finishes booting and invokes Ubuntu's /etc/rc.local.
# All Linux services (Docker, SSH, etc.) are managed inside Ubuntu via /etc/rc.local.
(
    export PATH=/system/bin:/system/xbin
    BB=/data/adb/ksu/bin/busybox
    ROOT=/data/adb/gt5pro-ubuntu/rootfs

    # Wait for Android boot completion
    i=0
    while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 60 ]; do
        sleep 2
        i=$((i + 1))
    done

    # Give Wi-Fi / mobile data a moment to obtain a default route
    i=0
    while [ "$i" -lt 15 ]; do
        if ip -4 route show table all 2>/dev/null | grep -q "^default "; then
            break
        fi
        sleep 2
        i=$((i + 1))
    done

    /system/bin/sh /data/adb/gt5pro-ubuntu/mount-ubuntu.sh
    if [ -x "$ROOT/etc/rc.local" ]; then
        "$BB" chroot "$ROOT" /usr/bin/env -i \
            HOME=/root USER=root LOGNAME=root SHELL=/bin/bash LANG=C.UTF-8 \
            PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
            /etc/rc.local >> "$ROOT/var/log/rc.local.log" 2>&1
    fi
) &
