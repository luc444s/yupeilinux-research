# YUPEI_PHASE2.4_EMBEDDED_INITRAMFS — Kernel con initramfs BusyBox empotrado

**Dispositivo objetivo:** Xiaomi Pad 8 (`yupei`, SM8735P), HyperOS global `OS4.0.2.0.XPZMIXM`, slot `_b`, bootloader desbloqueado.
**Base:** kernel/configuración/directorio de compilación de Fase 1 (`/tmp/opencode/kbuild/src`, `out-baseline`, `analysis/phase1/`).
**Estado final de esta fase:** **COMPLETADA.** Kernel con initramfs empotrado validado; tras tres arranques `fastboot boot` (run1 fallo en cargador de módulos, run2 fallo por variables globales en recursión, run3 éxito) se obtuvo **shell Linux ARM64 nativa por USB NCM/telnet** y se ejecutó **Debian 13.8 ARM64 en chroot sobre tmpfs/RAM** bajo nuestro kernel. Sin modificar particiones. Ver §10–§13.

---

## 1. Objetivo y resumen

La Fase 2.3 demostró que ABL ignora el ramdisk externo de `boot.img` pero ejecuta el kernel personalizado. Esta fase incorpora un initramfs BusyBox mínimo **dentro del propio `Image`** con:

- entrypoint exclusivo **`/deb-init`**;
- BusyBox estático ARM64 y sus ficheros auxiliares bajo **`/yupei/`** para no colisionar con el ramdisk externo de Android (`init_boot_b`);
- shebang absoluto **`#!/yupei/bin/busybox sh`**;
- `rdinit=/deb-init` en el cmdline de la imagen de arranque;
- `CONFIG_INITRAMFS_FORCE` **desactivado**, de modo que el ramdisk de `vendor_boot_b` sigue aportando `/lib/modules`;
- marcadores tempranos inequívocos de ejecución.

La compilación fue incremental y terminó con **RC=0**. El `Module.symvers` resultante es **idéntico byte a byte** al de Fase 1 (4274 símbolos, 0 CRC cambiados), el BTF es idéntico, los 17 structs de layout comparados tienen 0 diferencias, y los 852 módulos vendor siguen siendo compatibles. El initramfs gzip está presente verbatim dentro de `Image`, que contiene `/deb-init`, `/yupei/bin/busybox`, `/yupei/bin/sh`, `/yupei/etc/yupei-usb.list` y los nodos estáticos.

---

## 2. Cambios implementados

### 2.1 Configuración del kernel

`analysis/phase2.4/config.diff` (único cambio efectivo; el resto son defaults que Kconfig deriva al activar `INITRAMFS_SOURCE`):

```diff
-CONFIG_INITRAMFS_SOURCE=""
+CONFIG_INITRAMFS_SOURCE="/tmp/opencode/kbuild/analysis/phase2.4/initramfs-embedded.list"
+CONFIG_INITRAMFS_ROOT_UID=0
+CONFIG_INITRAMFS_ROOT_GID=0
+CONFIG_INITRAMFS_COMPRESSION_GZIP=y
+# CONFIG_INITRAMFS_COMPRESSION_LZ4 is not set
+# CONFIG_INITRAMFS_COMPRESSION_ZSTD is not set
+# CONFIG_INITRAMFS_COMPRESSION_NONE is not set
```

- `CONFIG_INITRAMFS_FORCE` permanece **desactivado**.
- `CONFIG_CMDLINE` **no se modificó**; `CONFIG_CMDLINE_EXTEND=y` y `CONFIG_CMDLINE_FORCE` no está activo.
- `CONFIG_MODVERSIONS=y`, `CONFIG_MODULE_SIG=y`, `CONFIG_MODULE_SIG_PROTECT=y`, `CONFIG_TRIM_UNUSED_KSYMS=y` sin cambios. No se tocó la whitelist `abi_symbollist.raw` ni se falsificaron CRC.
- No se modifica `init/main.c` (no fue necesario; ver §3).

### 2.2 Initramfs empotrado

Fuente de la lista (`CONFIG_INITRAMFS_SOURCE` apunta a este fichero): `analysis/phase2.4/initramfs-embedded.list`.

Contenido embebido final (verificado desde el propio `Image`):

| Ruta | Tipo / permisos | Origen / nota |
|---|---|---|
| `/deb-init` | fichero, `0755`, 0:0 | script propio; shebang `#!/yupei/bin/busybox sh` |
| `/yupei/bin/busybox` | fichero, `0755`, ARM64 estático | BusyBox `1:1.37.0-6+b9`, 1 975 064 B, SHA `7d93682b…` |
| `/yupei/bin/sh` | symlink → `busybox`, `0777` | shell del telnet/initramfs |
| `/yupei/etc/yupei-usb.list` | fichero, `0644` | cierre de 41 módulos USB (de Fase 2.2) |
| `/dev/console` | char `5:1`, `0600` | nodo estático |
| `/dev/kmsg` | char `1:11`, `0600` | nodo estático (marcadores tempranos) |
| `/dev/null` | char `1:3`, `0666` | nodo estático |
| `/dev/zero` | char `1:5`, `0666` | nodo estático |
| `/dev/tty` | char `5:0`, `0666` | nodo estático |
| `/dev/urandom` | char `1:9`, `0666` | nodo estático |
| `/dev/ptmx` | char `5:2`, `0666` | nodo estático (PTY para `telnetd`) |
| `/proc`, `/sys`, `/sys/kernel/config`, `/sys/fs/pstore`, `/run`, `/tmp` (1777), `/newroot`, `/dev/pts` | directorios | puntos de montaje / rootfs Debian futuro |

No contiene `/init`, `/bin`, `/sbin` ni `/lib/modules`: esas rutas quedan para el ramdisk externo de Android/vendor sin colisión.

### 2.3 `/deb-init`

- Shebang absoluto: `#!/yupei/bin/busybox sh`.
- `BB=/yupei/bin/busybox`; `PATH=/yupei/bin`.
- Marcador temprano exclusivo: `YUPEILINUX_PHASE2_4_EMBEDDED_INITRAMFS_DEB_INIT_MARKER`, escrito a `/dev/kmsg` y a `/run/yupeilinux-phase2.4.marker` antes de montar nada más.
- Monta `proc`, `sysfs`, `devpts`, `configfs`, `pstore`; crea nodos de fallback con `mknod` si faltaran.
- Registra en `/dev/kmsg` y `/run/initramfs.log`: kernel (`uname -r`), `/proc/1/exe`, `/proc/cmdline` y `/proc/mounts` iniciales.
- Carga `modules.load` y el cierre USB de `/yupei/etc/yupei-usb.list` desde `/lib/modules` (ramdisk de `vendor_boot_b`), más `pm8941-pwrkey`, `block2mtd`, `mtd`, `mtd_blkdevs`, `mtdblock`, `mtdoops`.
- Fuerza USB a peripheral, crea gadget NCM configfs (`0x18D1:0xD003`, manufacturer `yupeilinux`, product `yupeilinux phase2.4 embedded initramfs`, serial `yupei-phase24`), levanta `usb0` en `172.16.42.1/24`, `udhcpd` para `172.16.42.2` y `telnetd` ligado **exclusivamente** a `172.16.42.1:23` con shell `/yupei/bin/sh` (o `/bin/bash` si existe).
- No monta `userdata` ni escribe particiones; todo el rootfs es RAM.

Validación de sintaxis: `qemu-aarch64-static /yupei/bin/busybox sh -n /deb-init` → OK.

---

## 3. Cmdline, ABL y evaluación de `CONFIG_CMDLINE` / `init/main.c`

### 3.1 Evidencia de Fase 2.3: ABL sí conserva el cmdline de `boot.img`

En `analysis/phase2.3/blackbox.bin` (sesión fastboot de la sonda, offset ~16 851 225) el UEFI registró:

```text
Cmdline: video=vfb:640x400,bpp=32,memsize=3072000 erofs.reserved_pages=64
         swinfo.fingerprint=... bootmonitor.fingerprint=... bootconfig
         rdinit=/init logl...
```

Es decir, **ABL añadió a la cmdline de arranque los argumentos de nuestro `boot.img`** (`rdinit=/init`, `loglevel=7`, etc.). Por tanto, `rdinit=/deb-init` en `boot-test-embedded.img` será transmitido por ABL.

### 3.2 Comportamiento de `CONFIG_CMDLINE` en ARM64 (código de este árbol)

En `src/drivers/of/fdt.c` (`early_init_dt_scan_chosen`) con este `.config`:

- `CONFIG_CMDLINE_FORCE` no está definido (`overwrite_incoming_cmdline=0`, no lee `bootargs` del DT).
- `CONFIG_CMDLINE_EXTEND=y`: `read_dt_cmdline=1`, `concat_cmdline=1`.
- Si `cmdline[0]` está vacío al entrar, copia `CONFIG_CMDLINE`; después **concatena** los `bootargs` del DT (que incluyen la cmdline de `vendor_boot` y los argumentos del `boot.img` añadidos por ABL).
- En `src/init/main.c`, `extra_command_line` de bootconfig se antepone a `saved_command_line`/`static_command_line`.

Consecuencia: `CONFIG_CMDLINE` es la base fija que se antepone a los parámetros del firmware. Si en el futuro se comprobara que ABL dejara de transmitir `rdinit`, la alternativa sería añadir `rdinit=/deb-init` al final de `CONFIG_CMDLINE` **sin eliminar** los parámetros actuales (`console=ttynull stack_depot_disable=on cgroup_disable=pressure kasan.stacktrace=off kvm-arm.mode=protected bootconfig ioremap_guard`). En esta fase **no se ha cambiado** `CONFIG_CMDLINE` porque la evidencia de `blackbox` demuestra que ABL conserva la cmdline, manteniendo el diff de configuración mínimo.

No se requiere ni se ha aplicado modificación de `init/main.c` (`ramdisk_execute_command` por defecto `/init`; `rdinit=/deb-init` lo sustituye vía `__setup("rdinit=", ...)`).

---

## 4. Compilación incremental

Comando (reutilizando `env.sh`, `src`, `out-baseline`, toolchain clang 18.1.3 / LLD 18.1.3 de Fase 1):

```sh
. ./env.sh
make -C src O=out-baseline ARCH=arm64 LLVM=1 LLVM_IAS=1 -j"$(nproc)" Image
```

Log: `analysis/phase2.4/build.log`.

| Métrica | Valor |
|---|---|
| Inicio (UTC) | `2026-12-17T16:41:18Z` |
| Fin (UTC) | `2026-12-17T16:43:30Z` |
| Tiempo transcurrido (`time`) | **132.27 s** |
| Memoria máxima (`MAXRSS`) | **2 825 980 KB** (~2.70 GiB) |
| Resultado | **RC=0** |
| Kernel release | `6.6.118-4k #12 SMP PREEMPT Thu Dec 17 11:42:03 -05 2026` |
| `Image` Fase 1 | 36 276 736 B, SHA `0778c046bd89b92f0b5b66eeab05c217cbb56e10bca79c097f74f7c6383a2bfa` |
| `Image` Fase 2.4 | **37 325 312 B** (+1 048 576 B), SHA **`526a0a309a978235300b8c842e063d8e126b3a827a4b0a425b56c8b327fe92e9`** |

El `Image` es un kernel ARM64 sin comprimir con el initramfs gzip empotrado (1 018 937 B gzip → 1 985 536 B cpio).

---

## 5. Validación

### 5.1 KMI / CRC / módulos

- **`Module.symvers`:** `sha256 = 5fb33787e8a144b47344b538...` — **idéntico byte a byte** a `analysis/phase1/phase1.symvers` (`cmp` = idéntico; 4274 símbolos).
- **CRC diff** (`crc_diff.py` vs Fase 1, `analysis/phase2.4/crc_diff.json`):
  - `changed_crc`: **0**
  - `removed`: **0**
  - `added`: **0**
  - counts: baseline 4274, option 4274, changed 0, removed 0, added 0.
- **Módulos vendor** (`check-kmi.py`, `analysis/phase2.4/checkkmi.txt`):
  - 449 `.ko` de `vendor_boot_b` + 403 `.ko` de `vendor_dlkm` = **852 módulos**
  - resultado: **`checked 852 stock modules against 4274 exported symbols: OK`**
  - sin cambios de vermagic flags, CRC ni símbolos faltantes.
- **Protecciones:** `CONFIG_MODVERSIONS=y`, `CONFIG_MODULE_SIG=y`, `CONFIG_MODULE_SIG_PROTECT=y`, `CONFIG_TRIM_UNUSED_KSYMS=y` intactos; no se desactivó ni falsificó nada.

### 5.2 Layouts / BTF

- `struct_dump.sh` + `compare_layouts.py` contra `analysis/phase1/phase1.layouts.txt`:
  - **`compared 17 structs: 0 differences`** (`analysis/phase2.4/layouts_compare.txt`).
- Sección `.BTF` extraída de `vmlinux`: SHA-256 `04b4f32aebe75aa1619b30083359208a1ca9f83b8a513b8c6e377cab74cf783b` — **idéntica** a `analysis/phase1/vmlinux.BTF` (`cmp` = idéntico).

### 5.3 Initramfs realmente incorporado en el `Image`

- `out-baseline/usr/initramfs_inc_data`: gzip, 1 018 937 B, SHA `b54e562d73bfc2c60c7954c32d40b07c164b1b02ce8e8121490ed5b8958b6296`.
- El blob gzip completo aparece **verbatim dentro de `out-baseline/vmlinux`** (offset 34 033 632) y **dentro de `Image`** (offset 33 968 096), con SHA coincidente.
- Al descomprimir ese blob desde `Image` se obtiene exactamente `out-baseline/usr/initramfs_data.cpio` (SHA `d5cb8602…`, 1 985 536 B; `cmp` = True).
- Listado y extracción (`analysis/phase2.4/embedded-initramfs-listing.txt`, `embedded-initramfs-from-Image.cpio`):
  - `/deb-init` modo `0755`, primera línea `#!/yupei/bin/busybox sh`;
  - `/yupei/bin/busybox` modo `0755`, ELF64 ARM aarch64 estático;
  - `/yupei/bin/sh -> busybox`;
  - `/yupei/etc/yupei-usb.list` modo `0644`;
  - nodos estáticos presentes con majors/minors y permisos correctos (`console` 5:1 0600, `kmsg` 1:11 0600, `null` 1:3 0666, `zero` 1:5 0666, `tty` 5:0 0666, `urandom` 1:9 0666, `ptmx` 5:2 0666).
- Símbolos en `vmlinux`: `__initramfs_start = ffffffc082064fe0`, `__initramfs_size = ffffffc08215dc20` (sección 28, `.init.data`).

---

## 6. Imagen de arranque preparada (NO ejecutada)

`/tmp/opencode/kbuild/analysis/phase2.4/boot-test-embedded.img`:

| Campo | Valor |
|---|---|
| Tamaño | **37 330 944 B** |
| SHA-256 | **`c22a20132e6798f319de4d8c1e97b350ac4c7aa71c428dfa39a5eb67288c5c44`** |
| Header | Android boot v4, page 4096, `header_size=1584`, `os_version=0`, `signature_size=0`, reserved 0 |
| Kernel | `Image` Fase 2.4 (37 325 312 B, SHA `526a0a30…`) en offset 4096 |
| Ramdisk externo | **0 bytes** (el initramfs va embebido en el kernel) |
| `cmdline` | `rdinit=/deb-init loglevel=7 printk.always_kmsg_dump=1 yupeilinux.marker=phase2.4.embedded` |
| AVB | **0 bloques `AVB0`, sin footer `AVBf`**; `vbmeta_b` intacto |

Inspección completa en `analysis/phase2.4/boot-test-embedded-inspect.json` (generada con `bootimg_inspect.py`).

---

## 7. Restricciones e integridad

- **No se ha tocado la tablet en esta fase**: no se ejecutó `adb`/`fastboot` ni ningún arranque; no se escribió ninguna partición.
- No se usó `fastboot flash`/`erase`/`set_active`; `init_boot`, `vendor_boot`, `boot`, `vbmeta`, `dtbo` y AVB permanecen como en la Fase 2.3 (hashes verificados intactos al final de esa fase).
- No se montó `userdata`; no se mezcló firmware chino/global; no se alteraron MODVERSIONS, CRC ni protecciones; no se cambiaron layouts/KMI.
- Único cambio de configuración: `CONFIG_INITRAMFS_SOURCE` (+ defaults derivados de Kconfig: UID/GID 0 y compresión gzip).

---

## 8. Próximo paso (requiere confirmación del usuario)

Antes de ejecutar nada, se solicita confirmación para:

```sh
adb -s 33449f2c reboot bootloader
fastboot boot /tmp/opencode/kbuild/analysis/phase2.4/boot-test-embedded.img
```

Si se confirma, el plan de monitorización será:

1. Verificar en fastboot `product=yupei`, `current-slot=b`, `unlocked=yes` (solo `getvar`).
2. Monitorizar USB/ADB/red continuamente; buscar interfaz NCM y marcador `YUPEILINUX_PHASE2_4_EMBEDDED_INITRAMFS_DEB_INIT_MARKER`.
3. Si aparece NCM en `172.16.42.1`, configurar host en `172.16.42.2/24` y obtener shell root por Telnet (solo interfaz USB).
4. Verificar `uname -a`, `/proc/cmdline` (presencia de `rdinit=/deb-init`), `/proc/1/exe` (`/yupei/bin/busybox` vía `/deb-init`), `/proc/mounts`, `dmesg`, `lsmod`, `/proc/meminfo`; confirmar ausencia de Android/Magisk/vold y `userdata` no montada.
5. Si falla, recoger inmediatamente `oops`/`blackbox`/`logfs`/`pstore` y verificar hashes de particiones; no reintentar automáticamente.
6. Solo tras shell estable: transferir `debian-trixie-rootfs.tar.gz` por USB NCM a tmpfs, extraer y ejecutar Debian 13 ARM64 (chroot/rootfs en nuestro kernel; distinguir de un arranque completo de Debian como sistema principal).

---

## 9. Artefactos de Fase 2.4

Directorio `/tmp/opencode/kbuild/analysis/phase2.4/`:

| Archivo | Descripción / SHA-256 |
|---|---|
| `Image` | kernel Fase 2.4 — `526a0a309a978235300b8c842e063d8e126b3a827a4b0a425b56c8b327fe92e9` |
| `boot-test-embedded.img` | imagen de arranque v4 — `c22a20132e6798f319de4d8c1e97b350ac4c7aa71c428dfa39a5eb67288c5c44` |
| `boot-test-embedded-inspect.json` | inspección de cabecera/componentes |
| `deb-init` | entrypoint `/deb-init` |
| `busybox` | BusyBox estático ARM64 — `7d93682be37cf6ed46699f6fff546b80bf133cf8ec342c2d04bc23387f78bc34` |
| `initramfs-embedded.list` | lista `gen_init_cpio` usada por `CONFIG_INITRAMFS_SOURCE` |
| `usb-modules.list` | cierre USB |
| `build.log` | compilación con tiempo/RSS |
| `olddefconfig.log`, `config.diff`, `phase2.4-pre.config` | control de configuración |
| `crc_diff.json`, `checkkmi.txt`, `layouts_compare.txt`, `vmlinux.BTF` | validación KMI/layouts/BTF |
| `embedded-initramfs-from-Image.cpio[.gz]`, `embedded-initramfs-listing.txt`, `embedded-extract/` | prueba de empotrado desde el `Image` |
| `phase1-Image-baseline`, `phase2.4-pre.symvers`, `phase2.4-pre-Image` | referencias Fase 1 |
| `SHA256SUMS.phase2.4` | manifiesto de esta fase |

**Conclusión:** kernel Fase 2.4 compilado y validado en host con `/deb-init` + BusyBox bajo `/yupei/` realmente empotrados en `Image`, sin cambios de KMI/CRC/layouts/BTF y con `rdinit=/deb-init` en `boot-test-embedded.img`. **A la espera de tu confirmación para ejecutar `fastboot boot`.**

---

## 10. Primer arranque de la Fase 2.4 (run1) — ÉXITO del PID 1 propio, fallo en el cargador de módulos

### 10.1 Resultado

Con confirmación del usuario se ejecutó el primer arranque el `2026-12-17T16:47:10Z`:

```text
fastboot boot /tmp/opencode/kbuild/analysis/phase2.4/boot-test-embedded.img  (v1, SHA c22a2013…)
Sending 'boot.img' (36456 KB)  OKAY [0.763s]
Booting                        OKAY [0.237s]
```

- El kernel Fase 2.4 (`6.6.118-4k #12`) **arrancó** y **`/deb-init` se ejecutó como PID 1**.
- Evidencia en `run/console-ramoops-0.txt` (pstore conservó el log completo de nuestro kernel, 1 501 030 B, 25 878 líneas; no hubo recovery posterior):

```text
[0.000000] Kernel command line: ... bootconfig rdinit=/deb-init loglevel=7 printk.always_kmsg_dump=1 yupeilinux.marker=phase2.4.embedded ...
[0.000000] Linux version 6.6.118-4k ... #12 SMP PREEMPT Thu Dec 17 11:42:03 -05 2026
[0.206354][T1] YUPEILINUX_PHASE2_4_EMBEDDED_INITRAMFS_DEB_INIT_MARKER pid=1 kernel=6.6.118-4k
[0.212823][T1] yupei-init: deb-init started, kernel=6.6.118-4k, uptime=0.21s, exe=/yupei/bin/busybox
[0.215472][T1] yupei-init: mounts before modules: rootfs / rootfs rw,...;proc /proc proc rw,...;sysfs /sys sysfs rw,...;devpts /dev/pts devpts rw,...;configfs /sys/kernel/config configfs rw,...;pstore /sys/fs/pstore pstore rw,...
[0.258922][T1] yupei-init: deb-init running entirely from embedded initramfs (PID 1)
[0.258960][T1] yupei-init: loading first-stage modules from /lib/modules/modules.load
```

- **ABL conservó el cmdline**: `rdinit=/deb-init` y `yupeilinux.marker=phase2.4.embedded` aparecen en la cmdline real del kernel.
- **`/proc/1/exe = /yupei/bin/busybox`**: confirma que el PID 1 es nuestro BusyBox empotrado vía `/deb-init`, sin intervención de Android/Magisk.
- `/lib/modules` del ramdisk de `vendor_boot_b` estaba presente y se empezó a cargar (`modules.load`).
- **No hubo USB NCM**: el dispositivo desapareció del bus USB a los ~1 s y no volvió a enumerarse (monitorización 120 s). No hubo `adb`/`fastboot`/NCM; a los ~168 s el usuario reinició manualmente.

### 10.2 Causa raíz del fallo

El cargador `load_one()` de `/deb-init` tenía dos defectos:

1. No registraba los módulos ya intentados; al resolver dependencias de forma recursiva (`modules.dep`), un ciclo o una dependencia fallida provocaba **recursión infinita**. El log muestra 25 830 líneas repetitivas (`insmod gh_dbl failed` ×11 875, `gh_arm_drv` ×6 130, `gh_msgq` ×6 129, etc.) y el PID 1 nunca salió de `load_list modules.load`.
2. Comprobaba `/sys/module/<nombre-con-guiones>` mientras el kernel expone los módulos con guiones bajos (`/sys/module/plat_common`, `gh_arm_drv`…), por lo que reintentaba módulos ya cargados (`File exists`).

Por eso nunca se alcanzaron `mtdoops`, `mdev`, el cierre USB ni `usb_shell()`. No hubo pánico ni fallo de KMI.

### 10.3 Corrección aplicada y reconstrucción (v2)

En `analysis/phase2.4/deb-init`:

- Lista `ATTEMPTED` global + `already_tried()`/`mark_tried()`: cada ruta de módulo se intenta **una sola vez** (evita ciclos y recursión infinita).
- Comprobación de módulo ya cargado en `/sys/module/{file,name,name2}` (guion bajo y guion).
- Registro del error real de `insmod` (primeros 240 caracteres) en `/dev/kmsg` y `/run/initramfs.log`.
- Se cargan primero los módulos de diagnóstico persistente (`pm8941-pwrkey`, `block2mtd`, `mtd`, `mtd_blkdevs`, `mtdblock`, `mtdoops`) y después `modules.load` y el cierre USB.

Recompilación incremental (solo cambió el initramfs empotrado; misma configuración):

| Métrica | Valor |
|---|---|
| Inicio/Fin UTC | `16:51:34Z` → `16:53:29Z` |
| Tiempo | **114.77 s** |
| `MAXRSS` | **2 866 444 KB** |
| Resultado | **RC=0** |
| `Image` v2 | 37 325 312 B, SHA **`751cc2345eefb4ef0a28001a3763c4bfaea1b7d06a3968e32df72eb010e4605b`** |
| `Module.symvers` | **idéntico** a Fase 1 (`5fb33787…`, 4274 símbolos, 0 CRC cambiados) |
| `boot-test-embedded.img` v2 | 37 330 944 B, SHA **`1451f384e87b8c98fe4caf78d12d6cc9898397443e9a4b14a4f55774a1fc8c4a`** |
| Cmdline | sin cambios: `rdinit=/deb-init loglevel=7 printk.always_kmsg_dump=1 yupeilinux.marker=phase2.4.embedded` |

El cpio extraído de `Image` v2 contiene el nuevo `deb-init` (SHA `a457b919…`, con `ATTEMPTED`) y el initramfs gzip (1 019 136 B, SHA `b515d555…`). Se conservan v1 (`Image-v1`, `boot-test-embedded-v1.img`) y la evidencia completa de run1 en `analysis/phase2.4/run/`.

### 10.4 Integridad tras run1

- Las 6 particiones (`boot_b`, `init_boot_b`, `vendor_boot_b`, `dtbo_b`, `vbmeta_b`, `recovery_b`) coinciden **bit a bit** con las pre-prueba y los backups.
- Android global `OS4.0.2.0.XPZMIXM` está restaurado y funcional; slot `_b`; AVB intacto.
- No se ejecutó `fastboot flash`/`erase`/`set_active`; `oops`/`blackbox`/`logfs`/`pstore` recibieron escrituras automáticas de diagnóstico del firmware/kernel (no manuales).

### 10.5 Estado

**Pendiente de confirmación del usuario para el segundo arranque** con `boot-test-embedded.img` v2 (`SHA 1451f384…`). No se ha ejecutado ningún intento nuevo tras la corrección.


---

## 11. Segundo arranque (run2, v2) — `/deb-init` ok, cargador aún roto

- Imagen v2 `boot-test-embedded.img` SHA `1451f384…`, kernel `6.6.118-4k #13`, arranque `2026-12-17T16:55:27Z` (`OKAY`, rc=0).
- Sin USB/NCM durante 43 s; reinicio manual. `console-ramoops-0.txt` de run2 (61 676 B) muestra de nuevo:
  - marcador `YUPEILINUX_PHASE2_4_EMBEDDED_INITRAMFS_DEB_INIT_MARKER pid=1`;
  - `deb-init started ... exe=/yupei/bin/busybox`; `deb-init running entirely from embedded initramfs (PID 1)`;
  - cmdline con `rdinit=/deb-init` y `yupeilinux.marker=phase2.4.embedded`.
- **Causa raíz real:** en `sh`/ash las variables de función son globales; `load_one()` es recursiva para dependencias, así que la llamada hija sobrescribía `path`/`file`/`args` del padre. Síntoma en el log: `insmod mtd_blkdevs failed: can't insert '/lib/modules/mtd.ko'`, `insmod clk-qcom failed: can't insert '/lib/modules/clk-qcom.ko': unknown symbol`, etc. Se insertaban `.ko` equivocados y los módulos base (`clk-qcom`, `qcom_rpmh`, `qcom-scm`…), `dwc3-msm` y las PHY nunca quedaban cargados. A los 32,79 s: `no USB device controller` y bucle de reintento.
- **Corrección v3:** declaración `local` para todas las variables de `load_one()` (`path file name name2 deps rev d args out rc`). Sin cambios de configuración ni de kernel; solo cambia el initramfs empotrado.
  - Recompilación incremental: **RC=0**, **109.22 s**, **MAXRSS 2 971 720 KB**.
  - `Image` v3: 37 325 312 B, SHA **`1556a327d964a2f1a743125612945172e33eb62d4bad5ab1fb283472f560e7aa`**.
  - `boot-test-embedded.img` v3: 37 330 944 B, SHA **`697eca19cc4105520c5938cc43cac62850bd5c2dc111d7b100cc673871d5204a`**.
  - Validación repetida: `Module.symvers` idéntico a Fase 1 (4274 símbolos), 0 CRC cambiados, 852 módulos vendor OK, BTF idéntico (`04b4f32a…`), 17 structs con 0 diferencias. `deb-init` embebido SHA `bfb3f49d…` (con `local`).
- Particiones y Android intactos tras run2.

---

## 12. Tercer arranque (run3, v3) — ÉXITO: shell nativa + Debian 13 ARM64 en RAM

### 12.1 Arranque y USB NCM

```text
fastboot boot /tmp/opencode/kbuild/analysis/phase2.4/boot-test-embedded.img  (v3, SHA 697eca19…)
BOOT_START 2026-12-17T17:00:42Z
Sending 'boot.img' (36456 KB)  OKAY [0.763s]
Booting                        OKAY [0.235s]
```

Monitorización USB (`run3/boot-monitor.log`):

```text
17:00:43.582 fb=[] adb=[] usb=[] net=[]
17:00:47.579 usb=[Bus 001 Device 087: ID 18d1:d003 Google Inc. yupeilinux phase2.4 embedded initramfs]
17:00:48.144 net=[enxbe585c4fec82 DOWN ...]
17:00:48.451 net=[enxbe585c4fec82 UP ...]
```

- Host configurado en `172.16.42.2/24` sobre `enxbe585c4fec82`: `ping 172.16.42.1` OK y puerto TCP 23 abierto.
- Shell root por `telnet 172.16.42.1` (`uid=0 gid=0`).

### 12.2 Verificación de la shell nativa (`run3/shell-verify1.txt`)

| Comprobación | Resultado |
|---|---|
| `uname -a` / `/proc/version` | `Linux (none) 6.6.118-4k #14 SMP PREEMPT Thu Dec 17 11:58:05 -05 2026 aarch64 GNU/Linux` |
| `/proc/cmdline` | contiene `rdinit=/deb-init` y `yupeilinux.marker=phase2.4.embedded` |
| `/proc/1/exe` | `/yupei/bin/busybox` |
| `/proc/1/comm` / `ps` PID 1 | `deb-init` / `{deb-init} /yupei/bin/busybox sh /deb-init` |
| `/proc/mounts` inicial | solo `rootfs /`, `proc`, `sysfs`, `devpts`, `configfs`, `pstore`; **sin `userdata` ni `/data`** |
| Procesos Android/Magisk/vold | **ausentes** (sin `magisk`, `vold`, `zygote`, `system_server`, `adbd`) |
| Red / Telnet | `usb0` `172.16.42.1/24`; `netstat -ltn`: único listener TCP `172.16.42.1:23` (exclusivo USB) |
| UDC | `a600000.dwc3` en `/sys/class/udc` |
| Módulos cargados (`lsmod`) | **177 módulos** (178 líneas con cabecera), incluidos `dwc3_msm`, `phy_msm_ssusb_qmp`, `phy_msm_m31_eusb2`, `phy_msm_snps_eusb2`, `repeater`, `redriver`, `wcd_usbss_i2c`, `ucsi_qti_glink`, `qti_pmic_glink`, `qcom_scm`, `clk_qcom`, `pinctrl_msm/tuna/kera/sun`, `mtdoops`, `mtd`, `block2mtd`, `pm8941_pwrkey` |
| `/run/initramfs.log` final | `USB NCM shell ready: telnet 172.16.42.1 (udc=a600000.dwc3 shell=/yupei/bin/sh)` |
| Errores relevantes | ninguno que impida USB/shell; quedan avisos de subsistemas no esenciales (p. ej. `display_panel_vsp/vsn disabling`, `pm_get_batt_current_now` sin battery supply, deferred probes de periféricos no usados) |

### 12.3 Memoria antes de Debian (`/proc/meminfo` en shell nativa)

`MemTotal 7 702 468 kB`; `MemFree 6 962 600 kB`; `MemAvailable 7 271 856 kB`; `Cached 93 244 kB`; `Slab 80 352 kB`; `KReclaimable 377 640 kB`; `SReclaimable 19 240 kB`; `SUnreclaim 61 112 kB`; `KernelStack 3 216 kB`; `PageTables 116 kB`; `CmaTotal 557 056 kB`, `CmaFree 421 176 kB`; sin swap.

### 12.4 Transferencia y ejecución de Debian 13 ARM64 en tmpfs/RAM

- `/newroot` montado como `tmpfs` `size=524288k` (512 MiB).
- Transferencia por USB NCM (HTTP local host `172.16.42.2:8000` → `wget` en la tablet):
  - `/tmp/debian-trixie-rootfs.tar.gz`: **54 669 113 B**, SHA-256 `997bb71721a254772d536ab6b81b6713af6e3734585acd3140b4a7527a2b70ce` (coincide con el manifiesto de Fase 2.2).
- Extracción con `tar -xzf`: `TAR_RC=0`; `/newroot` ocupa **161,6 MiB** de 512 MiB (32%).
- Montajes preparados: `proc`→`/newroot/proc`, `sysfs`→`/newroot/sys`, bind `/dev` y `/dev/pts`.
- Ejecución con `chroot /newroot /bin/bash` (`PATH` Debian explícito) — resultados (`run3/chroot-verify2.raw`, `post-debian-verify.txt`):

| Comprobación | Resultado |
|---|---|
| `uname -a` / `uname -m` dentro del chroot | `6.6.118-4k #14 ... aarch64` / `aarch64` |
| `/etc/os-release` | `Debian GNU/Linux 13 (trixie)`, `VERSION_ID="13"`, `DEBIAN_VERSION=13.8` |
| Bash | `GNU bash, version 5.2.37(1)-release (aarch64-unknown-linux-gnu)` |
| `/bin/sh` (dash) | ejecuta (`DASH_OK`) |
| `dpkg` | `1.22.22 (arm64)`; `dpkg --print-architecture=arm64`; `dpkg --audit` RC=0 |
| Paquetes instalados (`ii`) | **97**; `dpkg -s base-files` `Architecture: arm64` |
| APT | `apt 3.0.4 (arm64)`; `apt-config dump` OK; `apt-cache stats` 353 nombres / 97 paquetes normales; **`apt-get check` RC=0** |
| Simulación APT | `apt-get -s install bash` → `bash is already the newest version (5.2.37-2+b10)`, `SIM_RC=0` |
| Binarios nativos | `/bin/bash` (1 412 096 B), `/lib/aarch64-linux-gnu/libc.so.6`, `/usr/bin/apt-get` presentes y ejecutados en ARM64 nativo |

**Memoria después de extraer Debian y chroot** (`post-debian-verify.txt`): `MemFree 6 731 584 kB`, `MemAvailable 7 044 496 kB`, `Cached 312 080 kB` (`Shmem 312 080 kB`), `Slab 89 940 kB`, `SReclaimable 22 896 kB`, `SUnreclaim 67 044 kB`, `KReclaimable 381 296 kB`, `KernelStack 3 248 kB`, `PageTables 172 kB`, `CmaFree 420 620 kB`. Procesos activos: PID 1 `deb-init` + hilos del kernel (204 líneas en `ps`), sin procesos Android/Magisk/vold.

**Distinción importante:** se ha conseguido un **userspace Debian 13 ARM64 ejecutado mediante chroot sobre nuestro kernel Linux independiente y rootfs en RAM (tmpfs)**, no un arranque completo de Debian como sistema principal (no hay systemd, init Debian, Docker, gráficos ni Wi-Fi; no se ha flasheado nada).

### 12.5 Reintegro a Android e integridad

- Se ejecutó `reboot -f` desde la shell nativa (autorizado por el usuario); la tablet volvió a Android global `OS4.0.2.0.XPZMIXM`, `sys.boot_completed=1`, slot `_b`, `verifiedbootstate=orange`, `unlocked`, kernel stock `6.6.118-android15-8-…`, SystemUI/launcher activos.
- Hashes post-reboot de `boot_b`, `init_boot_b`, `vendor_boot_b`, `dtbo_b`, `vbmeta_b`, `recovery_b`: **idénticos bit a bit** a los pre-prueba y a los backups (`diff` vacío).
- No se ejecutó `fastboot flash`, `fastboot erase` ni `set_active`; `vbmeta`, AVB, dm-verity y slot intactos; `userdata` no se montó en ninguna fase de nuestro initramfs (Android stock la monta al arrancar normalmente).
- Escrituras automáticas de diagnóstico: `oops`/`mtdoops`, `blackbox`, `logfs`, `pstore`/`ramoops` (mecanismos del firmware/kernel; no manuales).

---

## 13. Conclusión final Fase 2.4

- **Conseguido:** shell Linux ARM64 nativa e independiente de Android vía USB NCM/telnet bajo kernel `6.6.118-4k #14` con initramfs BusyBox empotrado (`CONFIG_INITRAMFS_SOURCE`), entrypoint `/deb-init` y BusyBox bajo `/yupei/`, sin tocar ninguna partición.
- **Conseguido:** transferencia de `debian-trixie-rootfs.tar.gz` por USB NCM a tmpfs (RAM) y ejecución de **Debian 13.8 trixie arm64** en chroot con Bash, dpkg, APT y binarios ARM64 nativos funcionando (`apt-get check` RC=0, `dpkg --audit` RC=0).
- **KMI/CRC:** `Module.symvers` idéntico a Fase 1 (4274 símbolos, 0 CRC cambiados), 852 módulos vendor OK, BTF idéntico, layouts 0 diferencias, `MODVERSIONS`/`MODULE_SIG_PROTECT` intactos.
- **Particiones:** todas verificadas intactas tras reiniciar a Android normal.
- **Siguiente línea natural (fase posterior, no iniciada):** estabilizar la sesión, añadir transferencia/actualización APT real con red si se desea, y abordar los bloqueos conocidos de Android/HyperOS (`utf8_data_table`, carga de `system_dlkm`/`rfkill`) solo si se quiere compatibilidad Android o Wi-Fi/BT; no introducir systemd/Docker/gráficos/Wi-Fi hasta decidir siguiente objetivo.

**Artefactos de ejecución:** `analysis/phase2.4/run/` (run1), `analysis/phase2.4/run2/` (run2), `analysis/phase2.4/run3/` (run3: `boot-monitor.log`, `shell-verify1.txt`, `extract-debian.raw`, `chroot-verify2.raw`, `post-debian-verify.txt`, `post-reboot-state.txt`, `post-reboot-partition-hashes.txt`, etc.). Manifiesto `SHA256SUMS.phase2.4` actualizado.
