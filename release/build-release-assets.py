#!/usr/bin/env python3
"""Build deterministic GitHub Release assets for the YupeiLinux installer.

Creates:
  rootfs-phase7.2-charger-fast-v1.tar.gz  (copied from local build)
  boot-p84-persist-v2.img                 (temporary recovery boot)
  boot-a-p84-avb-v2.img                   (slot A Debian boot with AVB footer)
  yupei-rom-slot-a-OS4.0.2.0.XPZMIXM.tar.gz (only the 8 required ROM images)
  RELEASE_SHA256SUMS.txt

Usage:
  python3 release/build-release-assets.py --out dist [--rom-images DIR]
"""
from __future__ import annotations
import argparse, gzip, hashlib, io, shutil, tarfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
ROM_IMAGES = [
    "vendor_boot.img", "init_boot.img", "dtbo.img", "vbmeta.img",
    "vbmeta_system.img", "recovery.img", "metadata.img", "misc.img",
]
DEFAULT_ROM = Path("/mnt/no-tocar/yupei-roms/OS4.0.2.0.XPZMIXM/"
                   "yupei_global_images_OS4.0.2.0.XPZMIXM_17.0/images")
ROOTFS = Path("/home/lucas/yupei-phase7-work/phase7.2-charger-fast-v1/"
              "rootfs-phase7.2-charger-fast-v1.tar.gz")
BOOT_TEMP = REPO / "phases/phase8.4/boot/boot-p84-persist-v2.img"
BOOT_SLOT_A = REPO / "phases/phase8.6/work/boot-a-p84-avb-v2.img"


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def deterministic_rom_tar(images: Path, out: Path):
    with out.open("wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, compresslevel=6, mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode="w") as tf:
                for name in sorted(ROM_IMAGES):
                    src = images / name
                    if not src.is_file():
                        raise SystemExit(f"missing ROM image: {src}")
                    st = src.stat()
                    ti = tarfile.TarInfo(f"images/{name}")
                    ti.size = st.st_size
                    ti.mtime = 0
                    ti.mode = 0o644
                    ti.uid = ti.gid = 0
                    ti.uname = ti.gname = ""
                    with src.open("rb") as f:
                        tf.addfile(ti, f)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=Path, default=REPO / "dist")
    ap.add_argument("--rom-images", type=Path, default=DEFAULT_ROM)
    ap.add_argument("--rootfs", type=Path, default=ROOTFS)
    ap.add_argument("--skip-copy-big", action="store_true",
                    help="only build the ROM archive (useful if copying big files is inconvenient)")
    a = ap.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    assets = {}
    if not a.skip_copy_big:
        for src, name in [
            (a.rootfs, "rootfs-phase7.2-charger-fast-v1.tar.gz"),
            (BOOT_TEMP, "boot-p84-persist-v2.img"),
            (BOOT_SLOT_A, "boot-a-p84-avb-v2.img"),
        ]:
            dst = a.out / name
            print(f"copy {src} -> {dst}", flush=True)
            shutil.copy2(src, dst)
            assets[name] = dst
    rom_name = "yupei-rom-slot-a-OS4.0.2.0.XPZMIXM.tar.gz"
    rom_out = a.out / rom_name
    print(f"building {rom_out} ...", flush=True)
    deterministic_rom_tar(a.rom_images, rom_out)
    assets[rom_name] = rom_out
    with (a.out / "RELEASE_SHA256SUMS.txt").open("w") as f:
        for name, path in sorted(assets.items()):
            digest = sha256(path)
            f.write(f"{digest}  {name}\n")
            print(f"{digest}  {name}  ({path.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
