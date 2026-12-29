# Solicitud de aprobación explícita — Fase 8.6

**No se ha flasheado ni modificado ninguna partición de arranque ni GPT/UFS
todavía.** El dispositivo sigue en Android slot B, bootloader desbloqueado.

Fecha: 2026-12-20. Batería medida en Android: **64 %**, 4017 mV, temperatura
batería **34.0 °C**, CPU ~38–40 °C, USB conectado al PC. Hay margen térmico y de
batería; el PC solo se usará para el aprovisionamiento inicial y como rescate.

## Qué pido aprobar

1. **Aprovisionar el slot A** flasheando **solo las 7 particiones `*_a`** de la
   tabla siguiente, sin tocar el slot B ni `userdata`/`sda35`/GPT/firmware.
2. **Primer cambio de slot controlado**: ejecutar `yupei-boot linux` (Android
   → Debian) y luego `yupei-boot android` (Debian → Android) con PC conectado
   como red de seguridad, verificar arranques, datos y `doctor`; solo si ambos
   funcionan, continuar con la validación de 30 transiciones por sentido.

## Comandos exactos de aprovisionamiento (solo tras tu «Sí»)

```bash
cd /home/lucas/yupeilinux_research
ROM=/mnt/no-tocar/yupei-roms/OS4.0.2.0.XPZMIXM/yupei_global_images_OS4.0.2.0.XPZMIXM_17.0/images

# 1) Entrar al bootloader (sin cambiar slot)
adb -s 33449f2c reboot bootloader
fastboot -s 33449f2c getvar current-slot          # debe decir: current-slot: b
fastboot -s 33449f2c getvar slot-unbootable:a    # se conservará evidencia
fastboot -s 33449f2c getvar slot-successful:a

# 2) Flashear SOLO el slot A
fastboot -s 33449f2c flash boot_a          "$PWD/phases/phase8.4/boot/boot-p84-persist-v2.img"
fastboot -s 33449f2c flash vendor_boot_a   "$ROM/vendor_boot.img"
fastboot -s 33449f2c flash init_boot_a     "$ROM/init_boot.img"
fastboot -s 33449f2c flash dtbo_a          "$ROM/dtbo.img"
fastboot -s 33449f2c flash vbmeta_a        "$ROM/vbmeta.img"
fastboot -s 33449f2c flash vbmeta_system_a "$ROM/vbmeta_system.img"
fastboot -s 33449f2c flash recovery_a      "$ROM/recovery.img"

# 3) Volver a Android B (el slot activo sigue siendo B; no se cambia GPT)
fastboot -s 33449f2c reboot
```

### SHA-256 de las imágenes a escribir (preflight verificado)

| Imagen | Bytes | SHA-256 |
|---|---:|---|
| `boot-p84-persist-v2.img` → `boot_a` | 37,920,768 | `96526aac64afc2829e69333652fec4f7bf148bf9ae5799d0c5b3e11fda42a47a` |
| `vendor_boot.img` → `vendor_boot_a` | 100,663,296 | `5cfc1d847391f2457f8f33227e0b5429e635fb66284f926dbc8eae77c260b0d7` |
| `init_boot.img` → `init_boot_a` | 8,388,608 | `e2191663313aecbb8422f57b67de5f6bee8b6e90d479005495d10b7b2e0c499d` |
| `dtbo.img` → `dtbo_a` | 18,874,368 | `b6431941a9f4010677b4ef6b54eb1c39c68748a048c90a58728b5458098ce3d3` |
| `vbmeta.img` → `vbmeta_a` | 12,288 | `11f59c5b06f86fe909ad699380dc1861dc2fc6f284253ae1e00e156526d70149` |
| `vbmeta_system.img` → `vbmeta_system_a` | 4,096 | `583269d014d02407b62ced7e5e60ebec945aeff645c52ed540117947e2a5e60a` |
| `recovery.img` → `recovery_a` | 104,857,600 | `acb130964c0e3fc1e4521bcf4d8239ca4212e747736e0e9e0909fb36174cfdd5` |

No se ejecutará `flash_all*`, no se escribirá `boot_b`, `vendor_boot_b`,
`init_boot_b`, `dtbo_b`, `vbmeta_b`, `vbmeta_system_b`, `recovery_b`, `misc`,
`metadata`, `userdata`, `super` ni `/dev/sda35`, ni XBL/ABL/Gunyah/TZ/EFS.

## Backups y verificación previa

- Backups completos originales del slot A y B:
  `backups/critical-partitions-20261219T185943Z/`, hashes en
  `phases/phase8.6/evidence/preflight-critical-backups-sha256.txt`.
- Backups GPT originales: `backups/gpt-edges-20261219T185311Z/`; GPT de trabajo:
  `phases/phase8.5/backups/current-gpt/`.
- Copia externa verificada en
  `/mnt/no-tocar/yupei-phase8/backups/phase8.6/` (823 MiB, 48 archivos con
  `SHA256SUMS.external`), incluyendo `boot-p84-persist-v2.img`.
- Rootfs Debian ya respaldado externamente:
  `/mnt/no-tocar/yupei-phase8/backups/phase8.5/rootfs-live-20261220T042403Z.tar.gz`.
- `yupei-boot doctor` y `status` no escriben nada; la simulación unitaria
  B→A→B sobre las GPT reales pasó (`phases/phase8.7/gpt-roundtrip-test.log`).

## Riesgos concretos y mitigación

1. **AVB del `boot_a` sin firma**: el kernel Debian no está firmado por Xiaomi.
   El bootloader está desbloqueado (`orange`) y ya acepta `init_boot_b`
   modificado y `fastboot boot` de la misma imagen; aun así el primer arranque
   normal del slot A podría rechazarse. Mitigación: prueba controlada con PC y
   rollback inmediato descrito abajo.
2. **Cambio GPT/UFS**: se actualizan 32 parejas en `sda` y `sde` (primaria y
   secundaria, con CRC) y el boot LUN UFS; un fallo a mitad se revierte desde
   los backups GPT. `yupei-boot` restaura automáticamente GPT si falla el ioctl
   UFS.
3. **OTA/Virtual A/B**: `merge_status=0 (NONE)` confirmado; el CLI rechaza
   cambiar slot si hay merge desconocido/en curso.
4. **Pérdida de datos**: no se escribe `userdata` ni `yupeilinux`; Android B no
   se toca. Aun así, una caída de energía durante escritura GPT es el riesgo
   físico; batería 64 % y USB conectado.

## Procedimiento de recuperación (sin tocar slot B)

Si tras flashear o tras `yupei-boot linux` el dispositivo no arranca Debian o
queda en bootloader:

```bash
# A) Volver a Android B desde bootloader/fastboot
fastboot -s 33449f2c --set-active=b
fastboot -s 33449f2c reboot

# B) Si el cambio de GPT/UFS no bastara: arrancar Debian temporalmente y
#    pedirle a yupei-boot que deje B como activo (root por consola/USB)
fastboot -s 33449f2c boot phases/phase8.4/boot/boot-p84-persist-v2.img
# En la consola root de Debian:
yupei-boot default android
reboot

# C) Restaurar el contenido original de las 7 particiones del slot A
#    (imágenes completas de backup; solo si se quiere volver al estado previo)
fastboot -s 33449f2c flash boot_a          backups/critical-partitions-20261219T185943Z/boot_a.img
fastboot -s 33449f2c flash vendor_boot_a   backups/critical-partitions-20261219T185943Z/vendor_boot_a.img
fastboot -s 33449f2c flash init_boot_a     backups/critical-partitions-20261219T185943Z/init_boot_a.img
fastboot -s 33449f2c flash dtbo_a          backups/critical-partitions-20261219T185943Z/dtbo_a.img
fastboot -s 33449f2c flash vbmeta_a        backups/critical-partitions-20261219T185943Z/vbmeta_a.img
fastboot -s 33449f2c flash vbmeta_system_a backups/critical-partitions-20261219T185943Z/vbmeta_system_a.img
fastboot -s 33449f2c flash recovery_a      backups/critical-partitions-20261219T185943Z/recovery_a.img
fastboot -s 33449f2c reboot
```

También quedan los backups externos en
`/mnt/no-tocar/yupei-phase8/backups/phase8.6/` y la imagen Debian externa
`boot-p84-persist-v2.img` para `fastboot boot`.

## Autorización solicitada

Responde explícitamente, por ejemplo:

> **«Apruebo flashear las 7 particiones `*_a` listadas y ejecutar el primer
> cambio controlado B→A y A→B con `yupei-boot`; mantén el PC conectado y aplica
> el procedimiento de recuperación si falla.»**

Si solo apruebas el flasheo del slot A pero no el primer cambio de slot, indícalo
separadamente. Hasta recibir esa confirmación no ejecutaré ningún comando de
escritura en particiones de arranque, GPT, UFS ni BCB.
