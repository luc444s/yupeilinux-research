# Phase 10.0 — Automated host-side installer (`install.sh`) validated on hardware

**Status: MILESTONE REACHED.** On 2026-12-29 (host logging ~23:01 local,
03:01 UTC) the host-side installer performed a complete, unattended
dual-boot install/repair cycle on the Xiaomi Pad 8 `yupei` (serial
`33449f2c`) from Android.

## What was executed

```bash
sudo ./install.sh \
  --mode dual --android-gib 40 --preserve-linux --apply \
  --confirm INSTALAR \
  --work-dir /mnt/no-tocar/yupei-install-test/work2 \
  --backup-dir /mnt/no-tocar/yupei-install-test/apply-backup
```

The same dry-run was previously executed successfully with the real device
GPT and with saved GPT backups.

## Result

- Device detected over adb, `yupei`, bootloader unlocked (`orange`), XML
  global ROM verified (`yupei_global`, `ro.boot.hwc=GL`,
  `OS4.0.2.0.XPZMIXM`).
- GPT read from the live device, layout checked (`userdata` 40 GiB,
  `yupeilinux` 190.86 GiB), 32 Qualcomm A/B pairs preserved, primary and
  secondary GPT tables synchronized.
- 24 critical partitions backed up first to
  `/mnt/no-tocar/yupei-install-test/apply-backup/critical/`.
- Slot A flashed with `boot-a-p84-avb-v2.img` + stock ROM `vendor_boot_a`,
  `init_boot_a`, `dtbo_a`, `vbmeta_a`, `vbmeta_system_a`, `recovery_a`.
- Temporary boot into the preserved Debian rootfs, GPT written and verified
  (`sda35` = 204,933,672,960 bytes), existing ext4 detected and preserved
  untouched (`--preserve-linux`; no rootfs rebuild or overwrite).
- Returned to Android via `yupei-boot android`, rebooted to fastboot,
  restored stock `misc`/BCB, recreated `userdata` F2FS (`casefold,projid`,
  40 GiB), restored `misc` again.
- Booted Debian temporarily, installed `yupei-boot` + oneshot
  `mark-boot-successful` unit, ran `yupei-boot default linux` (`slot b→a`,
  32 pairs GPT, UFS boot LUN 1), rebooted.
- Final state verified (see `evidence/final-state.txt`):
  - `Debian/YupeiLinux` running from **slot A**, `yupei-boot doctor` =
    **0 errors, 0 warnings**.
  - `boot_a`: YupeiLinux; `boot_b`: Android; BCB clean.
  - `sda34` = 83,886,080 sectors (40 GiB F2FS / Android userdata).
  - `sda35` = 400,261,080 sectors (190.86 GiB ext4 / YupeiLinux).
  - Linux user data intact (`/root`, `/home/yupei` present) because the
    original ext4 was never rewritten; full 8.0 GiB safety backup exists at
    `/mnt/no-tocar/yupei-install-test/linux-rootfs-live-20261229T032104Z.tar.gz`
    (SHA-256 `609bb117dbe265259e68f4091a7d8168efe8ae716442100248f1fb63a79ef021`).

## Milestone scope and limitations

- Validated path: **dual boot + existing Linux filesystem preserved**
  (`--preserve-linux`) with Android booted + Magisk `su` available and a
  previously split GPT.
- Fresh-install (`without --preserve-linux`, rootfs rebuild/write) and
  Linux-only paths use the same code but were not exercised in this hardware
  run; keep treating them as needing their own acceptance test.
- `--preserve-linux` only accepts plans whose `yupeilinux` start/end LBA are
  identical to the current partition (it refuses otherwise).
- Android app/module backups from the empty Android before `userdata`
  recreation: `/mnt/no-tocar/yupei-install-test/android-backup/`
  (`yupei-linux-tile.apk`, `yupei-boot-magisk-module.tar.gz`,
  `yupei-boot-app-data.tar.gz`).

## Errors found during hardware testing and fixes

See [`evidence/install-test-errors.md`](evidence/install-test-errors.md) for
the full chronological list with exact messages and fix commits. Summary:

| # | Symptom | Root cause | Fix commit |
|---|---|---|---|
| 1 | `TelnetShell` mixed command output / markers | matched marker in echoed command line | `68cad4f` |
| 2 | `backup size mismatch: 95 != 100663296` | quoted `su -c` arg passed as separate adb argv | `b14225b` |
| 3 | timeout waiting fastboot after `adb reboot bootloader` | `fastboot devices` line has tab + padding spaces | `f5955fd` |
| 4 | `fastboot boot --cmdline ...` booted Android / no USB NCM interface | cmdline override not accepted for boot | `cd4a09a` |
| 5 | early telnet shell died during `switch_root` | connected to initramfs shell before systemd | `cc31bd9` |
| 6 | `/dev/sda35` "did not appear" after GPT write | sysfs size parse included prompt/ANSI text | `827975f` |
| 7 | reboot after raw `bootonce-bootloader` BCB never reached fastboot | bootloader ignored raw BCB write in this path | `0f16d2d` |
| 8 | `yupei-boot android` over telnet never rebooted to Android | socket closed immediately -> SIGHUP killed foreground command | `7acf165` |

Supporting feature added during testing: `--preserve-linux` (`a51cb13`).
The successful run log is kept verbatim in
[`evidence/apply-success.log`](evidence/apply-success.log).
