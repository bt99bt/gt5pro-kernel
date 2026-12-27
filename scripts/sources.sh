#!/usr/bin/env bash
# Usage: bash scripts/sources.sh /absolute/path/to/empty-linux-workspace
# No sudo, device access, post-install scripts or CI secrets.
set -euo pipefail
dest=$(realpath -m "${1:?Expected an empty directory on a Linux filesystem}")
mkdir -p "$dest"
cd "$dest"
test -z "$(ls -A)" || { echo "Use an empty directory" >&2; exit 2; }
fetch() {
    local name=$1 sum=$2 from=$3
    if [[ -n "${LOCAL_ARCHIVES:-}" ]]; then
        cp -- "$LOCAL_ARCHIVES/$name" "$name"
    else
        curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 "$from" -o "$name"
    fi
    printf '%s  %s\n' "$sum" "$name" | sha256sum -c -
}
fetch oki.tar.gz 4853544fa92c515b2f949c36ae47ae4f1c7eb0becfab24cd8d7d394a5937bfbd \
  https://codeload.github.com/OnePlusOSS/android_kernel_common_oneplus_sm8650/tar.gz/ebdd1643cfdbf719fb59c6573ce0abe6e794a5cc
fetch mods.tar.gz e0bcc1823238a9f465253aaeaae2749480bb8c78d5f06c034db1a2201a9cde74 \
  https://codeload.github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8650/tar.gz/c951f93ec63fbee49d468ee2f9d93ac0e807da67
# v3.3.2, fdd2012b811825045f757d6dc502707558f140f7
fetch ksu.tar.gz a4e14f76f04569cc18cb32b8b6b75c3c4613d2964b75ddf19eafa4edeb47e4b3 \
  https://codeload.github.com/tiann/KernelSU/tar.gz/refs/tags/v3.3.2
fetch clang.tar.gz 624efb0c97531d80dfbc264554357af2c6e903b6ec252ea461781da114479c93 \
  https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android14-release/clang-r487747c.tar.gz

mkdir -p kernel_platform/common kernel_platform/KernelSU clang
tar -xzf oki.tar.gz --strip-components=1 -C kernel_platform/common
tar -xzf mods.tar.gz --strip-components=1 --wildcards '*/vendor/oplus/kernel/*'
tar -xzf ksu.tar.gz --strip-components=1 -C kernel_platform/KernelSU
tar -xzf clang.tar.gz -C clang
cd kernel_platform/common
test -s kernel/oplus_cpu/sched/Kconfig
ln -s ../../KernelSU/kernel drivers/kernelsu
printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> drivers/Makefile
test "$(grep -c '^endmenu' drivers/Kconfig)" = 1
sed -i '/^endmenu/i source "drivers/kernelsu/Kconfig"' drivers/Kconfig
sed -nE 's/^[[:space:]]*([0-9a-zA-Z_]+)[[:space:]]*$/\1/p' \
  android/abi_gki_aarch64 android/abi_gki_aarch64_* | LC_ALL=C sort -u > "$dest/abi.txt"
grep -qx __tracepoint_android_vh_page_should_be_protected "$dest/abi.txt"
"$dest/clang/bin/clang" --version
