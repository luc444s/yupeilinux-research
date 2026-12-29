#!/usr/bin/env python3
"""Install the YupeiLinux Android apps on a connected Xiaomi Pad 8.

Installs:
  1. Magisk APK (provides root for the tile/module workflow)
  2. YupeiLinux Quick Settings tile APK (org.yupeilinux.boot)

Also installs the yupei-boot Magisk module ZIP (the binary that provides
/system/bin/yupei-boot) via `magisk --install-module` when root is available;
otherwise copies it to /sdcard/Download/YupeiLinux/ for manual installation.
"""

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
DEFAULT_TILE_APK = ROOT / "phases/phase8.8/integration/android/yupei-linux-tile.apk"
DEFAULT_MAGISK_APK = Path.home() / "yupei-backup/Magisk-v31.1.apk"
DEFAULT_MODULE_ZIP = ROOT / "phases/phase8.8/integration/android/yupei-boot-magisk-v0.1.0.zip"
MODULE_README = ROOT / "phases/phase8.8/integration/android/README.md"
REMOTE_MODULE_DIR = "/sdcard/Download/YupeiLinux"


def run(cmd, capture=False):
    return subprocess.run(cmd, stdout=subprocess.PIPE if capture else None,
                          stderr=subprocess.STDOUT if capture else None,
                          text=True)


def adb_path():
    adb = shutil.which("adb")
    if not adb:
        sys.exit("error: adb not found in PATH (install android-platform-tools)")
    return adb


def pick_device(adb, serial=None):
    out = subprocess.run([adb, "devices"], stdout=subprocess.PIPE, text=True, check=True).stdout
    devices = []
    for line in out.splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 2 and parts[1] == "device":
            devices.append(parts[0])
    if serial:
        if serial not in devices:
            sys.exit(f"error: device {serial} not connected/authorized (adb devices: {devices or 'none'})")
        return serial
    if not devices:
        sys.exit("error: no authorized Android device found; enable USB debugging and authorize this PC")
    if len(devices) > 1:
        sys.exit(f"error: multiple devices connected {devices}; use --serial SERIAL")
    return devices[0]


def install_apk(adb, serial, label, apk: Path):
    if not apk.is_file():
        sys.exit(f"error: {label} APK not found: {apk}")
    print(f"[yupei] installing {label}: {apk.name}")
    res = subprocess.run([adb, "-s", serial, "install", "-r", str(apk)])
    if res.returncode != 0:
        sys.exit(f"error: failed to install {label} ({apk})")
    print(f"[yupei] {label}: OK")


def su_prefix(adb, serial):
    """Return an adb shell command prefix that runs as root, or None."""
    for su in ("/debug_ramdisk/su", "/system/bin/su"):
        res = subprocess.run(
            [adb, "-s", serial, "shell", f"{su} -c id"],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if res.returncode == 0 and "uid=0" in res.stdout:
            return su
    return None


def install_module(adb, serial, module_zip: Path):
    if not module_zip.is_file():
        sys.exit(f"error: Magisk module not found: {module_zip}")
    su = su_prefix(adb, serial)
    if su is None:
        print("[yupei] root via su not available; copying module for manual install")
        push_module(adb, serial, module_zip)
        return False

    remote_tmp = "/data/local/tmp/yupei-boot-magisk.zip"
    print(f"[yupei] installing Magisk module: {module_zip.name}")
    subprocess.run([adb, "-s", serial, "push", str(module_zip), remote_tmp], check=True)
    cmd = f"{su} -c 'magisk --install-module {remote_tmp} && rm -f {remote_tmp}'"
    res = subprocess.run([adb, "-s", serial, "shell", cmd])
    if res.returncode != 0:
        sys.exit("error: magisk --install-module failed (see output above)")
    print("[yupei] Magisk module installed: OK (reboot the tablet to activate it)")
    return True


def push_module(adb, serial, module_zip: Path):
    if not module_zip.is_file():
        sys.exit(f"error: Magisk module not found: {module_zip}")
    subprocess.run([adb, "-s", serial, "shell", "mkdir", "-p", REMOTE_MODULE_DIR], check=True)
    for src in (module_zip, MODULE_README):
        if src.is_file():
            print(f"[yupei] pushing {src.name} -> {REMOTE_MODULE_DIR}/")
            subprocess.run([adb, "-s", serial, "push", str(src), REMOTE_MODULE_DIR + "/"], check=True)
    print("[yupei] module copied; install it from Magisk -> Modules -> Install from storage")


def main():
    ap = argparse.ArgumentParser(description="Install Magisk and the YupeiLinux tile APK via adb")
    ap.add_argument("--serial", help="adb serial of the tablet (default: only connected device)")
    ap.add_argument("--magisk", type=Path, default=DEFAULT_MAGISK_APK,
                    help=f"path to Magisk APK (default: {DEFAULT_MAGISK_APK})")
    ap.add_argument("--tile", type=Path, default=DEFAULT_TILE_APK,
                    help=f"path to tile APK (default: {DEFAULT_TILE_APK})")
    ap.add_argument("--skip-module", action="store_true",
                    help="do not install the yupei-boot Magisk module")
    ap.add_argument("--module-zip", type=Path, default=DEFAULT_MODULE_ZIP,
                    help=f"path to Magisk module ZIP (default: {DEFAULT_MODULE_ZIP})")
    args = ap.parse_args()

    adb = adb_path()
    serial = pick_device(adb, args.serial)

    install_apk(adb, serial, "Magisk", args.magisk)
    install_apk(adb, serial, "YupeiLinux tile", args.tile)
    module_installed = False
    if not args.skip_module:
        module_installed = install_module(adb, serial, args.module_zip)

    print()
    step = 1
    print("Next on the tablet:")
    print(f"  {step}. Open Magisk -> Superuser and authorize the YupeiLinux app (and Termux if used).")
    if module_installed:
        step += 1
        print(f"  {step}. Reboot the tablet to activate the Magisk module.")
    elif not args.skip_module:
        step += 1
        print(f"  {step}. Magisk -> Modules -> Install from storage -> Download/YupeiLinux/"
              + args.module_zip.name + "; then reboot.")
    step += 1
    print(f"  {step}. Add the 'YupeiLinux' tile in Quick Settings.")


if __name__ == "__main__":
    main()
