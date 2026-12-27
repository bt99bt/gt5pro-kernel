#!/usr/bin/env bash
# Verify the Ubuntu Base and Docker ARM64 package cache. Does not unpack or execute it.
set -euo pipefail
cd "${1:?Path to extracted userspace cache}"
export GNUPGHOME
GNUPGHOME=$(mktemp -d)
trap 'rm -f "$GNUPGHOME/release" "$GNUPGHOME/docker.gpg" "$GNUPGHOME/pubring.kbx" "$GNUPGHOME/trustdb.gpg"; rmdir "$GNUPGHOME" 2>/dev/null || true' EXIT
gpgv --keyring /usr/share/keyrings/ubuntu-archive-keyring.gpg SHA256SUMS.gpg SHA256SUMS
grep -E '^[0-9a-f]{64} [ *]ubuntu-base-24\.04\.5-base-arm64\.tar\.gz$' SHA256SUMS | sha256sum -c -
gpg --batch --dearmor -o "$GNUPGHOME/docker.gpg" docker.asc
keys=$(gpg --batch --show-keys --with-colons docker.asc | awk -F: '$1=="pub"{nextkey=1} $1=="fpr" && nextkey{print $10; nextkey=0}')
test "$keys" = '9DC858229FC7DD38854AE2D88D81803C0EBFCD88'
gpgv --keyring "$GNUPGHOME/docker.gpg" --output "$GNUPGHOME/release" InRelease
python3 - "$GNUPGHOME/release" <<'PY'
import gzip
import hashlib
import re
import sys
from pathlib import Path

def require(ok, message):
    if not ok:
        raise SystemExit(message)

signed = Path(sys.argv[1]).read_text()
require({'Suite: noble', 'Origin: Docker'}.issubset(signed.splitlines()), 'Ubuntu codename mismatch')
digest = re.findall(r'^ ([0-9a-f]{64}) +([0-9]+) stable/binary-arm64/Packages\.gz$', signed, re.M)
raw = Path('Packages.gz').read_bytes()
require(digest == [(hashlib.sha256(raw).hexdigest(), str(len(raw)))], 'Untrusted package list')
files = {}
for block in gzip.decompress(raw).decode().split('\n\n'):
    fields = dict(re.findall(r'^([A-Za-z0-9-]+): (.+)$', block, re.M))
    if fields.get('Architecture') == 'arm64' and fields.get('Filename', '').startswith('dists/noble/pool/stable/arm64/'):
        files[Path(fields['Filename']).name] = fields
need = {'docker-ce', 'docker-ce-cli', 'containerd.io', 'docker-buildx-plugin', 'docker-compose-plugin'}
for deb in sorted(Path('.').glob('*.deb')):
    item = files.get(deb.name, {})
    require(item.get('Package') in need, 'Unexpected package ' + deb.name)
    require(item['SHA256'] == hashlib.sha256(deb.read_bytes()).hexdigest(), 'Corrupt package ' + deb.name)
    need.remove(item['Package'])
    print(item['Package'], item['Version'], 'arm64 OK')
require(not need, 'Missing packages ' + str(sorted(need)))
PY
rm -f "$GNUPGHOME/release"
