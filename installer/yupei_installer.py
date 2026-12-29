#!/usr/bin/env python3
"""YupeiLinux automated host-side installer for the Xiaomi Pad 8 (yupei).

Flow:
  1. Detect a connected device via adb/fastboot and verify the bootloader is
     unlocked (aborts on a locked device).
  2. Ask dual boot (Android + YupeiLinux) or Linux only, and the space split.
  3. Build a new GPT layout from the current 4 KiB GPT (never inventing
     geometry) and write primary/secondary GPT structures safely.
  4. Back up GPT edges and critical partitions to the host.
  5. Build the ext4 YupeiLinux rootfs image from the pinned Phase 7.2 rootfs.
  6. Flash the Debian slot-A boot chain and the 4K kernel, write the rootfs,
     recreate Android userdata (dual boot only), switch active slot A with
     yupei-boot and reboot into YupeiLinux.

The default is DRY-RUN (planning only). Device writes require --apply and an
explicit confirmation token. This tool does not lock/unlock bootloaders.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import http.server
import os
import re
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gpt_layout  # noqa: E402

REPO = Path(__file__).resolve().parent.parent
DEFAULT_ROOTFS = Path(
    os.environ.get(
        "YUPEI_ROOTFS_TAR",
        "/home/lucas/yupei-phase7-work/phase7.2-charger-fast-v1/"
        "rootfs-phase7.2-charger-fast-v1.tar.gz",
    )
)
ROOTFS_SHA = "97b6dfbe0e348aa2ed42a58579cd7a1acad202ae20ec50162ec43a1f2a3cf731"
DEFAULT_TEMP_BOOT = REPO / "phases/phase8.4/boot/boot-p84-persist-v2.img"
DEFAULT_SLOT_A_BOOT = REPO / "phases/phase8.6/work/boot-a-p84-avb-v2.img"
SLOT_A_BOOT_SHA = "f9abbd79842e95ef4ef7a8d03289ad8ca36d59188fbeb0da917810d469f6b394"
TEMP_BOOT_SHA = "96526aac64afc2829e69333652fec4f7bf148bf9ae5799d0c5b3e11fda42a47a"
ROM_ASSET_NAME = "yupei-rom-slot-a-OS4.0.2.0.XPZMIXM.tar.gz"
ROM_ASSET_SHA = "9f8dd50cc01d0d6c7a735e1ccb4df4f2686c420ac1319715d526d5f779ec90cb"
ROM_SHAS = {
    "vendor_boot.img": "5cfc1d847391f2457f8f33227e0b5429e635fb66284f926dbc8eae77c260b0d7",
    "init_boot.img": "e2191663313aecbb8422f57b67de5f6bee8b6e90d479005495d10b7b2e0c499d",
    "dtbo.img": "b6431941a9f4010677b4ef6b54eb1c39c68748a048c90a58728b5458098ce3d3",
    "vbmeta.img": "11f59c5b06f86fe909ad699380dc1861dc2fc6f284253ae1e00e156526d70149",
    "vbmeta_system.img": "583269d014d02407b62ced7e5e60ebec945aeff645c52ed540117947e2a5e60a",
    "recovery.img": "acb130964c0e3fc1e4521bcf4d8239ca4212e747736e0e9e0909fb36174cfdd5",
    "metadata.img": "e3203ec421d68dd10d05f7c3d04f0b0ca2db5ca9a2daef036d399502e7e3c694",
    "misc.img": "9f1dcbc35c350d6027f98be0f5c8b43b42ca52b7604459c0c42be3aa88913d47",
}
DEFAULT_YUPEI_BOOT = REPO / "phases/phase8.7/yupei-boot/artifacts/yupei-boot-aarch64-linux-gnu"
DEFAULT_ROM_CANDIDATES = [
    Path("/mnt/no-tocar/yupei-roms/OS4.0.2.0.XPZMIXM/"
         "yupei_global_images_OS4.0.2.0.XPZMIXM_17.0/images"),
    Path("/home/lucas/yupei-roms/OS4.0.2.0.XPZMIXM/"
         "yupei_global_images_OS4.0.2.0.XPZMIXM_17.0/images"),
]
ROM_FILES = {
    "vendor_boot": "vendor_boot.img",
    "init_boot": "init_boot.img",
    "dtbo": "dtbo.img",
    "vbmeta": "vbmeta.img",
    "vbmeta_system": "vbmeta_system.img",
    "recovery": "recovery.img",
    "metadata": "metadata.img",
    "misc": "misc.img",
}
CRITICAL_PARTITIONS = [
    "boot_a", "boot_b", "init_boot_a", "init_boot_b",
    "vendor_boot_a", "vendor_boot_b", "dtbo_a", "dtbo_b",
    "vbmeta_a", "vbmeta_b", "vbmeta_system_a", "vbmeta_system_b",
    "recovery_a", "recovery_b", "misc", "metadata", "devinfo", "secinfo",
    "keystore", "modemst1", "modemst2", "fsg", "fsc", "persist",
]
HTTP_PORT = 8767
EXTENT_PORT = 8771


def log(msg: str):
    print(f"[yupei-installer] {msg}", flush=True)


def die(msg: str):
    print(f"[yupei-installer] ERROR: {msg}", file=sys.stderr, flush=True)
    sys.exit(1)


def run(cmd, check=True, capture=False, timeout=None, input_bytes=None):
    log("$ " + " ".join(str(c) for c in cmd))
    if capture:
        p = subprocess.run(cmd, input=input_bytes, stdout=subprocess.PIPE,
                           stderr=subprocess.PIPE, timeout=timeout)
        if check and p.returncode != 0:
            die(f"command failed ({p.returncode}): {' '.join(map(str, cmd))}\n"
                f"{p.stderr.decode(errors='replace')[-2000:]}")
        return p
    p = subprocess.run(cmd, input=input_bytes, timeout=timeout)
    if check and p.returncode != 0:
        die(f"command failed ({p.returncode}): {' '.join(map(str, cmd))}")
    return p


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def check_sha(path: Path, expected: str):
    if not path.is_file():
        die(f"missing file: {path}")
    got = sha256_file(path)
    if got != expected:
        die(f"SHA-256 mismatch for {path}: got {got}, expected {expected}")
    log(f"sha256 OK: {path.name} {got[:16]}...")



def classify_rom(props: dict) -> tuple[str, str]:
    """Return (region, reason) where region is 'global', 'china' or 'unknown'."""
    hwc = (props.get("ro.boot.hwc") or "").strip().upper()
    country = (props.get("ro.boot.ptcountrycode") or "").strip().lower()
    fp = (props.get("ro.build.fingerprint") or "").strip()
    inc = (props.get("ro.build.version.incremental") or "").strip().upper()
    name = (props.get("ro.product.name") or "").strip().lower()
    model = (props.get("ro.product.model") or "").strip().upper()
    fp_product = ""
    m = re.match(r"^[^/]+/([^/]+)/[^/]+:", fp)
    if m:
        fp_product = m.group(1).lower()
    china_hits = []
    if hwc in ("CN", "CHINA"):
        china_hits.append(f"ro.boot.hwc={hwc}")
    if country in ("cn", "china"):
        china_hits.append(f"ro.boot.ptcountrycode={country}")
    if "CNXM" in inc:
        china_hits.append(f"incremental={inc}")
    if fp_product == "yupei":
        china_hits.append("fingerprint_product=yupei")
    if model.endswith("C"):
        china_hits.append(f"model={model}")
    global_hits = []
    if hwc in ("GL", "GLOBAL", "ROW", "EU", "IN"):
        global_hits.append(f"ro.boot.hwc={hwc}")
    if country == "global":
        global_hits.append(f"ro.boot.ptcountrycode={country}")
    if fp_product == "yupei_global" or name == "yupei_global" or "yupei_global" in fp:
        global_hits.append("product=yupei_global")
    if inc.endswith("MIXM") or "MIXM" in inc:
        global_hits.append(f"incremental={inc}")
    if china_hits and not global_hits:
        return "china", "Chinese ROM signals: " + ", ".join(china_hits)
    if global_hits and not china_hits:
        return "global", "Global ROM signals: " + ", ".join(global_hits)
    if china_hits and global_hits:
        # Conflicting metadata is treated as unsafe/unknown.
        return "unknown", ("conflicting region signals (global: " + ", ".join(global_hits) +
                           "; china: " + ", ".join(china_hits) + ")")
    return "unknown", "no clear global ROM signals"


class Device:
    def __init__(self, serial: str | None):
        self.serial = serial
        self.mode = None
        self.product = None
        self.unlocked = False
        self.region = "unknown"
        self.region_reason = ""
        self.rom_props = {}

    def _pick_serial(self):
        if self.serial:
            return
        fb = subprocess.run(["fastboot", "devices"], stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, text=True).stdout.split()
        adb = subprocess.run(["adb", "devices"], stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, text=True).stdout.splitlines()
        adb_serials = [l.split()[0] for l in adb[1:] if "\tdevice" in l]
        fb_serials = fb[::2]
        if len(fb_serials) == 1:
            self.serial = fb_serials[0]
        elif len(adb_serials) == 1:
            self.serial = adb_serials[0]
        elif len(fb_serials) + len(adb_serials) > 1:
            die(f"multiple devices connected; use --serial ({fb_serials + adb_serials})")
        else:
            die("no device found via adb or fastboot; connect the tablet with USB debugging "
                "enabled (Android) or boot into fastboot")

    def in_fastboot(self) -> bool:
        p = subprocess.run(["fastboot", "devices"], stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, text=True)
        return any(line.split()[0] == self.serial and line.split()[1] == "fastboot"
                   for line in p.stdout.splitlines() if len(line.split()) >= 2)

    def in_adb(self) -> bool:
        p = subprocess.run(["adb", "devices"], stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, text=True)
        return any(line.startswith(self.serial + "\tdevice") for line in p.stdout.splitlines())

    def fastboot(self, *args, capture=False, check=True, timeout=None):
        return run(["fastboot", "-s", self.serial, *args], capture=capture,
                   check=check, timeout=timeout)

    def getvar(self, key: str) -> str:
        p = self.fastboot("getvar", key, capture=True, check=False)
        out = (p.stdout + p.stderr).decode(errors="replace").replace("\r", "")
        m = re.search(rf"(?m)^{re.escape(key)}:\s*(.*)$", out)
        return m.group(1).strip() if m else ""

    def adb(self, *args, capture=False, timeout=None):
        return run(["adb", "-s", self.serial, *args], capture=capture, timeout=timeout)

    def adb_shell(self, cmd: str, timeout=None) -> str:
        p = self.adb("shell", cmd, capture=True, timeout=timeout)
        return p.stdout.decode(errors="replace").replace("\r", "")

    def adb_root_shell(self, cmd: str, timeout=None) -> str:
        p = self.adb("shell", "su -c " + shlex_quote(cmd), capture=True, timeout=timeout)
        return p.stdout.decode(errors="replace").replace("\r", "")

    def adb_root_execout(self, cmd: str) -> bytes:
        p = run(["adb", "-s", self.serial, "exec-out", "su -c " + shlex_quote(cmd)],
                capture=True)
        return p.stdout

    def detect(self, need_root: bool):
        self._pick_serial()
        if self.in_fastboot():
            self.mode = "fastboot"
            self.product = self.getvar("product")
            unlocked = self.getvar("unlocked")
            self.unlocked = unlocked == "yes"
        elif self.in_adb():
            self.mode = "adb"
            keys = [
                "ro.product.device", "ro.product.name", "ro.product.model",
                "ro.build.version.incremental", "ro.build.fingerprint",
                "ro.boot.hwc", "ro.boot.ptcountrycode",
                "ro.boot.flash.locked", "ro.boot.verifiedbootstate",
            ]
            self.rom_props = {k: self.adb_shell(f"getprop {k}").strip() for k in keys}
            self.product = self.rom_props.get("ro.product.device") or "unknown"
            locked = self.rom_props.get("ro.boot.flash.locked", "1")
            verified = self.rom_props.get("ro.boot.verifiedbootstate", "")
            self.unlocked = (locked == "0" or verified == "orange")
            self.region, self.region_reason = classify_rom(self.rom_props)
            if need_root:
                if not self.has_root():
                    die("adb device has no root. Enable Magisk/root for shell (adb shell su -c id) "
                        "so the installer can back up partitions and read GPT.")
        else:
            die("device not visible in adb or fastboot")
        log(f"device serial={self.serial} mode={self.mode} product={self.product} "
            f"unlocked={self.unlocked}")
        if self.product != "yupei":
            die(f"unsupported product '{self.product}' (expected Xiaomi Pad 8 'yupei')")
        if not self.unlocked:
            die("bootloader is LOCKED. Unlock it officially (Xiaomi Mi Unlock) before installing; "
                "this installer refuses locked devices.")
        if self.mode == "adb":
            log(f"ROM region: {self.region} ({self.region_reason})")
            log(f"Android build: {self.rom_props.get('ro.build.version.incremental','?')} "
                f"model={self.rom_props.get('ro.product.model','?')}")
            if self.region == "china":
                die("CHINESE ROM DETECTED (" + self.region_reason + "). This installer only "
                    "supports the Xiaomi Pad 8 GLOBAL ROM (yupei_global / ro.boot.hwc=GL / "
                    "build ending MIXM, e.g. OS4.0.2.0.XPZMIXM). Flash the global ROM first; "
                    "refusing to continue.")
            if self.region != "global":
                die("cannot confirm a GLOBAL ROM (" + self.region_reason + "). For safety the "
                    "installer only proceeds on a verified global ROM (yupei_global / "
                    "ro.boot.hwc=GL / build ending MIXM). Refusing to continue.")
        else:
            log("WARNING: device is in fastboot; cannot read Android ROM region props. "
                "Global ROM verification will be enforced when adb/Android is available "
                "(--apply always requires adb root).")

    def has_root(self) -> bool:
        try:
            p = self.adb("shell", "su -c id", capture=True, timeout=15)
            return b"uid=0" in p.stdout
        except Exception:
            return False

    def reboot_bootloader(self):
        if self.in_fastboot():
            return
        log("rebooting to bootloader...")
        self.adb("reboot", "bootloader", capture=True)
        wait_fastboot(self.serial, 120)

    def reboot_fastboot_from_device(self):
        wait_fastboot(self.serial, 90)


def shlex_quote(s: str) -> str:
    return "'" + s.replace("'", "'\"'\"'") + "'"


def wait_fastboot(serial: str, timeout: int):
    end = time.time() + timeout
    while time.time() < end:
        p = subprocess.run(["fastboot", "devices"], stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, text=True)
        if any(len(l.split()) >= 2 and l.split()[0] == serial and l.split()[1] == "fastboot"
               for l in p.stdout.splitlines()):
            log("device is in fastboot")
            return
        time.sleep(1)
    die(f"timed out waiting for fastboot device {serial}")


def wait_adb(serial: str, timeout: int):
    end = time.time() + timeout
    while time.time() < end:
        p = subprocess.run(["adb", "devices"], stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, text=True)
        if any(len(l.split()) >= 2 and l.split()[0] == serial and l.split()[1] == "device"
               for l in p.stdout.splitlines()):
            log("device is in adb")
            return
        time.sleep(1)
    die(f"timed out waiting for adb device {serial}")


def read_gpt_edges_from_adb(dev: Device, outdir: Path):
    outdir.mkdir(parents=True, exist_ok=True)
    size512 = int(dev.adb_root_shell("cat /sys/class/block/sda/size").strip())
    if size512 < 1024 * 1024:
        die(f"unexpected sda size: {size512} sectors")
    total4k = size512 * 512 // 4096
    log(f"reading sda GPT edges (total {total4k} x 4KiB sectors)...")
    primary = dev.adb_root_execout("dd if=/dev/block/sda bs=4096 count=256 2>/dev/null")
    if len(primary) != gpt_layout.EDGE_BYTES:
        die(f"short primary GPT edge: {len(primary)} bytes")
    skip = total4k - 256
    secondary = dev.adb_root_execout(
        f"dd if=/dev/block/sda bs=4096 skip={skip} count=256 2>/dev/null")
    if len(secondary) != gpt_layout.EDGE_BYTES:
        die(f"short secondary GPT edge: {len(secondary)} bytes")
    (outdir / "sda-primary-1MiB.bin").write_bytes(primary)
    (outdir / "sda-secondary-1MiB.bin").write_bytes(secondary)


def backup_critical(dev: Device, outdir: Path):
    outdir.mkdir(parents=True, exist_ok=True)
    manifest = outdir / "MANIFEST.txt"
    manifest.write_text(
        f"phase=installer\ncaptured_utc={dt.datetime.now(dt.timezone.utc).strftime('%Y%m%dT%H%M%SZ')}\n"
        f"serial={dev.serial}\nmode=critical partition backup before YupeiLinux install\n")
    for part in CRITICAL_PARTITIONS:
        out = outdir / f"{part}.img"
        cmd = (f"d=$(readlink -f /dev/block/by-name/{part}); "
               f"cat /sys/class/block/${{d##*/}}/size")
        try:
            raw = dev.adb_root_shell(cmd).strip()
            sectors = int(raw.splitlines()[-1])
        except Exception:
            die(f"cannot read size of partition {part}")
        expected = sectors * 512
        if out.exists() and out.stat().st_size == expected:
            log(f"backup already present and size-verified: {part}.img ({expected} bytes)")
            continue
        if out.exists():
            out.unlink()
        log(f"backup {part}: {expected} bytes")
        with out.open("wb") as f:
            p = subprocess.Popen(
                ["adb", "-s", dev.serial, "exec-out",
                 "su -c " + shlex_quote(f"dd if=/dev/block/by-name/{part} bs=4096 2>/dev/null")],
                stdout=f, stderr=subprocess.DEVNULL)
            rc = p.wait()
        if rc != 0:
            die(f"backup failed for {part}")
        if out.stat().st_size != expected:
            die(f"backup size mismatch for {part}: {out.stat().st_size} != {expected}")
    files = [outdir / f"{p}.img" for p in CRITICAL_PARTITIONS] + [manifest]
    with (outdir / "SHA256SUMS").open("w") as f:
        for path in files:
            f.write(f"{sha256_file(path)}  {path.name}\n")
    log(f"critical backups saved in {outdir}")


def build_rootfs_image(rootfs_tar: Path, image: Path, size: int):
    log(f"building ext4 rootfs image ({size} bytes) at {image}")
    if image.exists():
        die(f"refusing to overwrite {image}; use a fresh --work-dir")
    check_sha(rootfs_tar, ROOTFS_SHA)
    staging = image.parent / (image.name + ".staging")
    if staging.exists():
        die(f"staging dir exists: {staging}")
    staging.mkdir(parents=True)
    try:
        run(["tar", "--numeric-owner", "-xzf", str(rootfs_tar), "-C", str(staging)])
        with image.open("wb") as f:
            f.truncate(size)
        cmd = ["mkfs.ext4", "-F", "-L", "YUPEILINUX_ROOT", "-U", str(gpt_layout.ROOT_UUID),
               "-d", str(staging), str(image)]
        if os.geteuid() != 0:
            cmd = ["fakeroot", "--", *cmd]
        run(cmd)
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    run(["e2fsck", "-fn", str(image)])
    log("rootfs ext4 image validated with e2fsck")


def sparse_extents(image: Path):
    extents = []
    size = image.stat().st_size
    fd = os.open(image, os.O_RDONLY)
    try:
        pos = 0
        while pos < size:
            try:
                data = os.lseek(fd, pos, os.SEEK_DATA)
            except OSError:
                break
            hole = os.lseek(fd, data, os.SEEK_HOLE)
            if data % 4096 or (hole - data) % 4096:
                # Align down/up with actual data (mkfs should already be aligned).
                data -= data % 4096
                hole = min(size, ((hole + 4095) // 4096) * 4096)
            if hole > data:
                extents.append((data // 4096, (hole - data) // 4096))
            pos = max(hole, data + 4096)
    finally:
        os.close(fd)
    return extents


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass


def start_http_server(root: Path, port: int):
    handler = lambda *a, **kw: QuietHandler(*a, directory=str(root), **kw)
    srv = http.server.ThreadingHTTPServer(("0.0.0.0", port), handler)
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    return srv


class ExtentServer(threading.Thread):
    def __init__(self, image: Path, extents, port: int):
        super().__init__(daemon=True)
        self.image = image
        self.extents = extents
        self.port = port
        self.error = None
        self.done = 0

    def run(self):
        srv = socket.socket()
        srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        srv.bind(("0.0.0.0", self.port))
        srv.listen(1)
        try:
            with self.image.open("rb") as f:
                for start_sec, count_sec in self.extents:
                    conn, _ = srv.accept()
                    try:
                        f.seek(start_sec * 4096)
                        left = count_sec * 4096
                        while left:
                            data = f.read(min(left, 1024 * 1024))
                            if not data:
                                raise RuntimeError("unexpected EOF in rootfs image")
                            conn.sendall(data)
                            left -= len(data)
                    finally:
                        conn.close()
                    self.done += count_sec * 4096
                    if self.done % (64 * 1024 * 1024) < 1024 * 1024:
                        log(f"rootfs transferred {self.done // (1024*1024)} MiB")
        except Exception as e:  # noqa: BLE001
            self.error = e
        finally:
            srv.close()



def remote_downloader(sh: "TelnetShell") -> str:
    """Return a shell command prefix usable in busybox initramfs AND Debian."""
    rc, out = sh.run(
        "if [ -x /yupei/bin/busybox ]; then echo BB:/yupei/bin/busybox; "
        "elif command -v busybox >/dev/null 2>&1; then echo BB:$(command -v busybox); "
        "elif command -v wget >/dev/null 2>&1; then echo WGET; "
        "elif command -v curl >/dev/null 2>&1; then echo CURL; "
        "elif command -v python3 >/dev/null 2>&1; then echo PY; "
        "else echo NONE; fi", timeout=20)
    m = re.search(r"(BB:\S+|WGET|CURL|PY|NONE)", out)
    return m.group(1) if m else "NONE"


def dl_command(tool: str, url: str, dest: str) -> str:
    if tool == "WGET":
        return f"wget -q -O {dest} {url}"
    if tool == "CURL":
        return f"curl -fsSL -o {dest} {url}"
    if tool == "PY":
        return ("python3 -c 'import sys,urllib.request; "
                "open(sys.argv[2],\"wb\").write(urllib.request.urlopen(sys.argv[1]).read())' "
                f"{url} {dest}")
    if tool.startswith("BB:"):
        return f"{tool[3:]} wget -q -O {dest} {url}"
    die("tablet has no usable downloader (wget/curl/busybox/python3)")


class TelnetShell:
    """Small command runner for the tablet's busybox/root telnet shell."""

    def __init__(self, host="172.16.42.1", port=23):
        self.sock = socket.create_connection((host, port), timeout=10)
        self.sock.settimeout(10)
        self.buf = b""
        self.seq = 0
        self._drain_until_prompt(20)

    def close(self):
        try:
            self.sock.close()
        except Exception:
            pass

    @staticmethod
    def _strip_iac(data: bytes) -> bytes:
        out = bytearray()
        i = 0
        while i < len(data):
            if data[i] == 255 and i + 1 < len(data):
                if data[i + 1] == 255:
                    out.append(255)
                    i += 2
                    continue
                cmd = data[i + 1]
                if cmd in (251, 252, 253, 254) and i + 2 < len(data):
                    i += 3
                    continue
                i += 2
                continue
            out.append(data[i])
            i += 1
        return bytes(out)

    def _read_until(self, needles, timeout):
        end = time.time() + timeout
        while time.time() < end:
            for n in needles:
                if n in self.buf:
                    return n
            try:
                chunk = self.sock.recv(65536)
            except socket.timeout:
                continue
            if not chunk:
                break
            self.buf += self._strip_iac(chunk)
        return None

    def _drain_until_prompt(self, timeout=15):
        self._read_until([b"# ", b"$ "], timeout)
        self.buf = b""

    def run(self, cmd: str, timeout=300, quiet=False):
        self.seq += 1
        marker = f"__YUPEI_DONE_{self.seq}_{os.getpid()}__"
        full = f"{cmd}; echo {marker}=$?\n"
        self.sock.sendall(full.encode())
        end = time.time() + timeout
        # The terminal echoes the command line containing the literal
        # "marker=$?"; wait for the executed result "marker=<digits>".
        pat = re.compile(re.escape(marker.encode()) + rb"=(-?[0-9]+)")
        while time.time() < end:
            m = pat.search(self.buf)
            if m:
                out = self.buf[:m.start()]
                line_end = self.buf.find(b"\n", m.end())
                if line_end == -1:
                    line_end = m.end()
                self.buf = self.buf[line_end + 1:]
                text = out.decode(errors="replace").replace("\r", "")
                text = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", text)
                # Drop echoed command line if present in output.
                text = text.replace(cmd + "; echo " + marker + "=$?\n", "")
                rc = int(m.group(1))
                return rc, text
            try:
                chunk = self.sock.recv(65536)
            except socket.timeout:
                continue
            if not chunk:
                break
            self.buf += self._strip_iac(chunk)
        raise TimeoutError(f"telnet command timed out: {cmd}")

    def send_raw(self, cmd: str):
        self.sock.sendall(cmd.encode())

    def reboot(self, cmd: str = "sync; reboot"):
        self.sock.sendall((cmd + "\n").encode())
        # Keep the socket open briefly: closing immediately sends SIGHUP to the
        # foreground shell command before commands like 'yupei-boot android'
        # can finish writing GPT/UFS metadata and call reboot(2).
        time.sleep(4)
        self.close()


def wait_telnet(timeout=90, expect_debian=False):
    end = time.time() + timeout
    last = None
    while time.time() < end:
        try:
            sh = TelnetShell()
            rc, out = sh.run("cat /proc/1/comm 2>/dev/null; head -n1 /etc/yupei-profile 2>/dev/null", timeout=10)
            if rc == 0:
                if expect_debian:
                    if "systemd" in out and "profile=" in out:
                        return sh
                else:
                    if "READY" in out or out.strip():
                        return sh
            sh.close()
        except Exception as e:  # noqa: BLE001
            last = e
        time.sleep(1)
    die(f"timed out waiting for USB NCM telnet shell 172.16.42.1:23 ({last})")


def find_usb_ncm_iface(before: set[str]) -> str | None:
    for name in sorted(os.listdir("/sys/class/net")):
        if name == "lo":
            continue
        base = Path("/sys/class/net") / name
        dev = (base / "device").resolve()
        ids = []
        for up in (dev, dev.parent):
            for fn in ("idVendor", "idProduct"):
                try:
                    ids.append((up / fn).read_text().strip().lower())
                except Exception:
                    pass
        if "18d1" in ids and "d003" in ids:
            return name
        if name not in before:
            drv = (base / "device/driver").resolve().name if (base / "device/driver").exists() else ""
            if "cdc_ncm" in drv or "rndis" in drv or name.startswith("usb"):
                return name
    return None


def configure_usb_network(before_ifaces: set[str], timeout=60):
    end = time.time() + timeout
    iface = None
    while time.time() < end:
        iface = find_usb_ncm_iface(before_ifaces)
        if iface:
            break
        time.sleep(1)
    if not iface:
        die("could not find the tablet USB NCM network interface on the host")
    log(f"configuring host USB NCM interface {iface} -> 172.16.42.2/24")
    run(["ip", "link", "set", iface, "up"])
    run(["ip", "addr", "replace", "172.16.42.2/24", "dev", iface])
    return iface


def net_ifaces():
    return set(os.listdir("/sys/class/net"))


def interactive_settings(plan_ctx, args):
    mode = args.mode
    android_gib = args.android_gib
    linux_gib = args.linux_gib
    primary, secondary, ph, sh, userdata, last_usable = plan_ctx
    region_sectors = last_usable - userdata["first"] + 1
    region_gib = region_sectors / gpt_layout.GIB_SECTORS
    if mode is None:
        if not sys.stdin.isatty() and args.non_interactive:
            die("--mode is required in non-interactive mode")
        ans = input("¿Quieres dual boot Android + YupeiLinux? [s/N]: ").strip().lower()
        mode = "dual" if ans in ("s", "si", "sí", "y", "yes") else "linux-only"
    if mode == "dual":
        if android_gib is None:
            if sys.stdin.isatty():
                raw = input("Espacio para Android en GiB [40]: ").strip() or "40"
                android_gib = float(raw)
            else:
                android_gib = 40.0
        if android_gib <= 0:
            die("Android size must be positive")
        user_end = userdata["first"] + int(android_gib * gpt_layout.GIB_SECTORS) - 1
        linux_start = gpt_layout.align_up(user_end + 1, gpt_layout.GAP_SECTORS) + gpt_layout.GAP_SECTORS
        max_linux = (last_usable - linux_start + 1) / gpt_layout.GIB_SECTORS
        if linux_gib is None:
            if sys.stdin.isatty():
                raw = input(f"Espacio para Linux en GiB [{max_linux:.2f}]: ").strip()
                linux_gib = float(raw) if raw else None
        if linux_gib is not None and linux_gib > max_linux + 1e-6:
            die(f"Linux {linux_gib} GiB exceeds available {max_linux:.2f} GiB")
    else:
        if sys.stdin.isatty() and linux_gib is None:
            raw = input(f"Solo Linux: espacio en GiB [{region_gib:.2f}, todo por defecto]: ").strip()
            if raw:
                linux_gib = float(raw)
    return mode, android_gib, linux_gib


def hex_size(n: int) -> str:
    return f"0x{n:x}"



def default_release_url() -> str | None:
    if os.environ.get("YUPEI_RELEASE_URL"):
        return os.environ["YUPEI_RELEASE_URL"].rstrip("/")
    try:
        p = subprocess.run(["git", "-C", str(REPO), "remote", "get-url", "origin"],
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        url = p.stdout.strip()
        m = re.search(r"github\.com[:/]([^/]+)/([^/]+?)(?:\.git)?$", url)
        if m:
            return f"https://github.com/{m.group(1)}/{m.group(2)}/releases/latest/download"
    except Exception:
        pass
    return None


def download_file(url: str, dest: Path, expected_sha: str):
    dest.parent.mkdir(parents=True, exist_ok=True)
    part = dest.with_suffix(dest.suffix + ".part")
    log(f"downloading {url}")
    req = urllib.request.Request(url, headers={"User-Agent": "yupei-installer/1.0"})
    got = 0
    last = 0
    try:
        with urllib.request.urlopen(req, timeout=60) as resp, part.open("wb") as f:
            total = int(resp.headers.get("Content-Length") or 0)
            while True:
                chunk = resp.read(1024 * 1024)
                if not chunk:
                    break
                f.write(chunk)
                got += len(chunk)
                if got - last >= 64 * 1024 * 1024:
                    last = got
                    pct = f" / {total//(1024*1024)} MiB" if total else ""
                    log(f"  downloaded {got//(1024*1024)} MiB{pct}")
    except Exception as e:  # noqa: BLE001
        part.unlink(missing_ok=True)
        die(f"download failed: {url}: {e}")
    digest = sha256_file(part)
    if digest != expected_sha:
        part.unlink(missing_ok=True)
        die(f"downloaded asset SHA-256 mismatch for {dest.name}: "
            f"got {digest}, expected {expected_sha}")
    part.replace(dest)
    log(f"downloaded and verified {dest.name} ({got} bytes)")
    return dest


def ensure_asset(path_arg: Path, asset_name: str, expected_sha: str,
                 release_url: str | None, destdir: Path) -> Path:
    if path_arg.is_file():
        check_sha(path_arg, expected_sha)
        return path_arg
    if release_url:
        dest = destdir / asset_name
        if dest.is_file():
            check_sha(dest, expected_sha)
            return dest
        return download_file(f"{release_url.rstrip('/')}/{asset_name}", dest, expected_sha)
    die(f"missing {path_arg} and no --release-url/YUPEI_RELEASE_URL configured. "
        f"Download {asset_name} (SHA-256 {expected_sha}) from the GitHub release "
        f"and pass the local path, or use --release-url URL.")


def verify_rom_dir(rom: Path):
    for name, sha in ROM_SHAS.items():
        f = rom / name
        if not f.is_file():
            die(f"ROM image missing: {f}")
        check_sha(f, sha)
    log(f"ROM images verified: {rom}")


def extract_rom_archive(archive: Path, dest: Path):
    dest.mkdir(parents=True, exist_ok=True)
    log(f"extracting ROM images from {archive} ...")
    with tarfile.open(archive, "r:*") as tf:
        for m in tf.getmembers():
            base = Path(m.name).name
            if m.isfile() and base in ROM_SHAS:
                target = dest / base
                with tf.extractfile(m) as src, target.open("wb") as out:
                    shutil.copyfileobj(src, out)
    verify_rom_dir(dest)


def resolve_rom(args, release_url: str | None, destdir: Path) -> Path:
    if args.rom:
        if args.rom.is_dir():
            verify_rom_dir(args.rom)
            return args.rom
        if args.rom.is_file():
            ext = destdir / "rom-extracted"
            if not all((ext / n).is_file() for n in ROM_SHAS):
                extract_rom_archive(args.rom, ext)
            else:
                verify_rom_dir(ext)
            return ext
        die(f"--rom path not found: {args.rom}")
    for c in DEFAULT_ROM_CANDIDATES:
        if (c / "vendor_boot.img").is_file():
            verify_rom_dir(c)
            return c
    # Try a release ROM archive.
    if release_url:
        archive = destdir / ROM_ASSET_NAME
        if not archive.is_file():
            download_file(f"{release_url.rstrip('/')}/{ROM_ASSET_NAME}", archive, ROM_ASSET_SHA)
        else:
            check_sha(archive, ROM_ASSET_SHA)
        ext = destdir / "rom-extracted"
        if not all((ext / n).is_file() for n in ROM_SHAS):
            extract_rom_archive(archive, ext)
        else:
            verify_rom_dir(ext)
        return ext
    die("Xiaomi ROM images not found. Pass --rom DIR (or .tar.gz), or provide "
        "--release-url so the installer can download the pinned slot-A ROM asset.")


def resolve_install_assets(args, release_url: str | None, workdir: Path):
    destdir = workdir / "downloads"
    rootfs = ensure_asset(args.rootfs, DEFAULT_ROOTFS.name, ROOTFS_SHA, release_url, destdir)
    boot_a = ensure_asset(args.boot_image, DEFAULT_SLOT_A_BOOT.name, SLOT_A_BOOT_SHA,
                          release_url, destdir)
    boot_temp = ensure_asset(args.temp_boot_image, DEFAULT_TEMP_BOOT.name, TEMP_BOOT_SHA,
                             release_url, destdir)
    rom = resolve_rom(args, release_url, destdir)
    return rootfs, boot_a, boot_temp, rom


def main():
    ap = argparse.ArgumentParser(
        description="YupeiLinux automated installer (detect unlock, dual/Linux-only, repartition and install)")
    ap.add_argument("--apply", action="store_true", help="actually write to the device (default: dry-run)")
    ap.add_argument("--dry-run", action="store_true", help="plan only (default)")
    ap.add_argument("--mode", choices=("dual", "linux-only"))
    ap.add_argument("--android-gib", type=float)
    ap.add_argument("--linux-gib", type=float)
    ap.add_argument("--serial")
    ap.add_argument("--gpt-dir", type=Path, help="use saved GPT edge dumps instead of reading via adb root")
    ap.add_argument("--backup-dir", type=Path)
    ap.add_argument("--work-dir", type=Path)
    ap.add_argument("--rom", type=Path, help="extracted Xiaomi ROM images/ directory (or required-images .tar.gz)")
    ap.add_argument("--release-url", help="base URL with release assets (defaults to YUPEI_RELEASE_URL or "
                                         "the GitHub origin releases/latest/download)")
    ap.add_argument("--download-only", action="store_true",
                    help="download and verify required assets, then exit without touching a device")
    ap.add_argument("--rootfs", type=Path, default=DEFAULT_ROOTFS)
    ap.add_argument("--boot-image", type=Path, default=DEFAULT_SLOT_A_BOOT)
    ap.add_argument("--temp-boot-image", type=Path, default=DEFAULT_TEMP_BOOT)
    ap.add_argument("--yupei-boot", type=Path, default=DEFAULT_YUPEI_BOOT)
    ap.add_argument("--confirm", help="must be INSTALAR to proceed with --apply in non-interactive mode")
    ap.add_argument("--preserve-linux", action="store_true",
                    help="keep the existing yupeilinux ext4 filesystem/data; only allowed when the new GPT layout keeps its exact start/end LBAs")
    ap.add_argument("--non-interactive", action="store_true")
    args = ap.parse_args()
    apply = args.apply and not args.dry_run
    if apply and os.geteuid() != 0:
        die("--apply must run as root (for GPT/rootfs writing, USB NCM setup, loop mounts)")

    stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    workdir = args.work_dir or Path.cwd() / f"yupei-install-work-{stamp}"
    workdir.mkdir(parents=True, exist_ok=True)
    log(f"work directory: {workdir}")
    release_url = args.release_url.rstrip("/") if args.release_url else default_release_url()
    if release_url:
        log(f"release asset URL: {release_url}")
    if args.download_only:
        rootfs, boot_a, boot_temp, rom = resolve_install_assets(args, release_url, workdir)
        log("download-only complete; assets verified:")
        for p in (rootfs, boot_a, boot_temp):
            log(f"  {p}")
        log(f"  ROM images: {rom}")
        return

    dev = Device(args.serial)
    if args.gpt_dir:
        # Offline planning mode (and apply-from-saved-GPT still needs a device later).
        if not args.gpt_dir.is_dir():
            die(f"GPT dir not found: {args.gpt_dir}")
        if apply:
            dev.detect(need_root=True)
    else:
        if apply:
            dev.detect(need_root=True)
        else:
            # Dry-run still detects device state if connected; otherwise plan from adb root.
            dev.detect(need_root=False)
        if dev.mode == "adb" and dev.has_root() and args.gpt_dir is None:
            read_gpt_edges_from_adb(dev, workdir / "gpt-current")
            gpt_dir = workdir / "gpt-current"
        else:
            gpt_dir = None

    if args.gpt_dir:
        gpt_dir = args.gpt_dir
    elif 'gpt_dir' not in locals() or gpt_dir is None:
        # Device in fastboot or adb without root: try supplied GPT dir or abort clearly.
        die("to compute the GPT layout I need root adb access (su) to read /dev/block/sda, "
            "or --gpt-dir with saved sda-primary-1MiB.bin / sda-secondary-1MiB.bin")
    else:
        gpt_dir = Path(gpt_dir)

    primary = (gpt_dir / "sda-primary-1MiB.bin").read_bytes()
    secondary = (gpt_dir / "sda-secondary-1MiB.bin").read_bytes()
    ph, ptable, _ = gpt_layout.parse_edge(primary, False)
    sh, _, _ = gpt_layout.parse_edge(secondary, True)
    userdata = gpt_layout.find_entry(ptable, "userdata")
    if userdata is None:
        die("current GPT has no userdata partition")
    existing_linux = gpt_layout.find_entry(ptable, "yupeilinux")
    last_usable = ph["last"]
    plan_ctx = (primary, secondary, ph, sh, userdata, last_usable)
    mode, android_gib, linux_gib = interactive_settings(plan_ctx, args)
    try:
        plan = gpt_layout.build_plan(primary, secondary, mode, android_gib, linux_gib)
        gpt_layout.validate_plan(plan)
    except Exception as e:  # noqa: BLE001
        die(f"invalid layout: {e}")
    meta = gpt_layout.write_plan(plan, workdir / "gpt-plan")
    log(f"mode={mode}")
    if meta["layout"]["userdata"]:
        ud = meta["layout"]["userdata"]
        log(f"Android userdata: {ud['bytes']/1024**3:.2f} GiB "
            f"(LBA {ud['first']}..{ud['last']})")
    yl = meta["layout"]["yupeilinux"]
    log(f"YupeiLinux ext4: {yl['bytes']/1024**3:.2f} GiB "
        f"(LBA {yl['first']}..{yl['last']}), GPT/ext4 UUID {yl['uuid']}")
    for w in meta["warnings"]:
        log(f"WARNING: {w}")
    if meta["source"]["table_resynced"]:
        log("WARNING: primary/secondary GPT entry tables differed; both will be synchronized")
    rootfs_size = yl["bytes"]
    preserve_linux = bool(args.preserve_linux)
    if preserve_linux:
        if existing_linux is None:
            die("--preserve-linux requested but current GPT has no yupeilinux partition")
        if existing_linux["first"] != yl["first"] or existing_linux["last"] != yl["last"]:
            die(f"--preserve-linux requires identical yupeilinux geometry; current "
                f"LBA {existing_linux['first']}..{existing_linux['last']}, planned "
                f"LBA {yl['first']}..{yl['last']}. Choose sizes that preserve the existing "
                f"Linux partition or omit --preserve-linux to recreate it.")
        log(f"PRESERVE LINUX: existing ext4 partition LBA {existing_linux['first']}..{existing_linux['last']} "
            f"({(existing_linux['last']-existing_linux['first']+1)*4096/1024**3:.2f} GiB) will be kept untouched")
    if mode == "dual":
        log("NOTICE: dual boot recreates Android userdata from scratch; Android data will be erased.")
    else:
        log("NOTICE: Linux-only removes Android userdata from GPT; Android will not boot.")
    if not apply:
        log("DRY-RUN OK: no writes performed. Re-run with --apply to install.")
        return

    # ---- APPLY ----
    if args.confirm:
        if args.confirm != "INSTALAR":
            die("--confirm token must be INSTALAR")
    elif not sys.stdin.isatty():
        die("--apply in non-interactive mode needs --confirm INSTALAR")
    else:
        token = input("Escribe INSTALAR para borrar/reparticionar e instalar YupeiLinux: ").strip()
        if token != "INSTALAR":
            die("cancelled")

    # Validate/download required artifacts before any write.
    if preserve_linux:
        destdir = workdir / "downloads"
        rootfs_tar = None
        boot_slot_a = ensure_asset(args.boot_image, DEFAULT_SLOT_A_BOOT.name, SLOT_A_BOOT_SHA,
                                   release_url, destdir)
        boot_temp = ensure_asset(args.temp_boot_image, DEFAULT_TEMP_BOOT.name, TEMP_BOOT_SHA,
                                 release_url, destdir)
        rom = resolve_rom(args, release_url, destdir)
    else:
        rootfs_tar, boot_slot_a, boot_temp, rom = resolve_install_assets(args, release_url, workdir)
    if not args.yupei_boot.is_file():
        die(f"missing yupei-boot binary: {args.yupei_boot}")
    for tool in ("adb", "fastboot", "tar", "mkfs.ext4", "e2fsck", "ip"):
        if shutil.which(tool) is None:
            die(f"host tool missing: {tool}")

    if dev.mode != "adb" or not dev.has_root():
        die("apply requires the tablet booted in Android with root adb (su) for backups")
    if dev.mode == "fastboot" and dev.getvar("current-slot") not in ("b", ""):
        log("WARNING: current slot is not b; installer still writes slot A only")

    # Backups
    backup_dir = args.backup_dir or (REPO / "backups" / f"yupei-install-{stamp}")
    if backup_dir.exists() and any(backup_dir.iterdir()):
        die(f"backup directory already exists and is not empty: {backup_dir}")
    backup_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(gpt_dir / "sda-primary-1MiB.bin", backup_dir / "sda-primary-1MiB.bin")
    shutil.copy2(gpt_dir / "sda-secondary-1MiB.bin", backup_dir / "sda-secondary-1MiB.bin")
    shutil.copy2(workdir / "gpt-plan/PLAN.json", backup_dir / "PLAN.json")
    backup_critical(dev, backup_dir / "critical")
    log(f"backups complete: {backup_dir}")

    # Build rootfs image on host (unless preserving the existing Linux ext4)
    rootfs_image = None
    extents = []
    if not preserve_linux:
        rootfs_image = workdir / "rootfs-yupeilinux.img"
        build_rootfs_image(rootfs_tar, rootfs_image, rootfs_size)
        extents = sparse_extents(rootfs_image)
        log(f"rootfs sparse extents: {len(extents)}, data bytes: "
            f"{sum(c for _, c in extents) * 4096 // (1024 * 1024)} MiB")
    else:
        log("skipping rootfs image build and write (preserving existing yupeilinux)")

    # Prepare HTTP dir for tablet downloads
    http_dir = workdir / "http"
    http_dir.mkdir(parents=True, exist_ok=True)
    for name in ("primary-header-and-array.bin", "secondary-array.bin", "secondary-header.bin"):
        shutil.copy2(workdir / "gpt-plan" / name, http_dir / name)
    (http_dir / "rootfs-extents.txt").write_text(
        "".join(f"{off} {cnt}\n" for off, cnt in extents))
    (http_dir / "write-rootfs.sh").write_text(
        "#!/bin/sh\nset -e\n"
        "if [ -x /yupei/bin/busybox ]; then BB=/yupei/bin/busybox; "
        "elif command -v busybox >/dev/null 2>&1; then BB=$(command -v busybox); "
        "else BB=''; fi\n"
        "if [ -n \"$BB\" ]; then NC=\"$BB nc\"; DD=\"$BB dd\"; else NC='nc'; DD='dd'; fi\n"
        "n=0\n"
        "while read off cnt; do\n"
        f"  $NC 172.16.42.2 {EXTENT_PORT} | "
        "$DD of=/dev/sda35 bs=4096 seek=$off count=$cnt conv=notrunc 2>/dev/null\n"
        "  n=$((n+1))\n"
        "  echo EXTENT $n\n"
        "done < /tmp/rootfs-extents.txt\n"
        "sync\n"
        "echo ROOTFS_WRITE_DONE\n")
    (http_dir / "install-boot.sh").write_text(
        "#!/bin/sh\nset -eu\n"
        "dl() {\n"
        "  if command -v wget >/dev/null 2>&1; then wget -q -O \"$2\" \"$1\";\n"
        "  elif command -v curl >/dev/null 2>&1; then curl -fsSL -o \"$2\" \"$1\";\n"
        "  elif command -v busybox >/dev/null 2>&1; then busybox wget -q -O \"$2\" \"$1\";\n"
        "  else python3 -c 'import sys,urllib.request; open(sys.argv[2],\"wb\").write(urllib.request.urlopen(sys.argv[1]).read())' \"$1\" \"$2\"; fi\n"
        "}\n"
        "dl http://172.16.42.2:8767/yupei-boot /usr/local/sbin/yupei-boot\n"
        "chmod 0755 /usr/local/sbin/yupei-boot\n"
        "ln -sfn ../sbin/yupei-boot /usr/local/bin/yupei-boot\n"
        "dl http://172.16.42.2:8767/yupei-boot-mark-successful.service "
        "/etc/systemd/system/yupei-boot-mark-successful.service\n"
        "systemctl daemon-reload\n"
        "systemctl enable yupei-boot-mark-successful.service\n"
        "echo BOOT_INSTALLED\n")
    shutil.copy2(args.yupei_boot, http_dir / "yupei-boot")
    shutil.copy2(
        REPO / "phases/phase8.7/integration/debian/yupei-boot-mark-successful.service",
        http_dir / "yupei-boot-mark-successful.service")
    http_srv = start_http_server(http_dir, HTTP_PORT)

    before_ifaces = net_ifaces()

    # Flash slot A boot chain (Android B stays untouched)
    dev.reboot_bootloader()
    log("flashing slot A boot chain (slot B/Android data untouched)")
    flashes = [
        ("boot_a", boot_slot_a),
        ("vendor_boot_a", rom / "vendor_boot.img"),
        ("init_boot_a", rom / "init_boot.img"),
        ("dtbo_a", rom / "dtbo.img"),
        ("vbmeta_a", rom / "vbmeta.img"),
        ("vbmeta_system_a", rom / "vbmeta_system.img"),
        ("recovery_a", rom / "recovery.img"),
    ]
    for part, image in flashes:
        dev.fastboot("flash", part, str(image))

    # Boot temporary Debian recovery shell and write GPT + rootfs
    log("booting temporary YupeiLinux image (recovery shell, or existing Debian if preserved)")
    dev.fastboot("boot", str(boot_temp))
    configure_usb_network(before_ifaces)
    sh = wait_telnet(120, expect_debian=preserve_linux)
    dl = remote_downloader(sh)
    log(f"tablet root shell connected (downloader: {dl}); writing GPT...")
    writes = meta["writes"]
    cmds = [
        dl_command(dl, "http://172.16.42.2:8767/primary-header-and-array.bin", "/tmp/gpt-primary.bin"),
        dl_command(dl, "http://172.16.42.2:8767/secondary-array.bin", "/tmp/gpt-secarray.bin"),
        dl_command(dl, "http://172.16.42.2:8767/secondary-header.bin", "/tmp/gpt-sechdr.bin"),
        "dd if=/tmp/gpt-primary.bin of=/dev/sda bs=4096 seek=1 conv=notrunc",
        f"dd if=/tmp/gpt-secarray.bin of=/dev/sda bs=4096 "
        f"seek={writes['secondary_array']['lba']} conv=notrunc",
        f"dd if=/tmp/gpt-sechdr.bin of=/dev/sda bs=4096 "
        f"seek={writes['secondary_header']['lba']} conv=notrunc",
        "sync",
        "blockdev --rereadpt /dev/sda || partprobe /dev/sda || true",
        "mdev -s 2>/dev/null || true",
        "cat /sys/class/block/sda35/size",
    ]
    gpt_ok = False
    for i, c in enumerate(cmds):
        rc, out = sh.run(c, timeout=60)
        if rc != 0:
            if c.startswith("wget") or c.startswith("dd if=/tmp"):
                die(f"remote GPT command failed ({rc}): {c}\n{out}")
        if c == "cat /sys/class/block/sda35/size":
            try:
                got512 = int(re.findall(r"\d+", out)[-1])
                exp512 = yl["bytes"] // 512
                log(f"sda35 size: {got512*512} bytes (expected {yl['bytes']})")
                if got512 != exp512:
                    die("new yupeilinux partition size mismatch after GPT write")
                gpt_ok = True
            except ValueError:
                pass
    if not gpt_ok:
        # One retry of partition rescan after a short wait.
        for c in ("sleep 1", "blockdev --rereadpt /dev/sda || partprobe /dev/sda || true",
                  "mdev -s 2>/dev/null || true", "cat /sys/class/block/sda35/size"):
            rc, out = sh.run(c, timeout=60)
        try:
            got512 = int(re.findall(r"\d+", out)[-1])
            if got512 != yl["bytes"] // 512:
                die("new yupeilinux partition disappeared or wrong size; aborting before rootfs write")
            gpt_ok = True
        except ValueError:
            die("new partition /dev/sda35 did not appear after GPT write; aborting (GPT was written; "
                "recovery image can be rebooted to retry)")
    log("GPT written and /dev/sda35 visible")
    if not preserve_linux:
        log("writing rootfs extents into /dev/sda35...")
        ext_srv = ExtentServer(rootfs_image, extents, EXTENT_PORT)
        ext_srv.start()
        time.sleep(0.5)
        for c in (
            dl_command(dl, "http://172.16.42.2:8767/rootfs-extents.txt", "/tmp/rootfs-extents.txt"),
            dl_command(dl, "http://172.16.42.2:8767/write-rootfs.sh", "/tmp/write-rootfs.sh"),
            "chmod +x /tmp/write-rootfs.sh",
        ):
            rc, out = sh.run(c, timeout=30)
            if rc != 0:
                die(f"failed to upload rootfs helper: {out}")
        rc, out = sh.run("sh /tmp/write-rootfs.sh", timeout=6 * 3600)
        if rc != 0 or "ROOTFS_WRITE_DONE" not in out:
            die(f"rootfs write failed (rc={rc}): {out[-1000:]}")
        if ext_srv.error:
            die(f"extent server error: {ext_srv.error}")
        ext_srv.join(timeout=10)
        rc, out = sh.run("dd if=/dev/sda35 bs=4096 count=1 2>/dev/null | od -An -tx1 -j1080 -N2", timeout=30)
        if "53 ef" not in out.lower():
            die(f"ext4 superblock magic not found after rootfs write: {out!r}")
        log("rootfs written and ext4 superblock verified")
    else:
        rc, out = sh.run("dd if=/dev/sda35 bs=4096 count=1 2>/dev/null | od -An -tx1 -j1080 -N2", timeout=30)
        if "53 ef" not in out.lower():
            die(f"ext4 superblock magic not found on preserved partition: {out!r}")
        log("existing ext4 filesystem on /dev/sda35 preserved and verified")

    # Reboot to fastboot; format userdata only in dual mode and clear BCB.
    rc_yb, out_yb = sh.run("command -v yupei-boot >/dev/null 2>&1 && echo YES || echo NO", timeout=15)
    have_yupei_boot = "YES" in out_yb
    if mode == "dual" and have_yupei_boot:
        log("switching to Android slot B via yupei-boot to reach fastboot reliably")
        sh.reboot("yupei-boot android")
        sh.close()
        wait_adb(dev.serial, 150)
        log("Android is up; rebooting to bootloader")
        dev.adb("reboot", "bootloader", capture=True)
        wait_fastboot(dev.serial, 120)
    else:
        # Fallback for fresh installs without a Debian yupei-boot yet.
        sh.reboot("sync; reboot")
        sh.close()
        time.sleep(5)
        end = time.time() + 120
        while time.time() < end:
            if dev.in_fastboot():
                break
            if dev.in_adb():
                log("device booted Android; rebooting to bootloader")
                dev.adb("reboot", "bootloader", capture=True)
                wait_fastboot(dev.serial, 120)
                break
            time.sleep(2)
        else:
            die("could not reach fastboot after reboot")
    if dev.getvar("unlocked") != "yes":
        die("device left fastboot or is locked unexpectedly")

    log("clearing BCB / restoring stock misc")
    dev.fastboot("flash", "misc", str(rom / "misc.img"))
    if mode == "dual":
        ud = meta["layout"]["userdata"]
        log(f"recreating Android userdata ({ud['bytes']} bytes, casefold+projid)")
        dev.fastboot("erase", "metadata")
        dev.fastboot("flash", "metadata", str(rom / "metadata.img"))
        fastboot_path = shutil.which("fastboot")
        if fastboot_path and not (Path(fastboot_path).resolve().parent / "make_f2fs").exists():
            log("WARNING: make_f2fs not found beside fastboot; format may fail")
        dev.fastboot("--fs-options=casefold,projid",
                     f"format:f2fs:{hex_size(ud['bytes'])}", "userdata")
        dev.fastboot("flash", "misc", str(rom / "misc.img"))
    log("slot A boot chain ready; booting new YupeiLinux temporarily")

    before_ifaces = net_ifaces()
    dev.fastboot("boot", str(boot_temp))
    # Network interface may be the same or reappear.
    try:
        configure_usb_network(before_ifaces, timeout=30)
    except SystemExit:
        configure_usb_network(set(), timeout=30)
    sh = wait_telnet(120, expect_debian=True)
    log("new Debian booted; installing yupei-boot and selecting slot A permanently")
    dl2 = remote_downloader(sh)
    sh.run(dl_command(dl2, "http://172.16.42.2:8767/install-boot.sh", "/tmp/install-boot.sh"), timeout=30)
    rc, out = sh.run("sh /tmp/install-boot.sh", timeout=120)
    if rc != 0 or "BOOT_INSTALLED" not in out:
        die(f"yupei-boot installation failed: {out[-1000:]}")
    rc, out = sh.run("/usr/local/sbin/yupei-boot doctor", timeout=60)
    log(out[-2000:])
    rc, out = sh.run("/usr/local/sbin/yupei-boot default linux", timeout=60)
    if rc != 0:
        die(f"yupei-boot default linux failed: {out}")
    log(out.strip())
    sh.reboot("sync; reboot")
    time.sleep(5)
    sh = wait_telnet(120, expect_debian=True)
    rc, out = sh.run("cat /etc/yupei-profile; uptime; yupei-boot status | head -n 12", timeout=30)
    log(out)
    sh.close()
    http_srv.shutdown()
    log("INSTALL COMPLETE: YupeiLinux is running from slot A.")
    log("Next: on the tablet, clone this repo and run 'sudo ./install-userland.sh install all' "
        "to apply the phase 9.x userspace improvements.")


if __name__ == "__main__":
    main()
