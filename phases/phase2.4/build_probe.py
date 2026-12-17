#!/usr/bin/env python3
"""Build the Phase 2.3 Probe boot.img (Android boot header v4, no AVB).

Reads the stock boot header layout from the existing probe image (itself derived
from the stock boot_b.img header v4), writes a new cmdline with an exclusive
yupeilinux marker, and packs kernel + LZ4-legacy ramdisk with page padding.
No partition/AVB metadata is generated or modified.
"""
import argparse, hashlib, struct, sys

PAGE = 4096
CMD_OFF, CMD_LEN = 44, 1536


def pad4096(b: bytes) -> bytes:
    return b + b"\0" * ((-len(b)) % PAGE)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--header-from", required=True)
    ap.add_argument("--kernel", required=True)
    ap.add_argument("--ramdisk", required=True)
    ap.add_argument("--cmdline", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    hdr = bytearray(open(a.header_from, "rb").read(PAGE))
    if hdr[:8] != b"ANDROID!":
        sys.exit("not ANDROID!")
    kernel = open(a.kernel, "rb").read()
    ramdisk = open(a.ramdisk, "rb").read()
    cmd = a.cmdline.encode()
    if len(cmd) >= CMD_LEN:
        sys.exit("cmdline too long")

    # Header fields (boot_img_hdr v4, little endian)
    struct.pack_into("<I", hdr, 8, len(kernel))       # kernel_size
    struct.pack_into("<I", hdr, 12, len(ramdisk))     # ramdisk_size
    struct.pack_into("<I", hdr, 16, 0)                # os_version
    struct.pack_into("<I", hdr, 20, 1584)             # header_size
    for i in range(4):
        struct.pack_into("<I", hdr, 24 + 4 * i, 0)    # reserved
    struct.pack_into("<I", hdr, 40, 4)                # header_version
    hdr[CMD_OFF:CMD_OFF + CMD_LEN] = b"\0" * CMD_LEN  # clear cmdline
    hdr[CMD_OFF:CMD_OFF + len(cmd)] = cmd
    struct.pack_into("<I", hdr, 1580, 0)              # signature_size

    img = bytes(hdr) + pad4096(kernel) + pad4096(ramdisk)
    with open(a.out, "wb") as f:
        f.write(img)
    print(f"wrote {a.out}: {len(img)} bytes, sha256={hashlib.sha256(img).hexdigest()}")
    print(f"kernel={len(kernel)} ramdisk={len(ramdisk)} cmdline={a.cmdline!r}")


if __name__ == "__main__":
    main()
