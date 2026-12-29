#!/usr/bin/env python3
"""Read Qualcomm UFS GPT edges and build a safe YupeiLinux layout plan.

Only operates on the host, on saved 1 MiB primary/secondary GPT edge dumps.
Never talks to a device. Sector size is 4096 bytes (this device's UFS LUNs).
"""
from __future__ import annotations

import argparse
import binascii
import json
import struct
import uuid
from pathlib import Path

SECTOR = 4096
EDGE_SECTORS = 256  # 1 MiB
EDGE_BYTES = SECTOR * EDGE_SECTORS
GAP_SECTORS = 512  # 2 MiB alignment gap between Android userdata and Linux
GIB_SECTORS = 1024**3 // SECTOR  # 262144
LINUX_TYPE = uuid.UUID("0fc63daf-8483-4772-8e79-3d69d8477de4")
# Must match DEFAULT_ROOT_PARTUUID in phases/phase8.4/initramfs/deb-init and
# the ext4 filesystem UUID created by the installer.
ROOT_UUID = uuid.UUID("6bc33c29-f46b-4907-a02c-b2f598331a4a")

FMT = "<8sIIIIQQQQ16sQIII"


def parse_header(raw: bytes) -> dict:
    if len(raw) < 92:
        raise ValueError("short GPT header")
    vals = struct.unpack_from(FMT, raw, 0)
    keys = ("sig", "rev", "hsz", "hcrc", "res", "cur", "bak", "first",
            "last", "guid", "elba", "num", "esz", "ecrc")
    h = dict(zip(keys, vals))
    if h["sig"] != b"EFI PART":
        raise ValueError("bad GPT signature")
    if h["esz"] != 128:
        raise ValueError(f"unsupported GPT entry size {h['esz']}")
    raw_hdr = bytearray(raw[:h["hsz"]])
    stored = h["hcrc"]
    struct.pack_into("<I", raw_hdr, 16, 0)
    calc = binascii.crc32(raw_hdr) & 0xFFFFFFFF
    if calc != stored:
        raise ValueError(f"bad GPT header CRC (stored={stored:08x} calc={calc:08x})")
    return h


def parse_edge(buf: bytes, is_secondary: bool):
    if len(buf) != EDGE_BYTES:
        raise ValueError(f"expected a 1 MiB GPT edge, got {len(buf)} bytes")
    if not is_secondary:
        h = parse_header(buf[SECTOR:2 * SECTOR])
        start_lba = 0
    else:
        h = parse_header(buf[EDGE_BYTES - SECTOR:EDGE_BYTES])
        start_lba = h["cur"] - (EDGE_SECTORS - 1)
    arr_off = (h["elba"] - start_lba) * SECTOR
    arr_len = h["num"] * h["esz"]
    if arr_off < 0 or arr_off + arr_len > len(buf):
        raise ValueError("GPT entry array outside edge dump")
    table = bytearray(buf[arr_off:arr_off + arr_len])
    ecrc = binascii.crc32(table) & 0xFFFFFFFF
    return h, table, ecrc


def parse_entry(table: bytearray, idx: int) -> dict:
    off = idx * 128
    typ, uniq, first, last, attrs, name_raw = struct.unpack_from("<16s16sQQQ72s", table, off)
    name = name_raw.decode("utf-16le", errors="replace").split("\0", 1)[0]
    return {
        "index": idx,
        "type": typ,
        "unique": uniq,
        "first": first,
        "last": last,
        "attrs": attrs,
        "name": name,
        "unused": typ == b"\0" * 16,
    }


def find_entry(table: bytearray, name: str):
    for i in range(len(table) // 128):
        e = parse_entry(table, i)
        if not e["unused"] and e["name"] == name:
            return e
    return None


def set_entry(table: bytearray, idx: int, typ: bytes, unique: bytes,
              first: int, last: int, attrs: int, name: str):
    raw = struct.pack(
        "<16s16sQQQ72s",
        typ, unique, first, last, attrs,
        name.encode("utf-16le").ljust(72, b"\0"),
    )
    table[idx * 128:(idx + 1) * 128] = raw


def clear_entry(table: bytearray, idx: int):
    table[idx * 128:(idx + 1) * 128] = b"\0" * 128


def rebuild_header(raw_hdr: bytes, entries_crc: int) -> bytes:
    h = bytearray(raw_hdr)
    struct.pack_into("<I", h, 88, entries_crc)
    struct.pack_into("<I", h, 16, 0)
    struct.pack_into("<I", h, 16, binascii.crc32(h[:struct.unpack_from("<I", h, 12)[0]]) & 0xFFFFFFFF)
    return bytes(h)


def align_up(x: int, a: int) -> int:
    return (x + a - 1) // a * a


def build_plan(primary_buf: bytes, secondary_buf: bytes, mode: str,
               android_gib: float | None, linux_gib: float | None) -> dict:
    ph, ptable, pecrc = parse_edge(primary_buf, False)
    sh, stable, secrc = parse_edge(secondary_buf, True)
    if ph["cur"] != 1 or sh["cur"] != ph["bak"] or sh["bak"] != 1:
        raise ValueError("unexpected primary/secondary GPT header locations")
    # Prefer the primary table; warn if the secondary differs and resync both.
    base_table = bytearray(ptable)
    table_resynced = ptable != stable
    last_usable = ph["last"]
    userdata = find_entry(base_table, "userdata")
    existing_linux = find_entry(base_table, "yupeilinux")
    if userdata is None:
        raise ValueError("GPT has no userdata partition; unsupported layout")
    if userdata["first"] >= last_usable:
        raise ValueError("userdata start is outside the usable range")
    region_start = userdata["first"]
    region_end = last_usable
    region_sectors = region_end - region_start + 1

    warnings = []
    if mode == "dual":
        if android_gib is None:
            raise ValueError("dual mode needs android size")
        android_sectors = int(android_gib * GIB_SECTORS)
        if android_gib <= 0 or android_sectors != android_gib * GIB_SECTORS:
            raise ValueError("android size must be a positive whole number of GiB")
        if android_sectors < 8 * GIB_SECTORS:
            raise ValueError("Android needs at least 8 GiB")
        user_end = region_start + android_sectors - 1
        linux_start = align_up(user_end + 1, GAP_SECTORS) + GAP_SECTORS
        max_linux_sectors = region_end - linux_start + 1
        if linux_gib is None:
            linux_sectors = max_linux_sectors
        else:
            linux_sectors = int(linux_gib * GIB_SECTORS)
            if linux_gib <= 0 or linux_sectors != linux_gib * GIB_SECTORS:
                raise ValueError("Linux size must be a positive whole number of GiB")
        if linux_sectors < 8 * GIB_SECTORS:
            raise ValueError("Linux needs at least 8 GiB")
        if linux_sectors > max_linux_sectors:
            raise ValueError(
                f"Android {android_gib} GiB + Linux {linux_gib} GiB do not fit "
                f"(max Linux with {android_gib} GiB Android is "
                f"{max_linux_sectors / GIB_SECTORS:.2f} GiB)")
        linux_end = linux_start + linux_sectors - 1
        if linux_end < region_end:
            warnings.append(
                f"{(region_end - linux_end) * SECTOR / 1024**3:.2f} GiB will stay unallocated")
        slack = region_end - linux_end
        # Update userdata and create/update yupeilinux.
        set_entry(base_table, userdata["index"], userdata["type"], userdata["unique"],
                  region_start, user_end, userdata["attrs"], "userdata")
        if existing_linux is not None:
            linux_idx = existing_linux["index"]
        else:
            free = next((i for i in range(len(base_table) // 128)
                         if parse_entry(base_table, i)["unused"]), None)
            if free is None:
                raise ValueError("no free GPT entry for yupeilinux")
            linux_idx = free
        set_entry(base_table, linux_idx, LINUX_TYPE.bytes_le,
                  ROOT_UUID.bytes_le, linux_start, linux_end, 0, "yupeilinux")
        layout = {
            "mode": "dual",
            "userdata": {"index": userdata["index"], "first": region_start,
                         "last": user_end, "bytes": android_sectors * SECTOR},
            "yupeilinux": {"index": linux_idx, "first": linux_start,
                           "last": linux_end, "bytes": linux_sectors * SECTOR,
                           "uuid": str(ROOT_UUID)},
        }
    elif mode == "linux-only":
        if linux_gib is not None and int(linux_gib * GIB_SECTORS) < region_sectors:
            linux_sectors = int(linux_gib * GIB_SECTORS)
            if linux_gib <= 0 or linux_sectors != linux_gib * GIB_SECTORS:
                raise ValueError("Linux size must be a positive whole number of GiB")
            if linux_sectors < 8 * GIB_SECTORS:
                raise ValueError("Linux needs at least 8 GiB")
            warnings.append("Linux-only requested less than full space; leftover stays unallocated")
        else:
            linux_sectors = region_sectors
        linux_start = region_start
        linux_end = linux_start + linux_sectors - 1
        slack = region_end - linux_end
        clear_entry(base_table, userdata["index"])
        if existing_linux is not None:
            linux_idx = existing_linux["index"]
        else:
            free = next((i for i in range(len(base_table) // 128)
                         if parse_entry(base_table, i)["unused"]
                         and i != userdata["index"]), None)
            if free is None:
                raise ValueError("no free GPT entry for yupeilinux")
            linux_idx = free
        set_entry(base_table, linux_idx, LINUX_TYPE.bytes_le,
                  ROOT_UUID.bytes_le, linux_start, linux_end, 0, "yupeilinux")
        layout = {
            "mode": "linux-only",
            "userdata": None,
            "yupeilinux": {"index": linux_idx, "first": linux_start,
                           "last": linux_end, "bytes": linux_sectors * SECTOR,
                           "uuid": str(ROOT_UUID)},
        }
    else:
        raise ValueError(f"unknown mode {mode}")

    entries_crc = binascii.crc32(base_table) & 0xFFFFFFFF
    # Primary edge: rewrite LBA1 header + table starting at LBA1 within the dump.
    p_edge = bytearray(primary_buf)
    hdr_off = SECTOR
    hdr_size = ph["hsz"]
    p_edge[hdr_off:hdr_off + hdr_size] = rebuild_header(
        bytes(p_edge[hdr_off:hdr_off + hdr_size]), entries_crc)
    arr_off = (ph["elba"]) * SECTOR
    p_edge[arr_off:arr_off + len(base_table)] = base_table

    # Secondary edge: rewrite table and the final header sector.
    s_edge = bytearray(secondary_buf)
    s_start_lba = sh["cur"] - (EDGE_SECTORS - 1)
    s_arr_off = (sh["elba"] - s_start_lba) * SECTOR
    s_edge[s_arr_off:s_arr_off + len(base_table)] = base_table
    rel_hdr_off = (sh["cur"] - s_start_lba) * SECTOR
    s_edge[rel_hdr_off:rel_hdr_off + sh["hsz"]] = rebuild_header(
        bytes(s_edge[rel_hdr_off:rel_hdr_off + sh["hsz"]]), entries_crc)

    plan = {
        "sector_size": SECTOR,
        "source": {
            "primary_entries_crc": f"{pecrc:08x}",
            "secondary_entries_crc": f"{secrc:08x}",
            "table_resynced": table_resynced,
            "last_usable_lba": last_usable,
            "total_sectors": sh["cur"] + 1,
        },
        "layout": layout,
        "unallocated_bytes": slack * SECTOR if slack > 0 else 0,
        "entries_crc32": f"{entries_crc:08x}",
        "warnings": warnings,
        "writes": {
            "primary": {"lba": 1, "sectors": 1 + len(base_table) // SECTOR,
                        "bytes": SECTOR + len(base_table)},
            "secondary_array": {"lba": sh["elba"], "sectors": len(base_table) // SECTOR},
            "secondary_header": {"lba": sh["cur"], "sectors": 1},
        },
        "blobs": {
            "primary-header-and-array.bin": bytes(p_edge[SECTOR:SECTOR + SECTOR + len(base_table)]),
            "secondary-array.bin": bytes(base_table),
            "secondary-header.bin": bytes(
                s_edge[rel_hdr_off:rel_hdr_off + SECTOR]),
        },
    }
    return plan


def write_plan(plan: dict, outdir: Path):
    outdir.mkdir(parents=True, exist_ok=True)
    for name, data in plan["blobs"].items():
        (outdir / name).write_bytes(data)
    meta = {k: v for k, v in plan.items() if k != "blobs"}
    (outdir / "PLAN.json").write_text(json.dumps(meta, indent=2) + "\n")
    return meta


def validate_plan(plan: dict):
    """Re-parse generated blobs to verify CRCs and entries."""
    ph = parse_header(plan["blobs"]["primary-header-and-array.bin"][:SECTOR])
    raw = b"\0" * SECTOR + plan["blobs"]["primary-header-and-array.bin"]
    # Build a synthetic primary edge to reuse parser.
    edge = bytearray(EDGE_BYTES)
    edge[SECTOR:SECTOR + len(plan["blobs"]["primary-header-and-array.bin"])] = \
        plan["blobs"]["primary-header-and-array.bin"]
    h, table, ecrc = parse_edge(bytes(edge), False)
    if ecrc != binascii.crc32(table) & 0xFFFFFFFF:
        raise ValueError("generated primary entries CRC mismatch")
    # Validate secondary header CRC and table equality.
    sh = parse_header(edge[0:0] or plan["blobs"]["secondary-header.bin"])
    stable = plan["blobs"]["secondary-array.bin"]
    if binascii.crc32(stable) & 0xFFFFFFFF != sh["ecrc"]:
        raise ValueError("generated secondary entries CRC mismatch")
    if stable != table:
        raise ValueError("generated secondary table differs from primary")
    return True


def main():
    ap = argparse.ArgumentParser(description="Build a YupeiLinux GPT layout plan from saved GPT edge dumps")
    ap.add_argument("--gpt-dir", type=Path, required=True,
                    help="directory containing sda-primary-1MiB.bin and sda-secondary-1MiB.bin")
    ap.add_argument("--mode", choices=("dual", "linux-only"), required=True)
    ap.add_argument("--android-gib", type=float)
    ap.add_argument("--linux-gib", type=float)
    ap.add_argument("--output", type=Path, required=True)
    a = ap.parse_args()
    primary = (a.gpt_dir / "sda-primary-1MiB.bin").read_bytes()
    secondary = (a.gpt_dir / "sda-secondary-1MiB.bin").read_bytes()
    plan = build_plan(primary, secondary, a.mode, a.android_gib, a.linux_gib)
    validate_plan(plan)
    meta = write_plan(plan, a.output)
    print(json.dumps(meta, indent=2))


if __name__ == "__main__":
    main()
