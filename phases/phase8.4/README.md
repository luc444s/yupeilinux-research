# Phase 8.4 — Persistent Debian boot validated

## Implementation

- Kernel source/version unchanged: `6.6.118-4k #20`.
- Modified embedded initramfs `/deb-init` to discover root by PARTUUID
  (`6bc33c29-f46b-4907-a02c-b2f598331a4a`) with `PARTNAME=yupeilinux` fallback,
  mount ext4 with journal, log to `/var/log/yupei-boot.log`, sync and
  `switch_root` to systemd.
- On mount failure it logs diagnostics, writes pstore when available and stays
  in the USB NCM recovery shell instead of rebooting in a loop.
- External ramdisk in boot v4 was ignored by the bootloader (vendor ramdisk is
  passed instead), so the new `/deb-init` was embedded in the kernel image.

## Kernel image detail

The original kernel `Image` SHA-256
`85d9f93b261c3776da4b97512bc4f0733ee2c62ae476a6ba61b2040a4831ad76`
was preserved. The patched copy replaces only the compressed embedded initramfs
block and its length field; kernel code, modules and KMI are unchanged.

- New initramfs gzip: `0cc9d3988052378ebde402cd8969cbfbc14484d54d4c377429c2be76f86d042d`
- Patched kernel `Image-p84`: `c5131bb97a1ec90e6427117552d21864678d00da9bd172909fbe2b8f57e6ba97`
- Boot image `boot-p84-persist-v2.img`: `96526aac64afc2829e69333652fec4f7bf148bf9ae5799d0c5b3e11fda42a47a`

## Device validation (2026-12-19)

Non-destructive `fastboot boot phases/phase8.4/boot/boot-p84-persist-v2.img`:

- `/proc/1/comm` = `systemd`.
- `/` mounted from `/dev/sda35` ext4,
  `rw,noatime,errors=remount-ro`.
- `/etc/yupei-profile` = `phase7.2-charger-fast-v1`.
- Persisted marker `/root/yupei-persist-marker.txt` SHA-256:
  `6044406d3fae1f0c4a576422b15527c0fa1a19594466fc6665239d80205f5429`.
- After reboot + second persistent boot, marker SHA-256 is identical.
- `/var/log/yupei-boot.log` has 2 boot entries.
- systemd reported no failed units; overall state was still `starting` at the
  observation point (desktop/network services take longer to settle).

## Not yet done

- Flash boot image write requires explicit approval per the Phase 8 plan.
- Android `userdata` recreation/restore using exact verified ROM
  `OS4.0.2.0.XPZMIXM` still pending.
- Therefore autonomous operation without host `fastboot boot` is not yet claimed.

## Evidence

- `phases/phase8.4/boot/boot-p84-persist-v2.img`
- `phases/phase8.4/boot/fastboot-boot-p84-v2-20261219.txt`
- `phases/phase8.4/kernel-build/Image-p84`
- `phases/phase8.4/initramfs/`
- `phases/phase8.4/scripts/build-boot-image.py`

## Sesión GNOME como root (solicitada por el usuario, 2026-12-20)

La sesión gráfica de Debian arranca ahora directamente como `root`:

- Drop-in: `/etc/systemd/system/yupei-gnome-shell.service.d/10-root-session.conf`
  (`User=root`, `Group=root`, `HOME=/root`, `USER=root`, `LOGNAME=root`).
- `/usr/local/bin/yupei-gnome-shell` apunta `PULSE_SERVER` a
  `/run/user/1000/pulse/native` y `PULSE_COOKIE` a
  `/home/yupei/.config/pulse/cookie`; PipeWire sigue como servicio del UID 1000.
- `loginctl enable-linger yupei` mantiene PipeWire/audio activos sin sesión
  gráfica de `yupei`.
- Script reproducible: `scripts/setup-debian-root-gnome.sh`.

Validado en vivo y tras ciclo completo Debian → Android → Debian:

- `yupei-gnome-shell.service` activo; `gnome-shell --wayland --mode=user` con
  propietario `root` (UID 0), sesión Wayland `seat0` UID 0.
- `/` sigue en `/dev/sda35`; `/root/.cache` es usado por la sesión root.
- DSI `On`/`enabled`; `systemctl is-system-running = running`; 0 unidades fallidas.
- `/run/user/1000/pulse/native` presente y `user@1000.service` activo.
- No queda ninguna sesión gráfica de `yupei`; el usuario UID 1000 solo conserva
  los servicios de audio/DBus en segundo plano.

Backup para volver a la sesión normal de `yupei` en el dispositivo:
`/root/yupei-session-backup-20261220/`. Rollback manual:
restaurar los tres ficheros desde ese directorio, borrar el drop-in
`10-root-session.conf`, `systemctl daemon-reload` y reiniciar
`yupei-gnome-shell.service`.
