#!/usr/bin/env bash
# Only emits experimental uncompressed Images. Never repacks or flashes boot.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
base=$(realpath "${1:?build directory}")
cfg=$(realpath "${2:?local stock config.gz}")
mode=${3:?control, core, core-device, isolation or docker}
case "$mode" in
    control) suffix=control ;;
    docker) suffix=lab ;;
    isolation) suffix=isolation ;;
    core) suffix=core ;;
    core-device) suffix=core-device ;;
    *) echo "Unknown build profile" >&2; exit 2 ;;
esac
src="$base/kernel_platform/common"
export PATH="$base/clang/bin:$PATH"
export KBUILD_BUILD_USER=local KBUILD_BUILD_HOST=rmx3888 LOCALVERSION=''
out="$base/build-$mode"
mkdir -p "$out"
cd "$base"
gzip -dc "$cfg" > "$out/original.config"
grep -q '6\.1\.141 Kernel Configuration' "$out/original.config" || { echo "Check input kernel version" >&2; exit 2; }
grep -qx 'CONFIG_HMBIRD_SCHED=y' "$out/original.config" || { echo "Unexpected scheduler" >&2; exit 2; }
cp "$out/original.config" "$out/.config"
"$src/scripts/config" --file "$out/.config" --disable KSU \
    --set-str UNUSED_KSYMS_WHITELIST "$base/abi.txt" \
    --set-str LOCALVERSION "-android14-11-gt5pro-$suffix" --disable LOCALVERSION_AUTO
# Upstream KernelSU archive has no Git history. v3.3.2 release versionCode is 32767.
kmake() {
    make -C "$src" O="$out" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
      CROSS_COMPILE=aarch64-linux-gnu- HOSTCC=clang HOSTCXX=clang++ HOSTLD=ld.lld \
      KSU_GIT_VERSION_VALID=1 KSU_GIT_VERSION=2767 "$@"
}
kmake olddefconfig
if [[ "$mode" != control ]]; then
    bash "$src/scripts/kconfig/merge_config.sh" -m -O "$out" "$out/.config" "$repo/configs/$mode.fragment"
    kmake olddefconfig
    python3 "$repo/scripts/configcheck.py" "$repo/configs/$mode.fragment" "$out/.config"
else
    grep -qx '# CONFIG_KSU is not set' "$out/.config"
fi
if ! grep -qx 'CONFIG_HMBIRD_SCHED=y' "$out/.config"; then
    echo "WARNING: Missing stock HMBIRD scheduler. Offline comparison only." >&2
fi
if [[ "${CONFIG_ONLY:-0}" == 1 ]]; then exit 0; fi
kmake -j"${JOBS:-8}" Image
sha256sum "$out/arch/arm64/boot/Image"
test -s "$out/vmlinux.symvers"
echo "Offline build only. Run both ABI checks. No installation package generated."
