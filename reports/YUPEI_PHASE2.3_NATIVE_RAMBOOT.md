# YUPEI_PHASE2.3_NATIVE_RAMBOOT — Sonda de prioridad de ramdisk (`fastboot boot`)

**Dispositivo:** Xiaomi Pad 8 (`yupei`, SM8735P), HyperOS global `OS4.0.2.0.XPZMIXM`, slot activo `_b`, bootloader desbloqueado (`ro.boot.verifiedbootstate=orange`, `ro.boot.flash.locked=0`, `ro.boot.vbmeta.device_state=unlocked`).
**Fecha de la prueba:** 2026-12-17, `fastboot boot` iniciado a las `16:35:37Z`.
**Imagen probada:** `/tmp/opencode/kbuild/analysis/phase2.2/phase2.2-probe-ramdisk.img` (kernel Fase 1 `6.6.118-4k #11` + ramdisk BusyBox propio con `/init` + cmdline `rdinit=/init loglevel=7 printk.always_kmsg_dump=1 yupeilinux.marker=phase2.3.native.ramboot`).

**Resultado real:** **FALLO de la sonda.** `fastboot boot` fue aceptado y **sí ejecutó nuestro kernel Fase 1**, pero **ABL ignoró por completo el ramdisk incluido en `boot.img`**: el kernel descomprimió únicamente los ramdisks de `init_boot_b` (Magisk) y `vendor_boot_b`, ejecutó `magiskinit`/init de Android y volvió a fallar a los ~4,4 s por el mismo motivo conocido (F2FS `utf8-12.1.0` no soportado → `vold` falla → `reboot,vold-failed` → recovery stock). **Nuestro `/init` y su marcador exclusivo nunca se ejecutaron**; no apareció USB NCM ni shell nativa; no se alcanzó Debian. Las particiones permanecen intactas y el dispositivo está de vuelta en Android global normal.

---

## 1. Validación previa

### 1.1 Manifiesto de artefactos

`/tmp/opencode/kbuild/analysis/phase2.2/SHA256SUMS.phase2.2`: **13/13 OK** tras regenerar la sonda (ver §2). Incluye:

| Artefacto | SHA-256 |
|---|---|
| `initramfs-busybox.cpio.lz4` (LZ4 legacy, tras correcciones) | `7485b4382cb4770cbbebbc3154b7e6c6fb89cc16cf950ab8b8d53c1d5ff633c0` |
| `phase2.2-probe-ramdisk.img` (probada) | `a34f40dab0e3d6b59bacb655896b8141f58be8bebb935d115f9e75ac13780f83` |
| `build/init` | `c3a8ffe6572485b7cbadbf50d0c2bfc70e61e3ae6261b524c89c11079d42f7f8` |
| `build/build_probe.py` | `4badea03ddd775a3b2ce809f3dd353931a18d4cf1176dbfcfcd0a93a394afa40` |
| `debian-trixie-rootfs.tar.gz` (sin cambios) | `997bb71721a254772d536ab6b81b6713af6e3734585acd3140b4a7527a2b70ce` |

Backups globales `/home/lucas/yupei-backup/recovery-global-OS4.0.2.0/SHA256SUMS`: **5/5 OK**.

### 1.2 Estado del dispositivo (pre-prueba, `16:34:49Z`)

- `ro.product.device=yupei`, `ro.build.version.incremental=OS4.0.2.0.XPZMIXM`, `ro.boot.slot_suffix=_b` (slot activo B).
- `ro.boot.verifiedbootstate=orange`, `ro.boot.flash.locked=0`, `ro.boot.vbmeta.device_state=unlocked`.
- `sys.boot_completed=1`, kernel stock `6.6.118-android15-8-g0908354dac1b-ab16143355-4k`, `mtdoops.boot_index=198`.

### 1.3 Hashes de particiones originales antes de la prueba

Leídos en la tablet con `su -c sha256sum` (sin escritura); coinciden exactamente con los backups y con la captura previa de Fase 2.2:

| Partición | SHA-256 pre-prueba | = backup |
|---|---|---|
| `boot_b` | `ccea0a19ddcd0e245f376a197dfa2191f9722ab5a14aec3d26dd8d3e4590f2aa` | ✅ |
| `init_boot_b` | `1a866dbbf009e5401c1d6ed1b4d4fb80dba0e2e675e4ddf9cc94537be598d9cd` | ✅ |
| `vendor_boot_b` | `5cfc1d847391f2457f8f33227e0b5429e635fb66284f926dbc8eae77c260b0d7` | ✅ |
| `dtbo_b` | `1da7f147f9ac524cc6febd636af4fb6d7932e44c5afdb37cd98b592815505492` | ✅ |
| `vbmeta_b` | `52f4ae7f43b70ebb4ebe616ac76c3675e762ab5932387e981c470e61a70174af` | ✅ |
| `recovery_b` | `acb130964c0e3fc1e4521bcf4d8239ca4212e747736e0e9e0909fb36174cfdd5` | ✅ (referencia) |

### 1.4 Revisión de `/init`, dependencias y BusyBox

- BusyBox estático ARM64 `1:1.37.0-6+b9`; applets verificados con `qemu-aarch64-static`: `sh`, `udhcpd`, `telnetd`, `mdev`, `insmod`, `ifconfig`, `sed`, `basename`, `dirname`, `cut`, `tr`, `wait`, `grep`, `ln`, `mount`, `sleep`, `uname`, `head`, `cat`, `mkdir`, `chmod`, `mknod`, `ip`, etc. Sintaxis de `/init` validada con `busybox sh -n`.
- Ramdisk `vendor_boot` extraído: 449 `.ko` en `/lib/modules`, `modules.load` (150), `modules.dep` (449, rutas con `/lib/modules/...`), `modules.softdep` (37), `modules.blocklist` (63). Los 41 módulos de `build/usb-modules.list` existen en el ramdisk.
- **Correcciones aplicadas antes de la prueba** (autorizadas: “si es necesario corregir la imagen para mejorar la identificación del initramfs, regenerarla y verificar sus hashes”):
  1. Nodo estático `/dev/kmsg` (c 1:11) en cpio y fallback en `/init` (Fase 1 no tiene `CONFIG_DEVTMPFS`).
  2. Marcador exclusivo `YUPEILINUX_PHASE2_3_NATIVE_RAMBOOT_INITRAMFS_MARKER`, escrito a `/dev/kmsg` y a `/run/yupeilinux-phase2.3.marker` al inicio de `/init`; además token de cmdline `yupeilinux.marker=phase2.3.native.ramboot`.
  3. Nodo `/dev/ptmx` (c 5:2) para que `telnetd` pueda crear PTY sin devtmpfs.
  4. Espera activa de `/sys/class/net/usb0` tras enlazar el UDC antes de `ifconfig`.
- Se regeneraron `initramfs-busybox.cpio`, `.cpio.gz`, `.cpio.lz4`, `phase2.2-probe-ramdisk.img` y `probe-image-inspect.json`; nueva inspección: header v4, page 4096, `header_size=1584`, `kernel_size=36 276 736` (SHA `0778c046…` = `Image` Fase 1), `ramdisk_size=1 161 920` (SHA `7485b438…`), `cmdline` con marcador, `signature_size=0`, sin bloques `AVB0` ni footer `AVBf`. Manifiesto y verificación `sha256sum -c`: OK.

### 1.5 Cómo transmite ABL `rdinit` / cmdline

- El header v4 de la imagen de sonda lleva `cmdline = "rdinit=/init loglevel=7 printk.always_kmsg_dump=1 yupeilinux.marker=phase2.3.native.ramboot"`.
- En esta prueba **no pudo confirmarse si ABL conservó ese cmdline en `/proc/cmdline`** porque el registro `LAST KMSG` de `oops` (registro 192) empieza en `t=0.110 s` (se perdió el bloque inicial de `0.000 s` donde aparece `Kernel command line`), y no hubo shell para leer `/proc/cmdline`.
- Independientemente de ello, `rdinit=/init` apunta al mismo path `/init` que el `init` de `init_boot_b` (Magisk), por lo que no habría podido distinguir ramdisks. La evidencia de ejecución (magiskinit + tamaño de `initrd`) demuestra que el ramdisk propio no llegó al kernel.
- Para la siguiente estrategia se debe usar un entrypoint exclusivo (`rdinit=/deb-init`) y verificar su presencia en `/proc/cmdline`/`dmesg` dentro del initramfs.

---

## 2. Ejecución de la sonda

Comandos ejecutados (solo `fastboot boot`; ningún `flash`/`erase`/`set_active`):

```text
adb -s 33449f2c reboot bootloader
fastboot getvar product        -> yupei
fastboot getvar current-slot   -> b
fastboot getvar unlocked       -> yes
fastboot boot /tmp/opencode/kbuild/analysis/phase2.2/phase2.2-probe-ramdisk.img
  Sending 'boot.img' (36568 KB)   OKAY [0.830s]
  Booting                         OKAY [0.243s]
  Finished. Total time: 1.158s
```

- Inicio `fastboot boot`: `2026-12-17T16:35:37Z`; fin del comando `16:35:38Z`.
- Monitorización continua (cada 0.25 s, 80 s) de `fastboot devices`, `adb devices`, `lsusb` e `ip -br link` (`boot-monitor.log`).
- A los ~8 s del `fastboot boot` apareció ADB en estado **`recovery`**; `uname`/`/proc/version` devolvieron el **kernel stock** (`6.6.118-android15-8-…`, `kleaf@build-host`), `bootmode=recovery`, `ro.build.version.incremental=OS4.0.1.1.XPZMI` (recovery stock). El usuario confirmó visualmente el **menú principal del recovery**.
- **No apareció ninguna interfaz USB NCM** ni dispositivo USB gadget nuevo (solo el dispositivo ADB de recovery); no hubo shell.
- `adb reboot` desde recovery volvió a recovery; fue necesario un reinicio manual del usuario para recuperar Android normal.
- No se realizó ningún segundo intento.

---

## 3. Evidencias de ejecución (kernel e initramfs)

### 3.1 `blackbox` (UEFI/ABL) — la imagen descargada es exactamente la sonda

Extracto en `analysis/phase2.3/probe-blackbox-uefi-extract.txt` (offset ~16 851 225 de `blackbox.bin`):

```text
KeyPress:0, BootReason:2
Fastboot=1, Recovery:0
Launching fastboot
Handling Cmd: getvar:product ... getvar:current-slot ... getvar:unlocked ...
Handling Cmd: download:023b6000
Download Finished
Handling Cmd: boot
Booting from slot (_b)
Load Image boot_b total time: 1 ms
Load Image dtbo_b total time: 15 ms
Load Image init_boot_b total time: 9 ms
avb_slot_verify.c: ERROR: init_boot_b: Hash of data does not match digest in descriptor.
Load Image vendor_boot_b total time: 29 ms
```

- `0x023b6000 = 37 445 632 B` = tamaño exacto de `phase2.2-probe-ramdisk.img` (`sha256 a34f40…`). Confirma que ABL descargó y arrancó nuestra imagen.
- ABL cargó además `init_boot_b`, `vendor_boot_b`, `dtbo_b`, `pvmfw_b`, `vbmeta_b`, etc. (el error AVB de `init_boot_b` es preexistente por el Magisk de `init_boot_b`, ya observado en fases anteriores; `vbmeta_b` no se tocó).

### 3.2 `oops`/`mtdoops` — el kernel Fase 1 se ejecutó, pero corrió `magiskinit`

Registro `oops` **Boot_Index 198 / Oops_Index 192, `BOOT MODE: normal`** (slot de 2 MiB en offset `14 680 064` de `oops.bin`; extracto en `probe-oops-record-extract.txt`):

```text
<6>[0.183228][T83] Freeing initrd memory: 39164K
<6>[0.184064][T1]  Run /init as init process
<12>[0.184453][T1] magiskinit: First Stage Init
<4>[0.541610][T118] CPU: 3 PID: 118 Comm: init Tainted: G C O 6.6.118-4k #11 880da1a0d1c528c0bda913b5e604d932871cae0a
<12>[0.673254][T1] magiskinit: Second Stage Init
<12>[0.689024][T1] magiskinit: SePatchStrategy: LD_PRELOAD
<11>[1.753962][T370] modprobe: Failed to insmod '.../gzvm.ko' with args '': Permission denied
<4>[2.156881][T682] cfg80211: Unknown symbol rfkill_alloc (err -2) ...
<4>[2.405170][T760] btpower: Unknown symbol rfkill_alloc (err -2) ...
<3>[3.241581][T946] F2FS-fs (dm-62): can't mount with superblock charset: utf8-12.1.0 not supported by the kernel. flags: 0x0.
<11>[3.241639][T946] vold: ... __mount(source=/dev/block/mapper/userdata,target=/data,type=f2fs)=-1 ... Invalid argument
<11>[4.269086][T1] init: Service vold has 'reboot_on_failure' option and failed, shutting down system.
<14>[4.269350][T1] init: Got shutdown_command 'reboot,vold-failed'
<14>[4.367296][T1] init: Reboot start, reason: reboot,vold-failed, reboot_target: vold-failed
```

Evidencia cuantitativa de que **nuestro ramdisk de 1 161 920 B no fue incluido**:

- `Freeing initrd memory: 39164K` = 40 103 936 B, compatible con `vendor_boot_b` ramdisk (`37 805 849 B`) + `init_boot_b` ramdisk (`2 301 929 B`) = 40 107 778 B (diferencia de alineación ~3,8 KB).
- Si ABL hubiera concatenado el ramdisk propio (`1 161 920 B`), el total habría sido ~41 269 698 B ≈ **40 302K**, no 39 164K.

Durante el arranque de la sonda tampoco hay traza de `/init` propio (que escribe el marcador antes de cualquier otra acción), y `Run /init` ejecutó `magiskinit` (ELF de `init_boot_b`), no el script BusyBox. Después, el fallo de `vold` provocó el reinicio a recovery (`boot_index` 199/200 en `oops`: `Oops_Index 193/194`, `BOOT MODE: recovery`, kernel stock).

### 3.3 Marcador exclusivo

Búsqueda del marcador `YUPEILINUX_PHASE2_3_NATIVE_RAMBOOT_INITRAMFS_MARKER` (y de `yupeilinux-phase2.3.marker`, `yupei-init:`, `yupeilinux.marker`) en **todos** los registros:

| Fuente | Marcador presente |
|---|---|
| `oops.bin` | ❌ No |
| `blackbox.bin` | ❌ No |
| `logfs.bin` | ❌ No |
| `console-ramoops-0.txt` | ❌ No (pstore corresponde a arranques stock/recovery posteriores) |
| `pmsg-ramoops-0.txt` | ❌ No |

Conclusión inequívoca: **nuestro `/init` nunca se ejecutó**.

---

## 4. Comportamiento de ABL y prioridad de ramdisk

- **Confirmado experimentalmente:** en global `OS4.0.2.0.XPZMIXM`, `fastboot boot boot.img` **sustituye el kernel descargado pero ignora el ramdisk de `boot.img`**; el bootloader compone el initramfs externo con el ramdisk de `vendor_boot_b` (módulos) + el ramdisk de `init_boot_b` (Magisk/Android init). Solo se libera memoria de esos dos (`39164K`), no del ramdisk propio.
- Esto coincide con la lección documentada en `archpad/docs/PORTING.md` (“`fastboot boot` solo sustituye el kernel y toma la ramdisk de `init_boot`”).
- Por tanto, la vía `fastboot boot` con ramdisk propio queda **descartada** en este dispositivo/firmware; no se necesitan más pruebas de esa variante.
- Nota sobre `rdinit`: aunque nuestro cmdline llevara `rdinit=/init`, el path `/init` pertenece al ramdisk de `init_boot_b`; no hubo evidencia de que ABL eliminara `rdinit`, pero la prueba no era capaz de distinguirlo. La evidencia de tamaño de initrd demuestra que el ramdisk propio ni siquiera se cargó.

---

## 5. Estado de USB NCM, módulos y errores

- **USB NCM:** no se enumeró ninguna interfaz NCM en el host; no se creó UDC/gadget; no hubo conectividad `172.16.42.1` ni Telnet. El dispositivo pasó de fastboot a ADB-recovery (~8 s) y luego a recovery stock.
- **Módulos cargados por nuestro `/init`:** ninguno (el script no se ejecutó). No se pudo obtener `lsmod` ni `dmesg` desde nuestro kernel.
- **Errores del arranque de la sonda (init Android sobre kernel Fase 1):** idénticos a Fase 2.1: `system_dlkm` `gzvm.ko` rechazado (`Protected symbol ... err -13` / `Permission denied`) → no se cargan los 78 módulos GKI → `cfg80211`/`btpower` con `Unknown symbol rfkill_*`; F2FS rechaza `utf8-12.1.0` por falta de exportación `utf8_data_table` (recorte de `CONFIG_TRIM_UNUSED_KSYMS`) → `vold` falla → `reboot,vold-failed`.
- **Shell nativa / Debian:** no alcanzados. No hubo transferencia de `debian-trixie-rootfs.tar.gz`, ni extracción en tmpfs, ni chroot/switch_root, ni ejecución de binarios Debian ARM64 en la tablet. No se declara Debian funcional.

---

## 6. Integridad de particiones y escrituras automáticas

- **Hashes post-prueba (leídos tras recuperar Android normal):** las 6 particiones (`boot_b`, `init_boot_b`, `vendor_boot_b`, `dtbo_b`, `vbmeta_b`, `recovery_b`) coinciden **bit a bit** con las pre-prueba y con los backups (`diff` = idéntico).
- **Slot activo:** sigue `_b`. **AVB/vbmeta/dm-verity:** intactos. **`userdata`:** no montada en ningún momento por nuestra parte (Android stock la monta al arrancar normalmente, como siempre).
- **No** se ejecutó `fastboot flash`, `erase`, `set_active` ni ninguna escritura manual en particiones.
- **Escrituras automáticas por mecanismos del firmware/kernel (documentadas):**
  - `mtdoops`/`block2mtd` escribió el `LAST KMSG` de la sonda en la partición de diagnóstico `oops` (registro `Oops_Index 192`, `Boot_Index 198`, modo normal) y los de los arranques de recovery posteriores (`Oops_Index 193/194`).
  - `bootmonitor`/UEFI escribieron los logs de arranque/fastboot en `blackbox` y `logfs` (particiones de diagnóstico).
  - `pstore`/`ramoops` se sobrescribió con los arranques stock/recovery posteriores.
  - Ninguna de estas escrituras procede de `userdata` ni de usuarios; son el mecanismo estándar de diagnóstico ya configurado en el firmware/cmdline y no alteran `boot`, `init_boot`, `vendor_boot`, `dtbo`, `vbmeta` ni `recovery`.

---

## 7. Bloqueos pendientes y siguiente acción recomendada

**Bloqueo principal:** ABL de global `OS4.0.2.0` ignora el ramdisk de `boot.img` en `fastboot boot`. Sin un entrypoint propio en el kernel no es posible ejecutar nuestro initramfs.

**Siguiente estrategia (preparar, NO recompilar ni arrancar sin presentar cambios y pedir confirmación):**

1. Empotrar un initramfs BusyBox mínimo en el kernel mediante `CONFIG_INITRAMFS_SOURCE` (reutilizando la compilación incremental de Fase 1).
2. Usar **`/deb-init`** como entrypoint exclusivo (no `/init`), y cmdline **`rdinit=/deb-init`**; verificar en el propio init (log/marcador y `/proc/cmdline`) que ABL no elimina ni sustituye `rdinit`.
3. Mantener rutas exclusivas para binarios esenciales (p. ej. `/yupei/...`) para evitar colisiones con el ramdisk externo de Android (`init_boot_b`) y conservar el ramdisk de `vendor_boot_b` para `/lib/modules` (módulos hardware/SoC/USB).
4. Evitar `CONFIG_INITRAMFS_FORCE` salvo necesidad demostrada (con `INITRAMFS_FORCE` se ignoraría el ramdisk externo y habría que incluir los módulos; no es lo deseado en la primera etapa).
5. No tocar `MODVERSIONS`, CRC, exportaciones, layouts ni KMI; mantener intactos `vbmeta_b`, AVB, dm-verity y slot `_b`.
6. Antes de recompilar o de un segundo `fastboot boot`: presentar los cambios propuestos (config diff, script, plan de empaquetado y verificación) y **solicitar confirmación explícita**.
7. Mantener como pendiente la corrección de exportaciones (`utf8_data_table`/`utf8_data_table_new`) y la carga de módulos GKI (`rfkill`) solo si se desea volver a arrancar Android/HyperOS con nuestro kernel o usar Wi-Fi/BT; no son necesarios para la shell mínima BusyBox + USB NCM.

**Precaución adicional para la próxima prueba:** incluir en el initramfs empotrado un marcador temprano y un volcado de `/proc/cmdline` a `kmsg`; si el init logra cargar `mtdoops`, el `LAST KMSG` permitirá leerlo tras un reinicio.

---

## 8. Artefactos y hashes de esta fase

Directorio `/tmp/opencode/kbuild/analysis/phase2.3/`:

| Archivo | Contenido / SHA-256 |
|---|---|
| `phase2.3-pre-state.txt`, `phase2.3-post-state.txt` | estado Android pre/post |
| `phase2.3-pre-partition-hashes.txt`, `phase2.3-post-partition-hashes.txt` | hashes idénticos a backups |
| `fastboot-boot-output.txt` | salida `fastboot boot` (OKAY, rc=0) |
| `boot-monitor.log` | monitorización USB/ADB/red cada 0.25 s |
| `recovery-state.txt` | estado ADB-recovery y kernel stock observado |
| `oops.bin` | `26f583e8c8ab0a486337d1af025e02a46899fc294256db68114860623520cb22` |
| `blackbox.bin` | `08e238b293b08c3b27cdfed7f357d11b6badf0a36284d6144eed48e136f13774` |
| `logfs.bin` | `a3898224c55d76e667bc45c6655144762bb7122add667d5be326889989ac1e47` |
| `console-ramoops-0.txt` | `8971a204a80867e80cb3d2f7a120c9cb5300814ae044c6c199dcad97ecb8e3ea` |
| `pmsg-ramoops-0.txt` | `9d90303208c8bff004ebc37c734a97254296e777ea8c4f4ef8cf1a9e8fef9cbe` |
| `probe-blackbox-uefi-extract.txt`, `probe-oops-record-extract.txt` | extractos citados |

Sonda regenerada (en `/tmp/opencode/kbuild/analysis/phase2.2/`):
- `phase2.2-probe-ramdisk.img` — `a34f40dab0e3d6b59bacb655896b8141f58be8bebb935d115f9e75ac13780f83` (37 445 632 B).
- `initramfs-busybox.cpio.lz4` — `7485b4382cb4770cbbebbc3154b7e6c6fb89cc16cf950ab8b8d53c1d5ff633c0` (1 161 920 B).
- `build/init` — `c3a8ffe6572485b7cbadbf50d0c2bfc70e61e3ae6261b524c89c11079d42f7f8`.

**Conclusión:** La sonda confirma que `fastboot boot` en global `OS4.0.2.0` ejecuta el kernel Fase 1 pero **descarta el ramdisk de `boot.img`**; no hubo ejecución de nuestro initramfs (marcador ausente, `magiskinit` en `/init`, `initrd` liberado = solo `vendor_boot_b` + `init_boot_b`). Android stock está recuperado y las particiones están intactas. Procede preparar (y presentar para confirmación) el initramfs empotrado con `/deb-init` y `rdinit=/deb-init`.
