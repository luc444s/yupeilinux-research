# Aprobación adicional — corrección AVB de `vbmeta_a`

## Resultado del primer intento (ya ejecutado con aprobación)

- Las 7 particiones `*_a` se flashearon correctamente; Android B volvió a
  arrancar en 16 s y el fallback del bootloader dejó el dispositivo sano en B.
- El primer `yupei-boot linux` escribió GPT/UFS (32 parejas, LUN 1) y reinició.
- El bootloader rechazó el slot A y aplicó fallback automático a B:
  `slot-unbootable:a=yes`, `slot-successful:a=no`, slot activo B, UFS LUN 2.

## Causa diagnosticada (sin escribir nada nuevo)

`boot-p84-persist-v2.img` **no tiene footer AVB**. En arranque normal, el
bootloader intenta verificar la partición encadenada `boot` de `vbmeta_a` y no
encuentra un vbmeta/footer válido; devuelve error fatal de metadata (no
recuperable aunque el bootloader esté desbloqueado). En cambio `fastboot boot`
carga la imagen directamente y por eso funcionaba.

La solución estándar es deshabilitar la verificación AVB **solo en el slot A**
(`vbmeta_a` con `flags=2`), sin tocar `vbmeta_b` ni Android. El bootloader está
desbloqueado y permite errores de verificación; con `VERIFICATION_DISABLED`
libavb carga las particiones sin exigir footer AVB en `boot_a`.

## Cambio propuesto (requiere tu «sí» explícito)

Crear y flashear **solo `vbmeta_a`** con:

```bash
cd /home/lucas/yupeilinux_research
sha256sum phases/phase8.6/work/vbmeta-a-noverify.img
# b95e5ef931fbe588f8574c06331db56ae906b1ac91ed73204704b35cb220b3d4

adb -s 33449f2c reboot bootloader   # si está en Android; ahora está en Debian temporal
fastboot -s 33449f2c flash vbmeta_a "$PWD/phases/phase8.6/work/vbmeta-a-noverify.img"
```

Imagen candidata ya generada en host (no escrita aún):
`phases/phase8.6/work/vbmeta-a-noverify.img`, 131,072 bytes (tamaño completo de
la partición), `Algorithm: NONE`, `Flags: 2`, sin descriptores.

Después del flash se repetirá el cambio controlado `B→A` (vía Debian temporal o
Android) y `A→B` con PC conectado. No se toca `vbmeta_b`, `boot_b`, `userdata`
ni `/dev/sda35`.

## Riesgos y recuperación

- Riesgo: el bootloader podría seguir rechazando `vbmeta_a` por política
  propietaria; en ese caso el fallback a B está probado y se restauraría
  `vbmeta_a` original con:
  ```bash
  fastboot -s 33449f2c flash vbmeta_a backups/critical-partitions-20261219T185943Z/vbmeta_a.img
  ```
- `vbmeta_a` original respaldado en
  `backups/critical-partitions-20261219T185943Z/vbmeta_a.img` y copia externa
  en `/mnt/no-tocar/yupei-phase8/backups/phase8.6/`.
- `vbmeta_b` y todo el slot B no se modifican; el arranque Android actual sigue
  disponible.
