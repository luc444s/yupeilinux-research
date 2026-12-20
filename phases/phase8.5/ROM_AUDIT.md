# Phase 8.5 — Auditoría actual y restauración segura de HyperOS

Fecha de auditoría: 2026-12-20 (UTC). Estado del dispositivo: Debian persistente
activo desde `/dev/sda35`; no se ejecutó ninguna escritura destructiva en esta
fase.

## 1. Estado actual verificado

- Dispositivo: `yupei`, serial fastboot/ADB `33449f2c`, bootloader desbloqueado.
- Kernel Debian: `6.6.118-4k #20`; systemd PID 1; `systemd is-system-running =
  running`.
- `/` montado desde `/dev/sda35`, ext4, `rw,noatime,errors=remount-ro`.
- GNOME Wayland activo; `/home/yupei` corregido a `yupei:yupei 0700`.
- LUNs UFS detectados: seis (`sda`–`sdf`), sector lógico/físico 4096 B.

### GPT actual (reauditada)

Los tres hashes leídos de la tablet coinciden exactamente con los sectores
generados y verificados antes de la Fase 8.3:

| Región | LBA | SHA-256 leído de `/dev/sda` |
|---|---:|---|
| GPT primaria + tabla | 1–3 | `98503799f04637a8ea00f2a3412c2893192f7d9f534335fd9be10e67f3ef9c43` |
| Tabla GPT secundaria | 64167931–64167932 | `2141fd1ed7fc23dbd2dc48b8ea319230d185fb636ef0a2ed98cbb271e16aa1a7` |
| Cabecera GPT secundaria | 64167935 | `8a9d60f6b1300bca728f6441f3a8b93aa5a870973811bf2631b62d93b5cfc86c` |

| Partición | Dispositivo | Inicio (512 B) | Tamaño (512 B) | Bytes | PARTUUID |
|---|---|---:|---:|---:|---|
| `super` | `/dev/sda33` | 1.929.216 | 27.262.976 | 13.958.643.712 | `86b7b0eb-4e4c-72d1-d08a-2456aa506236` |
| `userdata` | `/dev/sda34` | 29.192.192 | 83.886.080 | 42.949.672.960 (40 GiB) | `e4198da1-e1b9-cf3e-ac82-67bcb8700ad0` |
| `yupeilinux` | `/dev/sda35` | 113.082.368 | 400.261.080 | 204.933.672.960 (~190,86 GiB) | `6bc33c29-f46b-4907-a02c-b2f598331a4a` |

No se modifica la GPT: el plan no contiene `sgdisk`, restauración de GPT ni
`set_active`.

## 2. Verificación de respaldos existentes

### GPT original y actual

- `backups/gpt-edges-20261219T185311Z/` — 12 ficheros de 1 MiB (primario y
  secundario de los 6 LUN), `SHA256SUMS` verificado, `validate-gpt-backups.py`
  completado correctamente para los 6 LUN.
- Copia de los bytes GPT actuales en `phases/phase8.5/backups/current-gpt/`.

### Particiones críticas

`backups/critical-partitions-20261219T185943Z/` — 24 imágenes completas,
incluyendo `boot_a/b`, `init_boot_a/b`, `vendor_boot_a/b`, `dtbo_a/b`,
`vbmeta_a/b`, `vbmeta_system_a/b`, `recovery_a/b`, `misc`, `metadata`, `devinfo`,
`secinfo`, `keystore`, `modemst1/2`, `fsg`, `fsc`, `persist`.
`sha256sum -c SHA256SUMS` verificado completo (24 imágenes + manifest).
Los intentos antiguos `185508Z` y `185613Z` están marcados incompletos y no se
usan.

### Backup lógico actualizado de Debian

- Ruta externa (HDD, fuera del UFS):
  `/mnt/no-tocar/yupei-phase8/backups/phase8.5/rootfs-live-20261220T042403Z.tar.gz`
- Tamaño: `697.111.269` bytes.
- SHA-256: `67b9758dab275832b73bf70850a89433708fc0c704c6bbe8e7bbe85d36497b8e`
- `tar -tzf` completado con RC=0; 44.964 entradas; incluye
  `/etc/yupei-profile`, `/var/log/yupei-boot.log`,
  `/root/yupei-persist-marker.txt` y `/home/yupei/`.
- EXCLUYE: `/proc`, `/sys`, `/dev`, `/run`, `/tmp`, cachés apt y
  `/var/log/journal` (se excluyó journal para evitar un archivo cambiando
  durante el empaquetado).

## 3. Auditoría de la ROM exacta

Paquete fastboot global:

`/home/lucas/yupei-roms/yupei_global_images_OS4.0.2.0.XPZMIXM_20261119.0000.00_17.0_global_29d49dac5e.tgz`

- Tamaño: `10.741.789.865` bytes; SHA-256:
  `9dfc7c60ed8013faf1be16b4b1ae7e3b3fd58a047bf729d630f48a9e228bdd63`.
- MD5 de catálogo: `29d49dac5eb3c6cf5d75556167318712`.
- Extraído en `/mnt/no-tocar/yupei-roms/OS4.0.2.0.XPZMIXM/yupei_global_images_OS4.0.2.0.XPZMIXM_17.0/`.
- Verificado `product=yupei`, región global, Android 17.0, anti_version=1.

### Tamaños/formato de imágenes relevantes

| Imagen | Fichero en disco | Tamaño lógico | Formato/notas |
|---|---:|---:|---|
| `userdata.img` | 1.282.835.068 B | 48.318.382.080 B = **45 GiB** | Android sparse v1; F2FS; **mayor que los 40 GiB de `sda34`** |
| `metadata.img` | 2.236.644 B | 67.108.864 B = 64 MiB | Android sparse v1; F2FS |
| `misc.img` | 8.192 B | 8.192 B | 8 KiB, todo ceros |
| `super.img` | 11.025.324.612 B | 13.958.643.712 B = 13 GiB | Android sparse v1; mismo tamaño que `sda33`; NO tocar |
| `boot.img` | 100.663.296 B | 100.663.296 B | SHA `ccea...` = `boot_b` actual |
| `init_boot.img` | 8.388.608 B | 8.388.608 B | SHA `e219...` ≠ `init_boot_b` actual (`1a86...`, Magisk) |
| `vendor_boot.img` | 100.663.296 B | 100.663.296 B | SHA `5cfc...` = `vendor_boot_b` actual |
| `dtbo.img` | 18.874.368 B | 18.874.368 B | SHA `b643...` ≠ `dtbo_b` actual (`1da7...`) |
| `vbmeta.img` | 12.288 B | 12.288 B | SHA `11f5...` ≠ `vbmeta_b` actual (`52f4...`) |
| `recovery.img` | 104.857.600 B | 104.857.600 B | SHA `acb1...` = `recovery_b` actual |

Hashes completos en `evidence/rom-essential-checksums.txt`.

### F2FS stock y generación de 40 GiB

`userdata.img` es F2FS con features:
`encrypt, verity, extra_attr, project_quota, quota_ino, casefold` (superblock
features = `1499`). Tamaño total 46.080 MB (`46080` en dump.f2fs) = 45 GiB.

En el host, con `make_f2fs` 1.16.0 de Platform Tools:
`-S 42949672960 -g android -O project_quota,extra_attr -O casefold -C utf8`
generó una imagen sparse F2FS de exactamente **40.960 MB = 40 GiB** con las
mismas features (`1499`: encrypt, verity, extra_attr, project_quota, quota_ino,
casefold). `fsck.f2fs` sobre la imagen expandida reportó todo correcto. Esto
valida que F2FS + features puede regenerarse exactamente dentro de 40 GiB sin
usar `userdata.img` stock.

`metadata.img` es F2FS 64 MiB, features `499` (`encrypt, verity, extra_attr,
project_quota, quota_ino`), label `metadata`.

### Scripts de flasheo: hallazgos críticos

- `flash_all.sh`, `flash_all_except_storage.sh` y `flash_all_lock.sh` **NO se
  usarán**.
- `flash_all.sh`: borra/reflashea firmware XBL/ABL/Gunyah/TZ, `super`, boot,
  `init_boot`, `vendor_boot`, `dtbo`, `vbmeta`, `recovery`, `misc`, borra y
  reflashea `metadata`, intenta flashear `userdata.img` (45 GiB, no cabe en 40
  GiB), ejecuta `set_active a` y reinicia. Puede alterar el slot y componentes
  que funcionan; tiene riesgo de brick si falla.
- `flash_all_except_storage.sh`: también reflashea firmware y casi todas las
  particiones de arranque/super; solo omite userdata/metadata; hace
  `set_active a`. No es seguro para nuestro layout.
- `flash_all_lock.sh`: además ejecuta `oem lock`, prohibido.
- `rawprogram*.xml` / `gpt_main*.bin` / `gpt_backup*.bin`: herramientas de
  recuperación EDL; no se usarán ni asumimos EDL disponible.
- `misc.img` stock es cero: restaura un BCB limpio (nuestro `misc` actual fue
  tocado durante pruebas de retorno a fastboot).

## 4. Estado de las particiones de arranque Android (antes de restaurar)

Hashes actuales relevantes vs ROM:

- `boot_b` = ROM `boot.img` → sano, no reflashear.
- `vendor_boot_b` = ROM `vendor_boot.img` → sano, no reflashear.
- `recovery_b` = ROM `recovery.img` → sano, no reflashear.
- `init_boot_b`, `dtbo_b`, `vbmeta_b` difieren de ROM (entorno modificado
  existente/Magisk/AVB ya presente). No se tocan en el plan inicial; si Android
  no arranca tras restaurar datos, se diagnosticará y pedirá aprobación aparte.
- `boot_a` tampoco coincide con ROM; no se toca.

## 5. Limitaciones y riesgos conocidos

- No existe un backup lógico completo de los datos personales de Android; el
  backup disponible es de Debian. El plan **borra** `userdata` Android actual.
- `userdata` actual está en un estado inconsistente (GPT 40 GiB vs F2FS previo
  de 242 GB); no se debe montar ni escribir sin restaurar.
- `metadata` actual puede contener estado de Virtual A/B/OTA y claves de
  cifrado; se reemplaza por la imagen stock para garantizar coherencia de FBE.
- La primera bota Android puede tardar varios minutos (formateo/creación de
  claves FBE). No interrumpir.
- No se toca XBL, ABL, Gunyah, hyp, EFS, persist, modem ni la GPT.
- Cualquier fallo deja `/dev/sda35` intacto; se puede volver a entrar a Debian
  con `fastboot boot phases/phase8.4/boot/boot-p84-persist-v2.img`.

## 6. Evidencia

- `evidence/audit-20261219T-phase85/` — captura read-only Debian.
- `evidence/gpt-live-verify.txt` — hashes GPT actuales.
- `evidence/gpt-backup-checksums.txt`, `partition-backup-checksums.txt`.
- `evidence/rom-essential-checksums.txt`, `rom-image-sizes.txt`.
- `evidence/rootfs-backup-upload.log`.
- `evidence/restore-dry-run.txt`.
- `backups/current-gpt/`.
