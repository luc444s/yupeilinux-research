# YUPEI_RAMBOOT_DIFFERENTIAL_ANALYSIS — Diagnóstico diferencial del primer RAM-boot (Fase 2.1)

**Alcance:** análisis diferencial de bootloader/ABL, formato de `boot.img`, APV/AVB, imágenes del port Arch, ROM global `OS4.0.2.0.XPZMIXM` y ROM china `OS4.0.5.0.XPZCNXM`, registros persistidos (UEFI/blackbox/logfs/mtdoops/oops/pstore/ramoops) y preparación de pruebas de control. **No se ha recompilado el kernel, no se ha ejecutado ningún `fastboot flash`/`erase`/`set_active`, no se ha tocado `vbmeta`/AVB/dm-verity, no se ha cambiado de slot y no se ha mezclado firmware chino con global.** En esta fase 2.1 todavía **no se ha ejecutado ningún `fastboot boot` nuevo**; las dos imágenes de control están preparadas y verificadas a la espera de confirmación individual del usuario.

---

## 0. Resumen ejecutivo (y corrección importante de la conclusión de Fase 2)

La conclusión del informe `YUPEI_PHASE2_RAMBOOT.md` de que el kernel Fase 1 “no llegó a ejecutarse” era **incorrecta**: se basó en `pstore`, que fue sobrescrito por los arranques de recovery posteriores. Los registros persistentes de Xiaomi (`oops`/`mtdoops` y `blackbox`/UEFI) conservan la evidencia completa:

1. El `fastboot boot` **sí descargó y ejecutó** nuestra imagen:
   - En `blackbox`: sesión `Fastboot=1, Recovery=0`, `Handling Cmd: download:0229a000` (36 282 368 B = tamaño exacto de `boot-test.img`), `Download Finished`, `Handling Cmd: boot`.
   - El cargador aceptó la imagen v4 **sin AVB, sin ramdisk y con cmdline vacío**; por tanto **no** es un rechazo del bootloader ni falta de ramdisk/cmdline/footer AVB.
2. El kernel Fase 1 **arrancó** (`6.6.118-4k #11`, `Linux version` de nuestro `Image`) y llegó a `magiskinit`/init de Android. El registro `oops` 187 (LAST KMSG vía `mtdoops`, conservado pese a que `pstore` se sobrescribió) muestra el fallo real a los ~3,8 s:
   - **Módulos GKI no cargados (`rfkill.ko` incluido):** el script `/vendor/bin/system_dlkm_modprobe.sh` intenta cargar primero `kernel/arch/arm64/geniezone/gzvm.ko` desde `/system_dlkm/lib/modules/6.6.118-android15-8-g0908354dac1b-ab16143355-4k/`; con nuestro kernel (`uname -r = 6.6.118-4k`) falla con `Permission denied` y el script hace `continue`, saltándose **los 78 módulos de `system_dlkm`**, incluido `kernel/net/rfkill/rfkill.ko`. Por eso `btpower` y `cfg80211` fallan con `Unknown symbol rfkill_*`.
   - **F2FS no puede montar `/data`:** `F2FS-fs (dm-62): can't mount with superblock charset: utf8-12.1.0 not supported by the kernel` → `Invalid argument`. Causa: en el kernel Fase 1 se recortó la exportación de `utf8_data_table`/`utf8_data_table_new` por `CONFIG_TRIM_UNUSED_KSYMS=y` + `CONFIG_UNUSED_KSYMS_WHITELIST="abi_symbollist.raw"` (el archivo del árbol no contiene esos dos símbolos). El kernel stock sí tiene `__ksymtab_utf8_data_table` y `__ksymtab_utf8_data_table_new` en `/proc/kallsyms`; el `System.map`/`Module.symvers` de Fase 1 no los tienen. Al fallar `utf8_load()`, F2FS devuelve `-EINVAL`.
   - `vold` muere tras no poder montar `/data` y `init` ejecuta **`init: Rebooting into recovery`** / `Got shutdown_command 'reboot,vold-failed'`.
3. El dispositivo entró entonces en **recovery stock** (`recovery_b`, kernel stock) y el usuario vio el recovery de Xiaomi con “Couldn't mount filesystem”. El recovery no fue un fallback del bootloader ante una imagen inválida, sino la consecuencia del fallo de init de Android del kernel Fase 1.
4. El fallo, por tanto, es de **compatibilidad de entorno/recursos del kernel personalizado con Android stock** (módulos GKI bajo `/system_dlkm` versionados por release stock y export trimming de UTF-8), **no** de `fastboot boot`, formato de imagen, AVB o ausencia de ramdisk/cmdline.

---

## 1. `flash.sh --test` y herramientas de empaquetado del port Arch

### 1.1 `flash.sh --test`

Archivo: `/tmp/opencode/archpad/flash.sh` (44 líneas; commit del repo `623f982`). Comportamiento relevante:

- Comprueba `product == yupei`, `unlocked == yes`; obtiene `current-slot` pero en `--test` no exige slot concreto.
- `--test` requiere que exista `$OUT/boot-test.img` y ejecuta únicamente:
  ```bash
  fb boot "$OUT/boot-test.img"   # fastboot boot "$OUT/boot-test.img"
  ```
  No hace `fastboot flash`, `erase`, `set_active` ni toca particiones.
- No existe un `getvar` que exponga “fastboot boot soportado”; el script asume el soporte y el usuario debe confirmar.
- El flasheo normal (`flash.sh` sin `--test`) sí haría `flash vbmeta` (stock), `boot`, `init_boot` y `userdata`; **no se usó ni se usará en esta fase**.

### 1.2 `tools/mkimages.sh` (empaquetado de imágenes del port)

`/tmp/opencode/archpad/tools/mkimages.sh`:

```bash
hdr=$(arg header_version); osv=$(arg os_version); ospl=$(arg os_patch_level)
[ "$hdr" = 4 ] || exit 1
ver=(); [ -n "$osv" ] && ver+=(--os_version "$osv"); [ -n "$ospl" ] && ver+=(--os_patch_level "$ospl")
CMDLINE="firmware_class.path=/vendor/firmware_mnt/image printk.devkmsg=on loglevel=7 ${EXTRA_CMDLINE:-}"

mkbootimg --header_version 4 "${ver[@]}" --kernel "$OUT/Image" --cmdline "$CMDLINE" -o "$OUT/boot.img"
mkbootimg --header_version 4 "${ver[@]}" --ramdisk "$OUT/initramfs.cpio.lz4" -o "$OUT/init_boot.img"
mkbootimg --header_version 4 "${ver[@]}" \
    --kernel "$OUT/Image" --ramdisk "$OUT/initramfs.cpio.lz4" \
    --cmdline "yupei.debug $CMDLINE" -o "$OUT/boot-test.img"
```

Observaciones:

- El `boot-test.img` del port **sí incluye ramdisk propio** (`initramfs.cpio.lz4`, LZ4 legacy) y **cmdline no vacío** (`yupei.debug firmware_class.path=/vendor/firmware_mnt/image printk.devkmsg=on loglevel=7`), además de su `Image`.
- `os_version`/`os_patch_level` se pasan solo si `STOCK/boot.args` (salida de `unpack_bootimg --format mkbootimg`) los trae no vacíos; el comentario del script indica que Xiaomi los deja sin valor (0) en `boot.img`.
- No añade footer AVB ni firma AVB. `mkbootimg --header_version 4` genera header v4 con `signature_size=0` y sin AVB.
- `initramfs/build-initramfs.sh`: LZ4 legacy (`lz4 -l -12 --favor-decSpeed`) con `/init` busybox; en el port `init_boot` lleva ese ramdisk y `boot.img`/`boot-test.img` solo kernel (más ramdisk en `boot-test`).
- `docs/PORTING.md` (§ “Bring-up order”, `./flash.sh --test`, y “Lessons from bring-up” punto 3): documenta que `fastboot boot` se usó en `yupei`, que **toma la ramdisk de `init_boot`** y que “solo sustituye el kernel”; también que el bootloader con `vbmeta` stock y desbloqueado acepta imágenes sin firmar. El punto 2 advierte que el bootloader Xiaomi rechaza imágenes si `vbmeta` se flashea con verificación desactivada (no aplica aquí: `vbmeta` intacto).

### 1.3 Herramientas de análisis usadas en esta fase

No había `mkbootimg`/`avbtool` instalados en el host; se escribió un inspector propio de solo lectura (`/tmp/opencode/kbuild/analysis/phase2.1/bootimg_inspect.py`) que parsea `boot_img_hdr` v4, localiza bloques `AVB0`/footer `AVBf`, calcula SHA-256 por componente y compara imágenes byte a byte. No modifica ninguna imagen original.

---

## 2. Comparación binaria de las imágenes de arranque

### 2.1 `boot_b.img` global original (backup `recovery-global-OS4.0.2.0/boot_b.img`)

| Campo | Valor |
|---|---|
| Archivo | 100 663 296 B (`0x6000000`), SHA-256 `ccea0a19ddcd0e245f376a197dfa2191f9722ab5a14aec3d26dd8d3e4590f2aa` |
| Header | `ANDROID!`, v4, `header_size=1584`, page 4096, `header_sha256=83883acf1055535e05d25f8da1038c4c1772149b7fd409e12a8d27cc7db6e47a` |
| `kernel_size` | 36 801 024 B (`0x02318a00`); kernel en offset 4096 (stub arm64 PE/Image) |
| `kernel_sha256` | `1073400e04a4cf94871b40a230b42af0078ff3f07aa6a52bff0469f0c127195b` |
| `ramdisk_size` | 0 |
| `os_version` | 0 |
| `cmdline` | vacío |
| `signature_size` | 0 |
| `reserved` | `[0,0,0,0]` |
| Fin del payload kernel + padding | offset `0x231a000` = 36 806 656 B (hay 1536 B de padding de página tras el kernel) |
| AVB embebido | `AVB0` en `0x231a000` (36 806 656), `0x231a8c0` (36 808 896), `0x231e000` (36 823 040); footer `AVBf` en offset 100 663 232 (últimos 64 B) |
| Footer AVB | versión 1.0, `original_image_size=0x231e000` (36 823 040), `vbmeta_offset=0x231e000`, `vbmeta_size=0x980` (2432 B) |

`vbmeta_b` de partición (backup): 131 072 B, SHA-256 `52f4ae7f43b70ebb4ebe616ac76c3675e762ab5932387e981c470e61a70174af`, `AVB0` avbtool 1.4.0, con bloques/hashes de `boot`, `recovery`, `init_boot`, `dtbo`, `vendor_boot`, etc. No se ha tocado.

### 2.2 Nuestro `boot-test.img` de Fase 2

`/tmp/opencode/kbuild/analysis/phase1/ramboot/boot-test.img`:

| Campo | Valor |
|---|---|
| Archivo | 36 282 368 B (`0x229a000`), SHA-256 `1be5b4655004ed7bc6d35dfd5f8a3e15d2b6a08cb15cfd2eed1f91739ebd6288` |
| Header | v4, `header_size=1584`, page 4096, `header_sha256=97c009445a62b66d6c82df8436ab1152e30370a06753aca8ab728963a827869d` |
| `kernel_size` | 36 276 736 B; único cambio de cabecera frente al stock: offsets 8–11 (`kernel_size`) |
| `kernel_sha256` | `0778c046bd89b92f0b5b66eeab05c217cbb56e10bca79c097f74f7c6383a2bfa` (igual al `Image` Fase 1) |
| `ramdisk_size` / `cmdline` / `os_version` / `signature_size` | 0 / vacío / 0 / 0 |
| Padding | 1536 B de ceros tras el kernel hasta página |
| AVB | **0 bloques `AVB0`, sin footer `AVBf`** |

### 2.3 Imagen de control B: kernel stock con nuestro método exacto sin AVB

`/tmp/opencode/kbuild/analysis/phase2.1/control/control-B-stock-kernel-repacked-noavb.img`:

- Generada con el mismo método: header original copiado y payload de kernel stock; como el kernel stock conserva su tamaño, la cabecera es **idéntica** a la stock (`header_sha256=83883acf...`, `kernel_size=36 801 024`, `ramdisk_size=0`, `cmdline=0`, `os_version=0`, `signature_size=0`).
- Tamaño 36 806 656 B (`0x231a000`), SHA-256 `95da7490cec3d90e621c6ffb6c8eb4cc0833981e73ca8eff65ae33707e551d7f`.
- `kernel_sha256 = 1073400e...` (kernel stock).
- **0 bloques `AVB0` y sin footer `AVBf`**. Es exactamente el prefijo de 36 806 656 B de `boot_b.img` (idéntico byte a byte a los primeros `0x231a000` B del stock; la diferencia con el stock son solo los bloques AVB embebidos + footer + relleno hasta 96 MiB).
- Cabe en `boot_b` (96 MiB, `partition-size:boot_b=0x6000000`).

### 2.4 Imagen de control A: `boot.img` stock original intacto

`/tmp/opencode/kbuild/analysis/phase2.1/control/control-A-stock-intact.img`:

- Copia exacta byte a byte de `boot_b.img` original (y de `/home/lucas/yupei-backup/stock-4.0.2.0/boot.img`).
- 100 663 296 B, SHA-256 `ccea0a19ddcd0e245f376a197dfa2191f9722ab5a14aec3d26dd8d3e4590f2aa`.
- Conserva header v4, kernel stock, sin ramdisk, `cmdline` vacío, AVB embebido y footer AVB intactos (no se modifica nada).

### 2.5 Estructura esperada del `boot-test.img` del port Arch (referencia)

Sin un artefacto `out/boot-test.img` de Arch presente en el host (el directorio `out/` no existe), la estructura se deduce del script exacto:

- Header v4 (`ANDROID!`, `header_version=4`, `header_size=1584`, page 4096), `os_version`/`os_patch_level` 0 si `STOCK/boot.args` está vacío, `signature_size=0`.
- `kernel_size = tamaño(Image Arch)`, `ramdisk_size = tamaño(initramfs.cpio.lz4) > 0`.
- `cmdline = "yupei.debug firmware_class.path=/vendor/firmware_mnt/image printk.devkmsg=on loglevel=7"`.
- Layout: header 4096 B → kernel → padding a página → ramdisk LZ4 legacy → padding a página (si procede); **sin bloques AVB0 ni footer AVBf**.
- Diferencias frente a nuestro `boot-test.img`: (a) `ramdisk_size > 0` y payload de ramdisk presente; (b) `cmdline` no vacío; (c) distinto kernel/tamaño; (d) mismo header v4/page/signature_size=0/no AVB.

**Conclusión de formato:** el bootloader global `OS4.0.2.0` aceptó y ejecutó una imagen v4 sin AVB, sin ramdisk, con `cmdline` vacío y padding correcto (evidencia: `download:0229a000`/`boot` + oops 187 con `6.6.118-4k #11`). Por tanto **no requiere** ramdisk, cmdline, footer AVB ni metadatos adicionales para `fastboot boot` en esta imagen v4; el fallo no fue de formato. No se ha probado aún `control-A`/`control-B` mediante `fastboot boot` (pendiente de confirmación).

---

## 3. Diferencias global `OS4.0.2.0` vs china `OS4.0.5.0` (análisis de solo lectura)

Se extrajeron de la ROM china (separada en `/tmp/opencode/kbuild/analysis/phase2.1/china-4.0.5.0/`, sin mezclarla con el dispositivo ni backups globales) `boot.img`, `vendor_boot.img`, `init_boot.img`, `vbmeta*.img`, `uefi.elf`, `abl.elf`, etc.

| Elemento | Global `OS4.0.2.0.XPZMIXM` (device/backups) | China `OS4.0.5.0.XPZCNXM` (ROM separada) |
|---|---|---|
| `boot.img` tamaño | 100 663 296 B | 100 663 296 B |
| Header `boot.img` | v4, `header_sha256=83883acf...`, `kernel_size=36 801 024`, ramdisk 0, os_version 0, cmdline vacío, AVB0 en `0x231a000`/`0x231a8c0`/`0x231e000`, `vbmeta_size=2432` | **misma cabecera exacta** (`header_sha256=83883acf...`), mismo `kernel_size`/layout/offsets AVB0, `vbmeta_size=2368` (2432→2368 por diferencia de contenido) |
| Kernel payload | `6.6.118-android15-8-g0908354dac1b-ab16143355-4k` (`0908354…`, SHA kernel `1073400e…`) | `6.6.118-android15-8-gc4127a25dcf3-ab15863337-4k` (`c4127a25…`, SHA kernel `3ccbdb1b…`) |
| `vendor_boot.img` | 100 663 296 B, SHA `5cfc1d84…`, fingerprint `OS4.0.1.1.XPZMI` (base global), ramdisk 37 805 849 B, cmdline `…swinfo.fingerprint=…OS4.0.1.1.XPZMI…`, bootconfig 204 B | 100 663 296 B, SHA `de5042a2…`, fingerprint `OS4.0.5.0.XPZCN`, ramdisk 37 700 385 B, cmdline añade **`lz4asm.support=1`** además de fingerprint `OS4.0.5.0.XPZCN` |
| UEFI/ABL | `UEFI Ver 6.0.261118.BOOT.MXF.2.5.1-00265-PAKALA-1.104421.2`, `Build Info 64b Nov 18 2026 16:25:48` (logfs/blackbox); `Fastboot Build Info Nov 13 2026 01:26:51`; `Loader Build Info Nov 13 2026 01:27:46`; firmware zip `firmware-4.0.2.0.zip` extraído a `global-firmware/` (abl/uefi/xbl/hyp etc.) | `uefi.elf` mismo `QC_IMAGE_VERSION_STRING=BOOT.MXF.2.5.1-00265-PAKALA-1.104421.2`, build **Sep 13 2026** (versión de código base común; fecha y firma distintas) |
| `vbmeta.img`/`vbmeta_b` | backup de partición 131 072 B SHA `52f4ae7f…`, AVB0 avbtool 1.4.0, incluye descriptors de `boot/recovery/init_boot/dtbo/vendor_boot/...` | `vbmeta.img` 12 288 B SHA `5185835f…`, AVB0 avbtool 1.4.0; `vbmeta_system.img` 4 096 B; **no usar en global** |
| `init_boot.img` | backup `init_boot_b` 8 MiB SHA `1a866ddb…`, ramdisk 2 301 929 B LZ4 legacy | 8 MiB, SHA `6b4ebe41…`, header v4, `ramdisk_size=0x2773bb` (2 584 507 B), distinto contenido |

**Mecanismo `fastboot boot`:** ambos UEFI comparten base `BOOT.MXF.2.5.1-00265-PAKALA-1.104421.2`; la diferencia es fecha de build y contenido de ROM, no un mecanismo distinto de `fastboot boot`. En global `OS4.0.2.0`, el UEFI aceptó `download:0229a000` + `boot` y transfirió control al kernel descargado (oops 187 con Fase 1). En china `OS4.0.5.0`, `PORTING.md` documenta que `flash.sh --test` con imagen v4 sin AVB arrancó HyperOS con su kernel. Por tanto **no hay evidencia de que la ROM global carezca de `fastboot boot` ni de que exija AVB/ramdisk/cmdline**; las imágenes chinas global/china no son intercambiables (kernel, vendor_boot cmdline/fingerprint, vbmeta y AVB son distintos), y no se ha usado ninguna en la tablet global.

---

## 4. Evidencia de los registros persistentes (solo lectura)

Carpeta de análisis: `/tmp/opencode/kbuild/analysis/phase2.1/`; hashes en `SHA256SUMS.logs`.

### 4.1 `blackbox` (UEFI/ABL + bootmonitor; 164 MiB)

- Copia de solo lectura `blackbox.bin` SHA-256 `b00ce79303caf5708f5d4899f09cda78dca0692b80b5c46af77fb589ff71ceb7`, extraída con `su -c cat /dev/block/by-name/blackbox` (sin escritura).
- Registro del intento (offset 25 238 631 en `blackbox.bin`):
  - `KeyPress:0, BootReason:2`; `Fastboot=1, Recovery:0`; `Launching fastboot`; `Fastboot Build Info: Nov 13 2026 01:26:51`.
  - `Handling Cmd: download:0229a000` → `Download Finished` → `Handling Cmd: boot`.
  - `Loaded Partition` del intento: `countrycode`, `dtbo`, `init_boot`, `pvmfw` (no `boot`/`recovery` porque el boot viene de la imagen descargada); `Load Image boot_b total time: 1 ms` (frente a ~30 ms al leer partición real).
  - `Bootmode - normal`, `BootIndex is 194`, `bootmonitor.bootmode=normal`.
- Otros registros UEFI en `blackbox`/`logfs`: recovery (Bootmode recovery, `Boot command: boot-recovery`), fastboot con getvars y `reboot`, arranque normal stock `6.6.118-android…` (boot_index 197→198, actual). `logfs.bin` (8 MiB, SHA `6d0fff8a…`) contiene el log de UEFI/XBL de esos arranques (`UEFI Ver 6.0.261118…`, `vbmeta_b`, `avb_slot_verify … init_boot_b Hash of data does not match digest` por Magisk/init_boot no firmado en recovery, `VB2 boot state orange`, etc.).

### 4.2 `oops`/`mtdoops` (Last KMSG persistente; 16 MiB)

- Copia de solo lectura `oops.bin` SHA-256 `bcb88c843c0251de2bc0a34f16d3c6f262dbed292673cf0de7963a58e7d78ced`.
- Registro **Oops_Index 187 / Boot_Index 194** (`offset 4 194 347`), `LOG TYPE:LAST KMSG`, `BOOT MODE: normal`; contiene el arranque de Fase 1:
  - `CPU: 4 PID: 111 Comm: init Tainted: G C O 6.6.118-4k #11 880da1a0d1c528c0bda913b5e604d932871cae0a`.
  - `magiskinit: First Stage Init`, `init first stage started!`, `magiskinit: Second Stage Init`, `init first stage completed!`.
  - `gki.modprobe`: intenta `gzvm.ko` desde `/system_dlkm/lib/modules/6.6.118-android15-8-g0908354dac1b-ab16143355-4k/kernel/arch/arm64/geniezone/gzvm.ko` → `Failed to insmod … Permission denied` → servicio termina; no se cargan los 78 módulos de `system_dlkm`.
  - `btpower: Unknown symbol rfkill_alloc/init_sw_state/register/destroy/unregister`; `cfg80211: Unknown symbol rfkill_*`.
  - F2FS: `F2FS-fs (dm-62): Image doesn't support compression`; `can't mount with superblock charset: utf8-12.1.0 not supported by the kernel. flags: 0x0.`; `vold: __mount(source=/dev/block/mapper/userdata,target=/data,type=f2fs)=-1 … Invalid argument`.
  - `init: fs_mgr_mount_all suggested recovery, so wiping data via recovery with prompt.: Invalid argument`; `init: Rebooting into recovery`; `Rebooting into recovery`; `init: Service vold has 'reboot_on_failure' option and failed, shutting down system.`; `Got shutdown_command 'reboot,vold-failed'`.
- `oops` 188–190 (boot_index 195–197, recovery): kernel stock, `magiskinit: Charger mode or ramdisk is recovery, abort`, `BOOT MODE:recovery`; confirman el recovery stock posterior. No hay pánico del kernel Fase 1.

### 4.3 `pstore`/`ramoops` (advertencia de limitación)

- `console-ramoops-0`/`pmsg-ramoops-0` (en `analysis/phase2/`) muestran el arranque de **recovery stock** (`bootmonitor.bootmode=recovery`, `Boot command: boot-recovery`, `magiskinit … ramdisk is recovery, abort`), no el de Fase 1: pstore fue sobrescrito por los arranques de recovery posteriores.
- De DT/ramoops en el dispositivo: región reservada `ramoops@a3500000` (`reg=0xa3500000 size=0x400000`, 4 MiB), `console-size=2 MiB`, `pmsg-size=2 MiB`, `record-size=0`, `mem_type=0`; `pstore` no debe ser la única fuente para un fallo temprano si luego se reinicia en recovery.
- Por el contrario `oops`/`mtdoops` (`block2mtd=/dev/block/by-name/oops,2MiB`, `mtdoops.record_size=2097152`, `dump_oops=1`, `printk.always_kmsg_dump=1`) **sí conservó** el Last KMSG de Fase 1 en el slot `oops`.

### 4.4 Bootmonitor / Gunyah

- `bootmonitor.ko` (vendor_dlkm) parámetros: `bootmonitor.blackbox=1001`, `bootmonitor.bootmode=normal/recovery`, `bootmonitor.devname=/dev/block/by-name/blackbox`, fingerprint `OS4.0.1.1.XPZMI`; escribe blackbox a los ~30 s; en el arranque Fase 1 falló a 3,8 s, por lo que el slot de blackbox conserva log UEFI del intento pero el log de kernel de ese slot puede ser de un arranque anterior; **oops 187 es la fuente correcta del Last KMSG de Fase 1**.
- Gunyah: no hay error de hipervisor en el arranque Fase 1 ni en el análisis; en recovery/pstore aparece `gunyah_rsc_mgr … RM rejected message 5600000a. Error: 3` / `gh_rm_vm_auth_image: VM_AUTH_IMAGE failed with err: -1` como parte del arranque stock/recovery (mismo tipo de mensajes presentes en arranques stock; no es causa del fallo de Fase 1). No se ha escrito en `rawdump`/`blackbox`/`minidump`.

### 4.5 Root cause técnico detallado de Fase 1

1. **`rfkill` no cargado**:
   - `/vendor/bin/system_dlkm_modprobe.sh` recorre `/system_dlkm/lib/modules/*` (solo existe el directorio con release stock `6.6.118-android15-8-g0908354dac1b-ab16143355-4k`), lee `modules.load` (primer módulo: `kernel/arch/arm64/geniezone/gzvm.ko`; línea 63: `kernel/net/rfkill/rfkill.ko`).
   - Si `modprobe` del **primer** módulo falla, hace `echo "modprobe first module failed! skip!"; continue` y **no carga ninguno** de los 78 módulos del directorio.
   - En Fase 1 `gzvm.ko` falla con `Permission denied` (el módulo está construido para el release stock `6.6.118-android15-…-4k`; nuestro `uname -r` es `6.6.118-4k`; además la firma/clave del módulo GKI no coincide con la del kernel personalizado). Consecuencia: `rfkill.ko` no se carga y `btpower`/`cfg80211` fallan por símbolos `rfkill_*` ausentes. (Aunque `rfkill` no es lo que impidió montar `/data`, es un fallo real de conectividad a corregir.)
2. **`utf8_data_table` recortado por `CONFIG_TRIM_UNUSED_KSYMS`**:
   - `phase1.config`: `CONFIG_UNICODE=y`, `CONFIG_F2FS_FS=y`, **`CONFIG_TRIM_UNUSED_KSYMS=y`**, `CONFIG_UNUSED_KSYMS_WHITELIST="abi_symbollist.raw"`.
   - `src/abi_symbollist.raw` (5 555 líneas) no contiene `utf8_data_table` ni `utf8_data_table_new`.
   - `phase1.symvers` (4 274 exports) no contiene `utf8_data_table`; `phase1.System.map` no tiene `__ksymtab_utf8_data_table` (solo `utf8_data_table` como símbolo local de datos).
   - El kernel stock sí muestra en `/proc/kallsyms`: `__ksymtab_utf8_data_table`, `__ksymtab_utf8_data_table_new`, `utf8_data_table`, `utf8_data_table_new`. `fs/unicode/utf8-core.c: utf8_load()` usa `symbol_request(utf8_data_table)`; al no existir la exportación, devuelve `-EINVAL`; F2FS no monta el sistema de archivos con `charset=utf8-12.1.0`, falla `/data`, y `vold` dispara `reboot,vold-failed` → recovery.
   - Evidencia reproducible: `grep -n "utf8_data_table" analysis/phase1/phase1.System.map analysis/phase1/phase1.symvers src/abi_symbollist.raw` (ausente en symvers/whitelist; ausente `__ksymtab_*` en System.map) vs `/proc/kallsyms` stock (presente `__ksymtab_*`).

**Corrección necesaria para Fase 2.2 (no ejecutada ahora):** preservar las exportaciones `utf8_data_table`/`utf8_data_table_new` (añadirlas a la whitelist de símbolos no recortados o desactivar selectivamente el trimming para esas exportaciones) y resolver la carga de módulos GKI (`rfkill.ko`, etc.) sin modificar particiones: p. ej. que el release/vermagic/firma permita cargar `system_dlkm` stock o empaquetar los módulos GKI compatibles en la ramdisk de prueba; no se recompila hasta que el usuario lo autorice y se valide el plan.

---

## 5. Pruebas de control preparadas (pendientes de confirmación individual)

Ubicación: `/tmp/opencode/kbuild/analysis/phase2.1/control/`; hashes en `control/SHA256SUMS.controls`.

| Prueba | Imagen | SHA-256 | Tamaño | Contenido |
|---|---|---|---|---|
| **A** | `control-A-stock-intact.img` | `ccea0a19ddcd0e245f376a197dfa2191f9722ab5a14aec3d26dd8d3e4590f2aa` | 100 663 296 B | Copia exacta de `boot_b.img` stock original con AVB embebido/footer intactos |
| **B** | `control-B-stock-kernel-repacked-noavb.img` | `95da7490cec3d90e621c6ffb6c8eb4cc0833981e73ca8eff65ae33707e551d7f` | 36 806 656 B | Kernel stock + header stock v4 + padding, **sin ramdisk, cmdline vacío, sin AVB**; idéntico byte a byte al prefijo `0x231a000` del stock |

- `bootimg_inspect.py` confirmó para A: `kernel_size=36 801 024`, `ramdisk_size=0`, `os_version=0`, `header_version=4`, `signature_size=0`, 3 bloques `AVB0`, footer AVB v1.0, `original_image_size=0x231e000`, `vbmeta_size=2432`.
- Para B: `kernel_size=36 801 024`, `ramdisk_size=0`, `cmdline=""`, `signature_size=0`, `avb0_count=0`, `avbf_footer_offset=null`.
- `diff` A vs B: `common=36 806 656`, `differing_bytes=0`; A añade 0x231a000...0x6000000 (AVB embebido/footer/relleno) que B no incluye.
- Hipótesis a contrastar (sin ejecutar aún):
  - **A** debe arrancar Android stock normal con `uname -r=6.6.118-android15-8-g0908354dac1b-ab16143355-4k`; confirma que `fastboot boot` de una imagen stock intacta funciona en global `OS4.0.2.0` y sirve de línea base.
  - **B** debe arrancar el mismo kernel stock si el bootloader no exige AVB/ramdisk/cmdline; si B también arranca, confirma que nuestro método de empaquetado sin AVB es aceptado por el bootloader y que el fallo de Fase 2 no era de formato/AVB. Si B no arrancara, aislaría la influencia de AVB/metadatos con kernel stock (no esperado según la evidencia de oops 187).
- **Instrucciones de seguridad para cada prueba (no ejecutadas):**
  1. Antes de cada `fastboot boot`, capturar estado Android, `getprop`, hashes de `boot_b/init_boot_b/vendor_boot_b/dtbo_b/vbmeta_b/recovery_b` y confirmar contra backups.
  2. Entrar en fastboot (`adb reboot bootloader`), verificar `product=yupei`, `current-slot=b`, `unlocked=yes`; **nunca** ejecutar `fastboot flash/erase/set_active`.
  3. Ejecutar solo `fastboot boot <imagen>` tras confirmación explícita del usuario para esa prueba concreta.
  4. Tras el arranque, verificar `adb state=device`, `sys.boot_completed=1`, `uname -r`, SistemaUI/launcher, y hashes de particiones; documentar resultado en este informe.
  5. Si algo falla, no flashear: usar reinicio manual / leer `oops`/`blackbox`; mantener slot `_b` y `vbmeta` intactos.
- **Estado previo a controles (capturado 2026-12-17T15:59:51Z, sin test ejecutado):** Android normal, `sys.boot_completed=1`, `OS4.0.2.0.XPZMIXM`, slot `_b`, `uname -r=6.6.118-android15-8-g0908354dac1b-ab16143355-4k` (stock), `SystemUI/launcher` pid `3862 3871`, pantalla `2136x3200`. Hashes pre-control actuales:
  - `boot_b` `ccea0a19…f2aa` ✅ = backup
  - `init_boot_b` `1a866dbb…d9cd` ✅
  - `vendor_boot_b` `5cfc1d84…b0d7` ✅
  - `dtbo_b` `1da7f147…5492` ✅
  - `vbmeta_b` `52f4ae7f…174af` ✅
  - `recovery_b` `acb13096…fdd5` (referencia; no modificada en estas pruebas)

---

## 6. Diagnóstico temprano antes de que Linux inicialice pstore

Lecciones reproducibles de este caso:

1. **`oops`/`mtdoops` es la fuente primaria para fallos tempranos**: `block2mtd` sobre `/dev/block/by-name/oops` (2 MiB por registro), `mtdoops.dump_oops=1`, `printk.always_kmsg_dump=1`; conservó el Last KMSG de Fase 1 (oops 187) pese a que `pstore` fue sobrescrito por recovery. Leer `oops` inmediatamente tras cualquier fallo y antes de futuros arranques.
2. **`blackbox`/UEFI log + `logfs`**: `blackbox` (164 MiB) conserva logs UEFI de los últimos arranques (handling Cmd, download, boot, AVB/boot state); `logfs` (8 MiB) guarda el log de XBL/UEFI; útiles para distinguir rechazo del bootloader de fallo de kernel. Ojo: el log de kernel que bootmonitor escribe en `blackbox` solo se completa tras ~30 s; si el sistema muere antes (3,8 s en Fase 1), ese bloque puede contener log de un arranque anterior. No asumir que el kernel log adyacente a un UEFI log pertenece al mismo boot sin comprobar `Tainted`/versión.
3. **`pstore`/`ramoops`**: región reservada 4 MiB (`0xA3500000`, console 2 MiB, pmsg 2 MiB); se sobrescribe con cada arranque (recovery incluido). Útil si se lee antes de reiniciar en recovery, pero no suficiente para fallos que acaban en recovery.
4. **Diagnóstico antes de pstore init**: añadir a la cmdline de una imagen de prueba `earlycon`/`keep_bootcon`/`printk.always_kmsg_dump` y, si hay acceso UART, `earlycon=msm_geni_serial,0x898000` (el cmdline actual usa `console=ttynull`); habilitar `loglevel=7`/`printk.devkmsg=on` como en el port. Para este dispositivo sin serial, la combinación `oops` (mtdoops) + `blackbox`/`logfs` ya permitió reconstruir el fallo sin añadir cmdline; en futuras imágenes de prueba se puede añadir `earlycon` solo si se justifica y sin alterar particiones.

---

## 7. Comandos reproducibles / artefactos

- Inspector de imágenes: `/tmp/opencode/kbuild/analysis/phase2.1/bootimg_inspect.py` (`boot`, `vendor`, `diff`).
- Inspección: `python3 bootimg_inspect.py boot /home/lucas/yupei-backup/recovery-global-OS4.0.2.0/boot_b.img /tmp/opencode/kbuild/analysis/phase1/ramboot/boot-test.img /tmp/opencode/kbuild/analysis/phase2.1/china-4.0.5.0/.../boot.img`.
- Logs persistentes: `blackbox.bin`, `logfs.bin`, `oops.bin` (lectura con `adb exec-out "su -c 'cat /dev/block/by-name/...'"`), `SHA256SUMS.logs`.
- Extractos read-only de dispositivo: `device-rc/` (`system_dlkm_modprobe.sh`, `vendor_modprobe.sh`, `init.qti.kernel.rc`, etc.), `device-dmesg-ramoops.txt`, `device-bootmonitor-info.txt`, `device-oops-blackbox-scan.txt`, `by-name-list.txt`, `partition-hashes-pre-test.txt`, `partition-hashes-pre-control.txt`, `pre-control-android-state.txt`, `system_dlkm-modules-info.txt`.
- Firmware global (solo análisis): `global-firmware/firmware-update/{abl.img,uefi.img,xbl.img,...}` (`SHA256SUMS.global-fw`).
- ROM china separada (solo análisis): `china-4.0.5.0/.../images/{boot.img,vendor_boot.img,init_boot.img,vbmeta*.img,uefi.elf,abl.elf,...}` (`SHA256SUMS.china`).
- Controles: `control/control-A-stock-intact.img`, `control/control-B-stock-kernel-repacked-noavb.img`, `control/controls-inspect.json`, `control/SHA256SUMS.controls`.
- Fase 2 anterior: `../phase2/console-ramoops-0.txt`, `../phase2/pmsg-ramoops-0.txt`; Fase 1: `/tmp/opencode/kbuild/analysis/phase1/` (Image, phase1.config, phase1.symvers, phase1.System.map, core_hashes.txt).

## 8. Hipótesis y veredicto

| Hipótesis | Estado | Evidencia |
|---|---|---|
| H1: el bootloader de `OS4.0.2.0` rechaza `boot.img` sin AVB/estructura y cae a recovery | **Refutada** para este caso | `download:0229a000` + `boot`; kernel Fase 1 ejecutado (`oops` 187) y recuperado `avb_slot_verify` con boot state orange; la imagen no tenía AVB/ramdisk/cmdline |
| H2: falta de ramdisk/cmdline/padding/metadatos específicos impidió arrancar | **Refutada** | El bootloader ejecutó el kernel v4 sin ramdisk y cmdline vacío; el fallo ocurrió en userspace Android por módulos/F2FS. (El formato v4 con page 4096 y padding correcto es necesario, y se cumplió.) |
| H3: fallo temprano del kernel Fase 1 antes de pstore | **Parcialmente cierta, precisada** | Sí hubo fallo de Android a ~3,8 s (no del cargador), pero no antes de pstore/init: kernel y init arrancaron; causa concreta `rfkill`/módulos GKI y `utf8_data_table` recortado → `vold-failed` → `reboot into recovery` |
| H4: AVB/vbmeta del dispositivo bloquea `fastboot boot` | **Refutada** | `vbmeta` stock intacto; estado orange; imagen descargada ejecutada; no se modificó AVB |
| H5: diferencia de mecanismo `fastboot boot` global 4.0.2 vs china 4.0.5 | **No hay evidencia de diferencia bloqueante** | Misma base UEFI `BOOT.MXF.2.5.1-00265-PAKALA-1.104421.2`; global aceptó y ejecutó kernel descargado; port documenta éxito en china; cabeceras `boot.img` idénticas; difieren fechas/fingerprints/kernel/vbmeta |

**Conclusión Fase 2.1:** `fastboot boot` en global `OS4.0.2.0` **funciona y ejecutó el kernel Fase 1**; el fracaso observable (recovery con “Couldn't mount filesystem”) fue causado por el kernel personalizado al no poder cargar `system_dlkm` (`rfkill.ko` saltado por fallo de `gzvm.ko`) y al no poder montar `/data` F2FS (`utf8-12.1.0`) porque `utf8_data_table` fue recortado por `CONFIG_TRIM_UNUSED_KSYMS`/whitelist. Las imágenes de control A/B están listas; **no se ejecutará ninguna hasta recibir confirmación individual del usuario para cada `fastboot boot`**.
