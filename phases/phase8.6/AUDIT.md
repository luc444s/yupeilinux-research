# Fase 8.6 — Auditoría de arranque A/B y plan de aprovisionamiento del slot A

Fecha: 2026-12-20 (hora de host; la tablet muestra reloj desplazado).
Dispositivo: Xiaomi Pad 8 `yupei`, serie `33449f2c`, bootloader desbloqueado
(`ro.boot.flash.locked=0`, estado AVB `orange`). Android actual:
`OS4.0.2.0.XPZMIXM`, slot activo **B**.

## 1. Cadena de arranque real verificada

### Boot Control HAL Qualcomm
- Servicio AIDL presente: `android.hardware.boot.IBootControl/default`.
- No existe `/system/bin/bootctl` en Android ni en Debian.
- La librería real `libboot_control_qti.so` (recuperada del ramdisk de
  recuperación stock) implementa el esquema Qualcomm de atributos GPT:
  - byte 54 de cada `gpt_entry` (`AB_FLAG_OFFSET`):
    - `0x04` = `AB_PARTITION_ATTR_SLOT_ACTIVE`
    - `0x40` = `AB_PARTITION_ATTR_BOOT_SUCCESSFUL`
    - `0x80` = `AB_PARTITION_ATTR_UNBOOTABLE`
  - `AB_SLOT_ACTIVE_VAL = 0x3F`.
  - Lista exacta `AB_PTN_LIST` de `gpt-utils.h` (PTN_SWAP_LIST + boot/system/
    vendor/odm/modem/bluetooth). En esta tablet existen **32 parejas** de esa
    lista: 2 en `sda` (`vbmeta_system`, `vm-bootsys`) y 30 en `sde`.
  - `countrycode` e `idmanager` existen como parejas GPT, pero **no** están en
    `AB_PTN_LIST` del HAL; no se tocan (validado en prueba unitaria).
- `set_active_boot_slot()` del HAL:
  1. por cada pareja existente intercambia los type GUID de slot activo/inactivo,
     pone `0x3F` en el byte de atributo del destino y limpia el bit activo del
     otro;
  2. recalcula y escribe GPT primaria y secundaria (CRC de tabla y cabecera);
  3. en UFS cambia el **boot LUN** de XBL con `SG_IO`/BSG:
     `QUERY_ATTR_IDN_BOOT_LU_EN` (`idn=0x00`, `func=0x81`, `opcode=0x04`),
     valor `1` para slot A y `2` para slot B. No escribe el contenido de XBL.
- `ro.vendor.bootctrl.enable` está vacío en HyperOS ⇒ `mGvmqPlatform=false`;
  el HAL no usa el BCB `reserved[0..1]` de `misc` para seleccionar slot.
- `mark_boot_successful()` añade `0x40` a los atributos de las parejas de la
  lista para el slot actual.
- La GPT actual y los backups fueron validados con CRC32 IEEE y copias
  primaria/secundaria idénticas.

### Estado observado antes de cambios
- `fastboot getvar`: `current-slot:b`, `slot-successful:a=yes`,
  `slot-unbootable:a=yes`, `slot-retry-count:a=5`, `slot-successful:b=yes`,
  `slot-unbootable:b=no`, `slot-retry-count:b=6`.
- `yupei-boot status` (Debian, solo lectura):
  - slot activo GPT `b`; 32 parejas sincronizadas;
  - UFS boot LUN de lectura BSG = `2` (coincide con B);
  - Virtual A/B en `misc+0x8000`: versión 2, magic `0x56740AB0`,
    `merge_status=0 (NONE)`, `source_slot=1 (b)`;
  - partición `yupeilinux` (`/dev/sda35`): LBA inicial 14135296,
    190.86 GiB;
  - `boot_b`: Android boot v4. `boot_a`: Android boot v4 antiguo (OS3.0.305);
    **no aprovisionado aún para Debian**.
- `misc` puede contener `bootonce-bootloader` residual tras `fastboot boot`;
  no impidió que el siguiente reinicio normal arrancara Android. `doctor` lo
  avisa como comando BCB pendiente.

### AVB / imágenes por slot
Comparación contra ROM global `OS4.0.2.0.XPZMIXM`:

| Partición | Slot B actual | Slot A actual | Acción propuesta |
|---|---|---|---|
| `boot` | idéntico a `boot.img` stock | Android v4 antiguo | flashear `boot_a` con kernel Debian |
| `vendor_boot` | idéntico a stock | distinto/antiguo | flashear stock a `vendor_boot_a` |
| `init_boot` | modificado (Magisk; arranca con vbmeta stock) | antiguo | flashear stock a `init_boot_a` |
| `dtbo` | prefijo idéntico a stock | antiguo | flashear stock a `dtbo_a` |
| `vbmeta` | prefijo idéntico a stock | OS3.0.305 | flashear stock a `vbmeta_a` |
| `vbmeta_system` | prefijo stock | antiguo | flashear stock a `vbmeta_system_a` |
| `recovery` | idéntico a stock | antiguo | flashear stock a `recovery_a` |

`vbmeta` stock es AVB `Flags: 0` (verificación normal). El bootloader está
desbloqueado; `init_boot_b` modificado demuestra que acepta imágenes modificadas
en estado naranja. Aun así, un `boot_a` sin firma AVB es el riesgo principal del
primer arranque A; el plan incluye prueba controlada y recuperación por fastboot.

## 2. Copias de seguridad verificadas

- Backups completos de particiones críticas:
  `backups/critical-partitions-20261219T185943Z/` (SHA-256 en
  `evidence/preflight-critical-backups-sha256.txt`).
- Backups GPT originales de los 6 LUN: `backups/gpt-edges-20261219T185311Z/`
  (1 MiB primario y secundario por LUN).
- Backup GPT de trabajo: `phases/phase8.5/backups/current-gpt/`.
- Copia externa verificada en `/mnt/no-tocar/yupei-phase8/backups/phase8.6/`:
  - `boot-p84-persist-v2.img` (SHA-256 `96526aac...a47a`),
  - copia completa de `critical-partitions-20261219T185943Z`,
  - `gpt-edges-20261219T185311Z` y `current-gpt-phase8.5`,
  - manifiesto `SHA256SUMS.external` (48 archivos).
- Imagen Debian funcional: `phases/phase8.4/boot/boot-p84-persist-v2.img`
  (37,920,768 bytes, SHA-256 `96526aac64afc2829e69333652fec4f7bf148bf9ae5799d0c5b3e11fda42a47a`).
- Backups externos previos de rootfs y kernel en `/mnt/no-tocar/yupei-phase8/`.

## 3. Restricciones para futuras OTA de HyperOS

- `super`, `userdata`, `metadata`, `misc` y Dynamic Partitions son compartidos.
  Una OTA de HyperOS puede sobrescribir `boot_a`/`vendor_boot_a` u otras
  particiones del slot inactivo; **destruiría el arranque Linux del slot A**.
- Mientras el slot A sea Debian, no aceptar OTA automáticas ni ejecutar
  `flash_all*`/`update` de HyperOS.
- Antes de cualquier OTA futura: backup externo de `/dev/sda35` (rootfs Debian),
  `boot-p84-persist-v2.img`, GPT y particiones de arranque; el CLI `yupei-boot`
  rechazará cambios de slot si `merge_status` Virtual A/B es `UNKNOWN` (1) o
  `MERGING` (2).
- Tras una OTA habría que revalidar AVB, reflashear el kernel Debian en el slot
  que corresponda y volver a provisionar las imágenes de arranque; no asumir
  que el slot A sigue siendo Linux.
- Nunca ejecutar `flash_all.sh`, `flash_all_lock.sh`, `set_active` con scripts
  aleatorios ni `oem lock`.

## 4. Evidencia
- `phases/phase8.6/evidence/` (hashes, estado fastboot, `misc`/`devinfo`,
  pruebas de lectura de `yupei-boot`).
- Código oficial de referencia Qualcomm/LineageOS 24.0-caf descargado en
  `/tmp/opencode/qti-*.cpp,.h` y `qti-recovery-ufs-bsg.cpp`.
