"""Read embedded little-endian BTF from an uncompressed arm64 Image or boot v4.
Compare selected data layouts without opening a device or loading a module.
"""
import argparse
import json
import struct
from pathlib import Path

HEADER = b"\x9f\xeb\x01\x00\x18\x00\x00\x00"
DEFAULT = ("task_struct", "sched_entity", "cgroup", "css_set", "cgroup_subsys_state",
           "nsproxy", "cred", "net", "sk_buff", "skb_ext", "net_device", "file", "mm_struct",
           "pid_namespace", "signal_struct", "files_struct", "rq", "cfs_rq", "task_group")


def parse(data):
    if data.startswith(b"ANDROID!"):
        if struct.unpack_from("<I", data, 40)[0] != 4:
            raise ValueError("boot header v4 required")
        data = data[4096:4096 + struct.unpack_from("<I", data, 8)[0]]
    off = data.find(HEADER)
    if off < 0 or data.count(HEADER) != 1:
        raise ValueError("Expected one BTF block in the uncompressed image")
    to, tl, so, sl = struct.unpack_from("<4I", data, off + 8)
    p = off + 24 + to
    end = p + tl
    base = off + 24 + so
    if end > base or base + sl > len(data):
        raise ValueError("Truncated BTF")
    strings = data[base:base + sl]

    def name(n):
        return strings[n:strings.index(b"\0", n)].decode("utf8", "replace")

    items = [None]
    fixed = {0: 0, 1: 4, 2: 0, 3: 12, 7: 0, 8: 0, 9: 0, 10: 0, 11: 0,
             12: 0, 14: 4, 16: 0, 17: 4, 18: 0}
    variable = {4: 12, 5: 12, 6: 8, 13: 8, 15: 12, 19: 12}
    while p < end:
        key, info, size = struct.unpack_from("<III", data, p)
        kind, length = (info >> 24) & 31, info & 65535
        p += 12
        fields = []
        if kind in (4, 5):
            for delta in range(0, length * 12, 12):
                n, typ, bits = struct.unpack_from("<III", data, p + delta)
                width = 0
                if info >> 31:
                    bits, width = bits & 0xffffff, bits >> 24
                fields.append((name(n), typ, bits, width))
        items.append((name(key), kind, size, fields))
        p += length * variable[kind] if kind in variable else fixed[kind]
    if p != end:
        raise ValueError("Misaligned BTF type table")

    def expand(members, offset=0, depth=0):
        if depth > 16:
            raise ValueError("Invalid anonymous struct recursion")
        for field, typ, bits, width in members:
            if field:
                yield field, (offset + bits, width)
            elif typ and items[typ][1] in (4, 5):
                yield from expand(items[typ][3], offset + bits, depth + 1)

    return {key: {"size": size, "bits": dict(expand(members))}
            for key, kind, size, members in items[1:] if kind == 4 and key in DEFAULT}


def compare(stock, candidate):
    problems = {}
    for key in DEFAULT:
        if key not in stock or key not in candidate:
            problems[key] = "missing BTF type"
            continue
        a, b = stock[key], candidate[key]
        changed = {k: [a["bits"].get(k), b["bits"].get(k)]
                   for k in sorted(set(a["bits"]) | set(b["bits"]))
                   if a["bits"].get(k) != b["bits"].get(k)}
        if changed or a["size"] != b["size"]:
            problems[key] = {"size": [a["size"], b["size"]], "fields": changed}
    return problems


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("stock", type=Path)
    cli.add_argument("image", type=Path, nargs="?")
    args = cli.parse_args()
    original = parse(args.stock.read_bytes())
    if not original.get("task_struct"):
        raise SystemExit("No task_struct found")
    if not args.image:
        print(json.dumps(original, indent=2))
    else:
        delta = compare(original, parse(args.image.read_bytes()))
        print(json.dumps(delta, indent=2))
        raise SystemExit(1 if delta else 0)
