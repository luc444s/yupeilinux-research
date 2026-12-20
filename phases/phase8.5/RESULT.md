# Phase 8.5 — Resultado de la restauración de HyperOS

Fecha: 2026-12-20 (UTC). Aprobación explícita recibida antes de escribir.
Ejecutado con `phases/phase8.5/scripts/restore-android-data.sh --apply
--confirm-userdata-wipe=I_APPROVE_WIPE_USERDATA_40G`.

## Hallazgo previo a la escritura

`fastboot getvar partition-size:userdata` individual devolvió `800000000`,
mientras `fastboot getvar all` devolvió el valor correcto
`0xA00000000` (40 GiB). El script se detuvo en seco antes de escribir. Se
corrigió el preflight para leer tamaños desde `getvar all` y se fijó el tamaño
explícito en la operación de formato:

```text
fastboot -s 33449f2c --fs-options=casefold,projid format:f2fs:0xA00000000 userdata
```

El propio fastboot emitió el aviso esperado comparando el valor individual
(`800000000`) con el override, y `make_f2fs` confirmó:
`total sectors = 83886080 (40960 MB)` = 40 GiB exactos.

## Escrituras ejecutadas (solo estas)

| Operación | Resultado |
|---|---|
| `fastboot erase metadata` | OKAY 0.016 s |
| `fastboot flash metadata images/metadata.img` | OKAY, sparse 2.184 KB → 64 MiB |
| `format:f2fs:0xA00000000 userdata` con `--fs-options=casefold,projid` | OKAY, `make_f2fs` 1.16.0, total 83.886.080 sectores (40 GiB), sparse enviado 89 KB |
| `fastboot flash misc images/misc.img` | OKAY, 8 KB en ceros |

Post-verificación fastboot (`getvar all`):

- `partition-size:userdata = 0xA00000000` = 42.949.672.960 bytes.
- `partition-size:metadata = 0x4000000` = 67.108.864 bytes.
- `partition-size:yupeilinux = 0x2FB6FFB000` = 204.933.672.960 bytes.
- `current-slot = b`, `unlocked = yes`, `product = yupei`.

No se ejecutó ninguna escritura sobre GPT, `super`, `boot*`, `init_boot*`,
`vendor_boot*`, `dtbo*`, `vbmeta*`, firmware ni `yupeilinux`.

## Validación de HyperOS

- `ro.product.device=yupei`, modelo `25097RP43G`.
- `ro.build.version.incremental=OS4.0.2.0.XPZMIXM`.
- Fingerprint `Xiaomi/yupei_global/yupei:17/CP2A.260605.016/OS4.0.2.0.XPZMIXM:user/release-keys`.
- `ro.boot.slot_suffix=_b`, `ro.boot.verifiedbootstate=orange`.
- `sys.boot_completed=1`, `dev.bootcomplete=1`.
- `ro.crypto.state=encrypted`, `ro.crypto.type=file`.
- `/metadata` montado F2FS en `/dev/block/sda17`.
- `/data` montado F2FS en `/dev/block/dm-62` con `inlinecrypt`,
  `keydirectory=/metadata/vold/metadata_encryption`, `reserve_root=32768`,
  `resgid=1065`, `quota`/`prjquota` habilitados.
- `stat -f /data`: `fstype=f2fs`, `blocks=10485248` (bloques 4096, total físico
  F2FS 40 GiB), espacio libre inicial ~34 GiB.
- `df -h /data`: tamaño total `40G`, ~`6.0G` usados, ~`34G` disponibles.
  (La capacidad F2FS utilizable es menor que los 40 GiB físicos por reserva,
  overprovisioning y metadatos.)
- `vold`, `zygote64`, `system_server`, `surfaceflinger`, `systemui` activos.
- Focus inicial: `com.android.settings`; `device_provisioned=1`,
  `user_setup_complete=1`.

### Pruebas de persistencia y aplicación

- Archivo de prueba añadido en `/sdcard/Download/phase85-persist.txt`:
  SHA-256 `0863d1830fbb1bfa2b79e6a4a3e4e9deb9fa419fa3e99f376db73315e4b37cc3`.
- `adb install /home/lucas/yupei-backup/Magisk-v31.1.apk`: `Success`
  (`com.topjohnwu.magisk` versionName 31.1).
- Reinicio normal de HyperOS: `sys.boot_completed=1` en 24 s; el archivo
  mantiene exactamente el mismo SHA-256; Magisk sigue instalado; `/data`
  continúa cifrado y montado F2FS. (Magisk app instalada como prueba de
  aplicación; no se ha reconfigurado root en el nuevo userdata.)

## Validación de integridad de Debian y GPT tras restaurar Android

Se arrancó Debian de nuevo con
`fastboot -s 33449f2c boot phases/phase8.4/boot/boot-p84-persist-v2.img`
y se comprobó:

| Comprobación | Resultado |
|---|---|
| `/proc/1/comm` | `systemd` |
| `/` | `/dev/sda35` ext4 `rw,noatime,errors=remount-ro` |
| `systemctl is-system-running` | `running` |
| `yupei-gnome-shell.service` | `active` |
| GPT primaria | SHA-256 `98503799…` (idéntica) |
| Tabla GPT secundaria | SHA-256 `2141fd1e…` (idéntica) |
| Cabecera GPT secundaria | SHA-256 `8a9d60f6…` (idéntica) |
| `sda34 userdata` | start 29.192.192, size 83.886.080 (40 GiB) |
| `sda35 yupeilinux` | start 113.082.368, size 400.261.080 |
| PARTUUID `yupeilinux` | `6bc33c29-f46b-4907-a02c-b2f598331a4a` |
| Marcador persistente Debian | `6044406d…f29` idéntico |
| `/var/log/yupei-boot.log` | 3 entradas; tercera bota correcta |
| Perfil Debian | `phase7.2-charger-fast-v1` |
| Unidades systemd fallidas | 0 |

## Evidencia

`evidence/restore-run-20261220/`:

- `03-fastboot-preflight-readonly.log` — incluye la discrepancia de getvar.
- `05-apply.log` — ejecución completa de escrituras.
- `10-hyperos-validation.txt` — propiedades, F2FS, FBE, montajes.
- `11-hyperos-processes-focus.txt` — procesos y foco.
- `13`–`19` — prueba de archivo, instalación Magisk y validación tras reinicio.
- `20-fastboot-boot-debian.log`, `21-debian-after-hyperos-validation.txt`,
  `22-debian-services-check.txt` — validación posterior de Debian y GPT.

## Estado final de esta fase

- HyperOS `OS4.0.2.0.XPZMIXM` restaurado y arrancando en `slot b`.
- `userdata` Android de 40 GiB F2FS/FBE funcional y persistente.
- Debian persistente y GPT comprobados intactos.
- Dispositivo dejado ejecutando Debian persistente tras la verificación.
- Pendiente Fase 8.6: ciclos de arranque repetidos, verificación de periféricos
  y posterior arranque autónomo.
