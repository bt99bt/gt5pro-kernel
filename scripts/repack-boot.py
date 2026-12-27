#!/usr/bin/env python3
"""Repack a compiled ARM64 kernel Image into an Android Boot Image v4.

Copies the v4 header from a stock boot.img (preserving os_version and flags),
replaces the uncompressed ARM64 Image, and pads to a 4096-byte page boundary.
No AVB footer is appended; intended for unlocked bootloaders (`fastboot boot`
for non-destructive testing first, before considering `fastboot flash`).

Usage:
    python3 scripts/repack-boot.py STOCK_BOOT_IMG COMPILED_IMAGE OUTPUT_BOOT_IMG
"""
import hashlib
import struct
import sys
from pathlib import Path


def repack(stock_path: Path, image_path: Path, out_path: Path) -> None:
    stock = stock_path.read_bytes()
    image = image_path.read_bytes()

    if stock[:8] != b"ANDROID!":
        raise SystemExit(f"Invalid Android boot magic in {stock_path}")
    hdr_ver = struct.unpack_from("<I", stock, 40)[0]
    if hdr_ver != 4:
        raise SystemExit(f"Expected boot header v4, got v{hdr_ver}")
    ramdisk_size = struct.unpack_from("<I", stock, 12)[0]
    sig_size = struct.unpack_from("<I", stock, 1580)[0]
    if ramdisk_size != 0:
        raise SystemExit(
            f"Stock boot.img contains a ramdisk ({ramdisk_size} bytes); "
            "this tool expects a kernel-only GKI v4 boot.img."
        )
    if sig_size != 0:
        raise SystemExit(f"Unexpected non-zero v4 boot_signature size: {sig_size}")
    if len(image) < 64 or image[56:60] != b"ARMd":
        raise SystemExit(f"{image_path} does not have an ARM64 Linux Image magic (ARMd)")

    hdr = bytearray(stock[:4096])
    struct.pack_into("<I", hdr, 8, len(image))

    pad = (-len(image)) % 4096
    blob = bytes(hdr) + image + (b"\x00" * pad)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_bytes(blob)

    os_ver = struct.unpack_from("<I", hdr, 16)[0]
    digest = hashlib.sha256(blob).hexdigest()
    print(f"Repacked: {out_path}")
    print(f"  total_size={len(blob)} bytes ({len(blob) / 1024 / 1024:.2f} MiB)")
    print(f"  kernel_size={len(image)} bytes, header_version=4, os_version={hex(os_ver)}")
    print(f"  sha256={digest}")


def main(argv: list[str]) -> int:
    if len(argv) != 4:
        print(
            "Usage: python3 scripts/repack-boot.py STOCK_BOOT_IMG COMPILED_IMAGE OUTPUT_BOOT_IMG",
            file=sys.stderr,
        )
        return 2
    repack(Path(argv[1]), Path(argv[2]), Path(argv[3]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
