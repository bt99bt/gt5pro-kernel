#!/usr/bin/env bash
# This is an offline rejection test. A zero exit code does not certify bootability.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
if [[ $# != 5 ]]; then
    echo "Usage: bash scripts/audit.sh BUILD_DIR STOCK_BOOT VENDOR_BOOT_KO_DIR VENDOR_DLKM_KO_DIR SYSTEM_DLKM_KO_DIR" >&2
    exit 2
fi
out=$(realpath "$1")
image="$out/arch/arm64/boot/Image"
test -s "$image" && test -s "$out/vmlinux.symvers" && test -s "$out/.config" || exit 2
temp=$(mktemp -d "$out/audit-XXXXXXXX")
echo "Writing local reports in $temp"
status=0
python3 "$repo/scripts/modules.py" --symvers "$out/vmlinux.symvers" "$3" "$4" "$5" > "$temp/modules.json" || status=1
python3 "$repo/scripts/layout.py" "$2" "$image" > "$temp/layout.json" || status=1
if ! grep -qx 'CONFIG_HMBIRD_SCHED=y' "$out/.config"; then
    echo "BLOCKED: stock HMBIRD scheduler is absent" >&2
    status=1
fi
python3 - "$temp" <<'PY'
from pathlib import Path
import json
import sys
base = Path(sys.argv[1])
m = json.loads((base / 'modules.json').read_text())
d = json.loads((base / 'layout.json').read_text())
print("Module files", m['files'], "distinct imports", m['distinct_imports'])
for k in ('missing', 'mismatch', 'overlap', 'unversioned_kernel_imports'):
    print(k, len(m[k]))
print("Different or absent BTF structures", len(d), sorted(d))
if m['unversioned_kernel_imports']:
    raise SystemExit("Incomplete symbol version information")
PY
if (( status )); then
    echo "BLOCKED: offline compatibility check failed. Do not boot this image." >&2
    exit 1
fi
echo "No differences detected in this subset. Device compatibility is still unproven."
