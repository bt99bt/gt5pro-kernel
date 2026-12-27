#!/usr/bin/env bash
# Fetch pinned SCX donor files and apply patches/gt5pro-hmbird-6.1.141.patch
# onto a fresh workspace prepared by scripts/sources.sh.
#
# Usage: bash scripts/apply-hmbird.sh /path/to/workspace [LOCAL_DONOR_GIT_DIR]
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
lab=$(realpath "${1:?workspace directory prepared by scripts/sources.sh}")
donor_dir=${2:-"$lab/donor"}
donor_rev="392b985b77b1ce7f9082520be71073d5f09243db"
patch="$repo/patches/gt5pro-hmbird-6.1.141.patch"
src="$lab/kernel_platform/common"

test -d "$src" || { echo "Missing $src — run scripts/sources.sh first" >&2; exit 2; }
test -f "$patch" || { echo "Missing patch: $patch" >&2; exit 2; }

if [[ ! -d "$donor_dir/.git" ]]; then
    git clone --no-checkout --filter=blob:none --single-branch --branch scx \
        https://github.com/ferstar/realme_GT5pro-AndroidV-common-source.git "$donor_dir"
fi
git -C "$donor_dir" cat-file -e "${donor_rev}^{commit}"

cd "$src"
git -C "$donor_dir" show "$donor_rev:kernel/sched/ext.c" > kernel/sched/hmbird.c
git -C "$donor_dir" show "$donor_rev:kernel/sched/ext.h" > kernel/sched/hmbird.h
git -C "$donor_dir" show "$donor_rev:include/linux/sched/ext.h" > include/linux/sched/hmbird.h
git -C "$donor_dir" show "$donor_rev:kernel/sched/hmbird_export.c" > kernel/sched/hmbird_export.c
git -C "$donor_dir" show "$donor_rev:kernel/sched/hmbird_sched_proc_main.c" > kernel/sched/hmbird_sched_proc_main.c
git -C "$donor_dir" show "$donor_rev:kernel/sched/slim.h" > kernel/sched/slim.h

git apply --check "$patch"
git apply "$patch"

awk 'NF == 1 { print $1 }' android/abi_gki_aarch64_gt5pro >> "$lab/abi.txt"
LC_ALL=C sort -u -o "$lab/abi.txt" "$lab/abi.txt"

echo "Applied HMBIRD 6.1.141 patch and merged 16 KMI keep-list symbols into $lab/abi.txt."
