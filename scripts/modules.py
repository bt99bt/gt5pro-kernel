"""Offline arm64 MODVERSIONS checks. No installation or device access."""
from pathlib import Path
import argparse
import json
import struct
from collections import defaultdict


def sections(data):
    if data[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<H", data, 18)[0] != 183:
        raise ValueError("Expected an uncompressed little-endian ARM64 ELF")
    off = struct.unpack_from("<Q", data, 40)[0]
    stride, count, index = struct.unpack_from("<HHH", data, 58)
    if stride < 64 or not 0 < index < count or off + stride * count > len(data):
        raise ValueError("Bad section table")

    def entry(i):
        name, kind, start, size = struct.unpack_from("<II16xQQ", data, off + i * stride)
        if kind != 8 and start + size > len(data):
            raise ValueError("Bad section bounds")
        return name, data[start:start+size] if kind != 8 else b""

    names = entry(index)[1]
    for i in range(count):
        pos, body = entry(i)
        yield names[pos:names.index(b"\0", pos)].decode(), body


def read_module(path):
    table = dict(sections(path.read_bytes()))
    versions = table.get("__versions", b"")
    if not versions or len(versions) % 64:
        raise ValueError(f"No valid __versions records in {path.name}")
    imports = {raw.split(b"\0", 1)[0].decode(): crc
               for crc, raw in struct.iter_unpack("<Q56s", versions)}
    exports, strong = set(), set()
    strings = table[".strtab"]
    for pos, info, _, shndx, _, _ in struct.iter_unpack("<IBBHQQ", table[".symtab"]):
        label = strings[pos:strings.index(b"\0", pos)].decode()
        if label.startswith("__ksymtab_") and shndx:
            exports.add(label[len("__ksymtab_"):])
        if not shndx and info >> 4 == 1 and label:
            strong.add(label)
    if "__ksymtab_strings" in table and not exports:
        raise ValueError(f"Missing export symbol table for {path.name}")
    for name in strong - imports.keys():
        imports[name] = None
    return imports, exports


def collect(roots):
    providers, requirements = defaultdict(set), defaultdict(lambda: defaultdict(set))
    seen = set()
    for i, root in enumerate(roots):
        files = sorted(root.rglob("*.ko"))
        if not files:
            raise ValueError(f"No uncompressed modules in input {i+1}")
        for file in files:
            identity = f"{i+1}/{file.relative_to(root).as_posix()}"
            imports, exports = read_module(file)
            seen.add(identity)
            for k in exports:
                providers[k].add(identity)
            for name, crc in imports.items():
                requirements[name][crc].add(identity)
    return len(seen), providers, requirements


def check(exports, providers, requirements):
    missing, mismatch = {}, {}
    dependencies = set()
    for name, versions in requirements.items():
        if name in providers:
            dependencies.add(name)
            continue
        for crc, users in versions.items():
            if name not in exports:
                missing.setdefault(name, []).extend(sorted(users))
            elif crc is not None and exports[name] != crc:
                mismatch.setdefault(name, []).append({
                    "expected": hex(crc), "found": hex(exports[name]), "users": sorted(users)})
    collisions = {key: sorted(providers[key]) for key in providers.keys() & exports.keys()}
    unversioned = sorted(k for k, versions in requirements.items()
                         if None in versions and k not in providers)
    return {"unversioned_kernel_imports": unversioned, "missing": missing, "mismatch": mismatch, "overlap": collisions,
            "module_supplied_symbols_not_checked": len(dependencies)}


def read_symvers(path):
    result = {}
    for line in path.read_text().splitlines():
        crc, name, obj, *_ = line.split()
        if obj == "vmlinux":
            result[name] = int(crc, 16)
    if not result:
        raise ValueError("No vmlinux exports in supplied symvers")
    return result


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("roots", nargs="+", type=Path)
    cli.add_argument("--symvers", type=Path)
    args = cli.parse_args()
    count, providers, needs = collect(args.roots)
    report = {"files": count, "distinct_imports": len(needs)}
    if args.symvers:
        report.update(check(read_symvers(args.symvers), providers, needs))
    else:
        report["unresolved_by_modules"] = sorted(needs.keys() - providers.keys())
    print(json.dumps(report, sort_keys=True, indent=2))
    if args.symvers and any(report[key] for key in ("missing", "mismatch", "overlap")):
        raise SystemExit(1)
