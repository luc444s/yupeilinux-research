# Hardware test errors and fixes — `install.sh` apply, 2026-12-28/29

Chronological record from testing the automated installer on the real Xiaomi
Pad 8 (`yupei`, serial `33449f2c`) booted in Android global
`OS4.0.2.0.XPZMIXM` with Magisk root and unlocked bootloader.

## 0. Environment / invocation issue (no code change)

Running with `sudo ./install.sh ...` lost the user's `PATH`:

```text
FileNotFoundError: [Errno 2] No such file or directory: 'fastboot'
```

`fastboot`/`adb` live in `/home/lucas/.local/bin`. Workaround used for tests:
`sudo env PATH="/home/lucas/.local/bin:$PATH" ./install.sh ...`.
The installer itself expects `adb` and `fastboot` on `PATH`.

## 1. Telnet marker matched echoed command line

Found while reading device state over the USB NCM telnet shell. The shell
echoed the command with `__YUPEI_DONE_N__=$?` before executing it, so the
parser returned early and output raced.

- Fix: wait for `marker=<digits>` and strip ANSI sequences (`68cad4f`).

## 2. Critical partition backup was 95 bytes

```text
[yupei-installer] backup boot_a: 100663296 bytes
[yupei-installer] ERROR: backup size mismatch for boot_a: 95 != 100663296
```

The Popen argv passed `"su -c"` and a shell-quoted `dd ...` as separate
arguments to `adb exec-out`; the quote became part of the command, producing
`/system/bin/sh: dd ...: inaccessible or not found`. Also the resume check
accepted any non-empty existing file.

- Fix: pass `"su -c 'dd ...'"` as one adb argument, validate expected size
  before resuming, delete mismatched partials (`b14225b`).

## 3. Timeout entering fastboot

```text
[yupei-installer] $ adb -s 33449f2c reboot bootloader
[yupei-installer] ERROR: timed out waiting for fastboot device 33449f2c
```

The device *was* in fastboot, but `fastboot devices` prints
`33449f2c\t fastboot` (tab + padding); `startswith(serial + "\tfastboot")`
never matched.

- Fix: parse whitespace tokens (`f5955fd`).

## 4. `fastboot boot --cmdline` did not enter the recovery shell

`fastboot boot --cmdline 'yupei.root=shell' boot-p84-persist-v2.img` returned
OKAY but the tablet booted Android instead of the initramfs/recovery shell;
then host USB NCM interface detection failed:

```text
[yupei-installer] ERROR: could not find the tablet USB NCM network interface on the host
```

- Fix: boot the temporary image with its default cmdline (fresh installs drop
  to the initramfs recovery shell; preserved installs boot the existing Debian),
  and support both environments for downloads/tools (`cd4a09a`).

## 5. Connected to initramfs shell before `switch_root`

After booting the temporary image with `--preserve-linux`, the installer
connected to the initramfs telnet shell (which has `/yupei/bin/busybox`) while
it was still finishing `switch_root` into Debian. GPT blobs were downloaded
into the old tmpfs `/tmp`, then the connection died; `dd` timed out:

```text
Traceback ... TimeoutError: telnet command timed out: dd if=/tmp/gpt-primary.bin of=/dev/sda ...
```

- Fix: when a Debian rootfs is expected, wait for `/proc/1/comm` == `systemd`
  and `/etc/yupei-profile`; detect `wget`/`curl`/`busybox`/`python3` per shell;
  use BusyBox `nc`/`dd` path dynamically (`cc31bd9`).

## 6. False "new partition did not appear" after GPT write

GPT and rootfs-preserve steps actually succeeded, but the `sda35` size parser
assumed the last stdout line was only digits; Debian's telnet prompt/escapes
sometimes wrapped the output, raising `ValueError`:

```text
[yupei-installer] ERROR: new partition /dev/sda35 did not appear after GPT write; aborting
```

Confirmed via shell that `sda35` size was correct:
`204933672960 bytes` (400261080 × 512-byte sectors).

- Fix: extract the last integer from output with a regex (`827975f`).

## 7. Raw `bootonce-bootloader` BCB did not enter fastboot

Writing `bootonce-bootloader` into `misc` and rebooting returned to Debian
with `yupei-boot status` still showing:

```text
BCB (misc): comando pendiente 'bootonce-bootloader'
```

- Fix: for dual boot with an existing `yupei-boot`, run `yupei-boot android`
  to boot Android, then `adb reboot bootloader` to reach fastboot reliably;
  keep a reboot/adb-poll fallback for fresh installs (`0f16d2d`).

## 8. SIGHUP killed `yupei-boot android` over telnet

The installer sent `yupei-boot android\n` and closed the telnet socket
immediately; the shell received SIGHUP before the foreground command completed
GPT/UFS switch + `reboot(2)`, so the tablet stayed in Debian:

```text
[yupei-installer] switching to Android slot B via yupei-boot to reach fastboot reliably
[yupei-installer] ERROR: timed out waiting for adb device 33449f2c
```

- Fix: keep the telnet socket open ~4 seconds after sending the reboot command
  (`7acf165`). Tested manually: Android appeared in adb and the subsequent
  full apply completed.

## Final successful run

After fix `7acf165`, the complete apply finished with:

```text
[yupei-installer] INSTALL COMPLETE: YupeiLinux is running from slot A.
```

Successful log: `apply-success.log`. Final device state: `final-state.txt`
(slot A active, 32 pairs synchronized, UFS boot LUN 1, doctor 0 errors/0
warnings, BCB clean, sda34 = 40 GiB F2FS, sda35 = 190.86 GiB ext4).

Benign warning observed during `fastboot format`:

```text
Warning: userdata size is 800000000, but 0xa00000000 was requested for formatting.
```

The resulting GPT partition is actually 40 GiB (`/sys/class/block/sda34/size`
= 83,886,080 512-byte sectors) and `mkfs.f2fs` reported `format successful`.
