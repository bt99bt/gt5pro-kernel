#!/usr/bin/env bash
# Isolate changes to selected exported-symbol CRCs without modifying any built image.
set -euo pipefail
base=$(realpath "${1:?Expected prepared Linux workspace with control and isolation configurations}")
src="$base/kernel_platform/common"
export PATH="$base/clang/bin:$PATH" LOCALVERSION=''
export KBUILD_BUILD_USER=local KBUILD_BUILD_HOST=rmx3888
work=$(mktemp -d "$base/probes-XXXXXXXX")
out="$work/objects"
mkdir "$out"
echo "Local probes: $work"
for variant in control isolation no_bridge no_user no_pid no_ipc no_bbr controllers bandwidth nftables ipvs ipvlan; do
    case "$variant" in
        control) cfg=control ;;
        *) cfg=isolation ;;
    esac
    cp "$base/build-$cfg/.config" "$out/.config"
    adjust() { "$src/scripts/config" --file "$out/.config" "$@"; }
    case "$variant" in
        no_bridge) adjust -d BRIDGE_NETFILTER ;;
        no_user) adjust -d USER_NS ;;
        no_pid) adjust -d PID_NS ;;
        no_ipc) adjust -d POSIX_MQUEUE -d IPC_NS ;;
        no_bbr) adjust -d TCP_CONG_ADVANCED ;;
        controllers) adjust -d BRIDGE_NETFILTER -e CGROUP_DEVICE -e CGROUP_PIDS ;;
        bandwidth) adjust -d BRIDGE_NETFILTER -e CFS_BANDWIDTH ;;
        nftables) adjust -d BRIDGE_NETFILTER -e NF_TABLES -e NF_TABLES_INET ;;
        ipvs) adjust -d BRIDGE_NETFILTER -e IP_VS ;;
        ipvlan) adjust -d BRIDGE_NETFILTER -e IPVLAN ;;
    esac
    build() {
        make -C "$src" O="$out" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
          CROSS_COMPILE=aarch64-linux-gnu- HOSTCC=clang HOSTCXX=clang++ HOSTLD=ld.lld \
          KSU_GIT_VERSION_VALID=1 KSU_GIT_VERSION=2767 "$@"
    }
    build olddefconfig >"$work/$variant.log" 2>&1
    build -j"${JOBS:-6}" KBUILD_SYMTYPES=1 net/core/skbuff.o kernel/sched/core.o \
      net/core/dev.o kernel/fork.o net/core/sock.o >>"$work/$variant.log" 2>&1
    cp "$out/.config" "$work/$variant.config"
    cp "$out/net/core/skbuff.symtypes" "$work/$variant.symtypes"
    grep -h '^#SYMVER ' "$out/net/core/.skbuff.o.cmd" "$out/net/core/.dev.o.cmd" \
      "$out/net/core/.sock.o.cmd" "$out/kernel/sched/.core.o.cmd" "$out/kernel/.fork.o.cmd" \
      | LC_ALL=C sort -u > "$work/$variant.crc"
    python3 - "$work" "$variant" <<'PY'
from pathlib import Path
import sys
folder = Path(sys.argv[1])
def symbols(k):
    pairs = [row.split()[1:] for row in (folder / (k + '.crc')).read_text().splitlines()]
    if not pairs or len(dict(pairs)) != len(pairs):
        raise ValueError("Bad symbol set")
    return dict(pairs)
a, b = symbols('control'), symbols(sys.argv[2])
print(sys.argv[2], len(a.keys() & b.keys()), 'shared,',
      sum(a[k] != b[k] for k in a.keys() & b.keys()), 'changed,',
      len(a.keys() ^ b.keys()), 'only on one side')
PY
done
