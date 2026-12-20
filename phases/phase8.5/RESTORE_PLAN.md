# Phase 8.5 — Plan de restauración mínima de HyperOS (pendiente de aprobación)

**Estado: NO EJECUTADO.** Este plan requiere aprobación explícita antes de
formatear `userdata`, escribir `metadata` o escribir `misc`. No se ejecutarán
`flash_all*`, no se restaurará la GPT, no se cambiará de slot y no se tocará
ninguna partición de arranque o firmware.

## Resumen de la operación propuesta

Recrear únicamente los datos mínimos de Android manteniendo intactos Debian
(`/dev/sda35`) y el esquema GPT actual:

| Paso | Comando exacto | Partición | Escritura | Motivo |
|---:|---|---|---|---|
| 1 | `fastboot -s 33449f2c erase metadata` | `metadata` (64 MiB) | Borrado completo | Limpiar estado F2FS/OTA/Virtual A/B y claves previas antes de reponer imagen stock |
| 2 | `fastboot -s 33449f2c flash metadata /mnt/no-tocar/yupei-roms/OS4.0.2.0.XPZMIXM/yupei_global_images_OS4.0.2.0.XPZMIXM_17.0/images/metadata.img` | `metadata` | Imagen sparse stock 64 MiB | Dejar metadata coherente con FBE y A/B |
| 3 | `fastboot -s 33449f2c --fs-options=casefold,projid format:f2fs:0xA00000000 userdata` | `userdata` (exactamente 40 GiB) | Imagen F2FS sparse nueva generada en host | Recrear F2FS dentro de los límites de la GPT actual; el tamaño explícito evita la lectura errónea de `partition-size:userdata` individual; FBE se inicializa en el primer arranque Android |
| 4 | `fastboot -s 33449f2c flash misc /mnt/no-tocar/yupei-roms/OS4.0.2.0.XPZMIXM/yupei_global_images_OS4.0.2.0.XPZMIXM_17.0/images/misc.img` | `misc` (4 MiB) | Imagen stock de 8 KiB, toda cero | Limpiar el BCB/estado de reinicio manipulado durante pruebas |
| 5 | `fastboot -s 33449f2c reboot` | — | Reinicio | Iniciar HyperOS y validar |

Comando de ejecución preparado (solo tras aprobación):

```bash
phases/phase8.5/scripts/restore-android-data.sh --apply \
  --confirm-userdata-wipe=I_APPROVE_WIPE_USERDATA_40G
```

El script tiene `--dry-run` por defecto, aborta si el producto, slot, estado de
desbloqueo, `is-userspace` o tamaños de partición no coinciden, verifica
SHA-256 de las imágenes y del backup del rootfs, y no contiene ninguna llamada
a `flash`/`erase` sobre otras particiones ni a `set_active` u `oem lock`.

## Precondiciones y preflight de solo lectura

Antes de ejecutar el modo `--apply`, el script exige (y debe verificarse en
pantalla):

```bash
fastboot devices -l
# esperado: 33449f2c fastboot usb:...

fastboot -s 33449f2c getvar product
# esperado: yupei

fastboot -s 33449f2c getvar current-slot
# esperado: b

fastboot -s 33449f2c getvar unlocked
# esperado: yes

fastboot -s 33449f2c getvar is-userspace
# esperado: no (bootloader)

fastboot -s 33449f2c getvar all | grep -E 'partition-(size|type):(userdata|metadata|yupeilinux)'
# esperado:
# partition-size:userdata: 0xA00000000 (42.949.672.960 bytes = 40 GiB)
# partition-size:metadata: 0x4000000 (67.108.864 bytes = 64 MiB)
# partition-size:yupeilinux: 0x2FB6FFB000 (204.933.672.960 bytes = ~190,86 GiB)
# NOTA: en este bootloader la consulta individual `getvar partition-size:userdata`
# devolvió 800000000; `getvar all` devolvió el valor correcto 0xA00000000.
```

Si cualquiera no coincide, **abortar sin escribir**.

Entrada al bootloader desde Debian actual: `sync; systemctl reboot` deja el
dispositivo en el slot B Android (adbd suele anunciarse aunque no complete el
arranque) y entonces `adb -s 33449f2c reboot bootloader`; alternativa física:
mantener Volumen Abajo + Encendido hasta fastboot. Si Android no expone ADB, no
improvisar escrituras; pedir intervención física.

## Por qué F2FS de 40 GiB y no `userdata.img`

- El `userdata.img` oficial declara `11.796.480` bloques de 4096 =
  `48.318.382.080` bytes = **45 GiB**. No cabe en la partición actual de
  `83.886.080` sectores de 512 = `42.949.672.960` bytes = **40 GiB**.
- `fastboot format:f2fs:0xA00000000` de Platform Tools 37.0.1 usa el `make_f2fs` 1.16.0
  incluido junto al binario, con tamaño explícito de 40 GiB y
  `--fs-options=casefold,projid`; el tamaño explícito es obligatorio porque en
  este bootloader `fastboot getvar partition-size:userdata` individual devolvió
  `800000000`, mientras `fastboot getvar all` devolvió correctamente
  `0xA00000000`. El preflight usa `getvar all` y aborta si no coincide. La
  generación produce:
  `make_f2fs -S 42949672960 -g android -O project_quota,extra_attr -O casefold -C utf8`.
- Ese comando se probó en el host: imagen sparse de exactamente `10.485.760`
  bloques de 4096 = 40 GiB, features F2FS `1499` (`encrypt, verity,
  extra_attr, project_quota, quota_ino, casefold`) idénticas a stock y
  `fsck.f2fs` limpio.
- FBE no es una opción de mkfs: Android `vold`/KeyMint inicializa las claves de
  cifrado por archivo la primera vez que arranca con `userdata` y `metadata`
  limpias. La fstab stock exige:
  `fileencryption=ice,wrappedkey,keydirectory=/metadata/vold/metadata_encryption,quota`.
- `metadata.img` stock se usa porque `metadata` está enlazado a
  `keydirectory=/metadata/vold/metadata_encryption` y al estado Virtual A/B.

## Qué NO se toca y por qué

- **GPT**: no se ejecuta `sgdisk`, `rawprogram*.xml`, ni restauración de GPT.
  Se conserva `sda34=40 GiB`, `sda35=yupeilinux` y el estado A/B.
- **`super` (`sda33`)**: no se reflashea; ocupa 13 GiB, es lento y no es
  necesario para recrear `userdata`.
- **`boot_b`, `vendor_boot_b`, `recovery_b`**: hashes actuales coinciden con la
  ROM stock; no se reflashean. `boot_a`, `init_boot_a/b`, `dtbo_a/b`,
  `vbmeta_a/b`, `vbmeta_system_a/b`: no se modifican en el plan inicial; pueden
  contener Magisk/parches existentes y se dejarán como están hasta validar.
- **XBL, ABL, Gunyah/hyp, TZ, EFS, persist, modem, fsg, modemst1/2**,
  `rescue`, `logfs`, etc.: no se tocan.
- **`yupeilinux` (`sda35`) y rootfs Debian**: no se tocan; el backup lógico está
  fuera del dispositivo.

## Procedimiento de validación posterior (Fase 8.5/8.6)

Tras `reboot` (no interrumpir la primera bota; puede tardar minutos):

```bash
adb -s 33449f2c wait-for-device
adb -s 33449f2c shell getprop sys.boot_completed        # 1
adb -s 33449f2c shell getprop ro.product.device         # yupei
adb -s 33449f2c shell getprop ro.build.version.incremental # OS4.0.2.0.XPZMIXM
adb -s 33449f2c shell getprop ro.crypto.state           # encrypted
adb -s 33449f2c shell getprop ro.crypto.type            # file
adb -s 33449f2c shell stat -f -c %T /data               # f2fs
adb -s 33449f2c shell df -h /data                       # ~40 GiB total F2FS; menos espacio libre real
adb -s 33449f2c shell su -c 'blockdev --getsize64 /dev/block/by-name/userdata'
# esperado: 42949672960
```

- Verificar que `userdata` física es 40 GiB y distinguir la capacidad total F2FS
  del espacio disponible (`df` será menor por reserva 128M, overprovisioning,
  cuotas y metadatos).
- Probar creación de archivo en `/sdcard` (`adb push`), SHA-256, reinicio y
  comprobación de persistencia; probar instalación de una APK de prueba y que
  sobrevive a un reinicio.
- Verificar cifrado FBE (`ro.crypto.state=encrypted`, `ro.crypto.type=file`,
  logs de `vold` sin errores; opcionalmente con Magisk `getprop`/`dumpsys`).
- Comprobar que la GPT sigue idéntica: repetir los tres hashes de
  `gpt-live-verify.txt` con `fastboot`/Debian y verificar que
  `partition-size:yupeilinux=0x2fb6ffb000`.
- Volver a arrancar Debian con
  `fastboot -s 33449f2c boot phases/phase8.4/boot/boot-p84-persist-v2.img` y
  comprobar `/root/yupei-persist-marker.txt` y `/var/log/yupei-boot.log`.
- Solo tras validar ambos sistemas: realizar los 10 ciclos HyperOS ↔ Debian y
  las comprobaciones de periféricos de Fase 8.6.

## Riesgos y rollback

| Riesgo | Impacto | Mitigación / recuperación |
|---|---|---|
| Borrado de `userdata` Android | Pérdida definitiva de datos Android actuales | Aprobación explícita; no existe backup lógico Android; backup Debian ya verificado fuera de UFS |
| Fallo/interrupción en `erase metadata` o `flash metadata` | Android puede no montar metadata/OTA | Repetir `erase metadata` + `flash metadata`; se conserva backup `backups/critical-partitions-20261219T185943Z/metadata.img` |
| Fallo en `format:f2fs:0xA00000000 userdata` | F2FS incompleto | Reejecutar solo `format:f2fs:0xA00000000` con mismos parámetros; no toca Debian; comprobar tamaño con `getvar all` |
| Fallo `flash misc` | BCB residual | Repetir `flash misc misc.img` (todo ceros); backup `misc.img` disponible |
| USB se desconecta durante escritura | Operación a medias | No reiniciar Android; reconectar y repetir solo el paso afectado. Debian en `sda35` no se modifica |
| Android no completa boot por `init_boot`/`vbmeta` existentes | HyperOS no arranca tras datos OK | Diagnosticar con `fastboot getvar`, `adb logcat`, recuperación stock; cualquier flash adicional de `init_boot_b`/`vbmeta_b`/`boot_b` requiere nueva aprobación explícita |
| Rootfs Debian / GPT | Ninguno esperado: no se escriben | Si se necesitara, `fastboot boot phases/phase8.4/boot/boot-p84-persist-v2.img`; backup rootfs en HDD SHA `67b9758d…` |

No usar `flash_all*`, no ejecutar `wipe-super`, no usar EDL como plan primario,
no tocar GPT ni firmware. Si la escritura falla de forma anómala, detenerse y
reportar salida exacta antes de continuar.

## Aprobación requerida

Para ejecutar este plan se necesita autorización explícita del usuario para:

1. borrar y reescribir `metadata`;
2. **formatear `userdata` (borrando sus datos) como F2FS de 40 GiB**;
3. reescribir `misc` con la imagen stock en ceros;
4. reiniciar HyperOS para validación.

Hasta recibir esa aprobación, el estado del dispositivo no cambia y el script
permanece en `--dry-run`.
