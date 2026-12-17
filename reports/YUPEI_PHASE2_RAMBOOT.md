# YUPEI_PHASE2_RAMBOOT — Primer intento de arranque temporal (RAM-boot) del kernel Fase 1

**Dispositivo:** Xiaomi Pad 8 (`yupei`, SM8735P), HyperOS global `OS4.0.2.0.XPZMIXM`, slot activo `_b`, bootloader desbloqueado (`ro.boot.verifiedbootstate=orange`, `ro.boot.flash.locked=0`, `ro.boot.vbmeta.device_state=unlocked`).
**Kernel a probar:** Fase 1 (`YUPEI_PHASE1_VALIDATION.md`), `Image` SHA-256 `0778c046bd89b92f0b5b66eeab05c217cbb56e10bca79c097f74f7c6383a2bfa` (kernel release `6.6.118-4k`, `Linux version 6.6.118-4k (lucas@lucas-ThinkPad-E570) (Ubuntu clang version 18.1.3 ...) #11 SMP PREEMPT Thu Dec 17 09:27:58 -05 2026`).
**Resultado:** **NO se llegó a ejecutar el kernel Fase 1.** `fastboot boot boot-test.img` fue aceptado por el bootloader (`OKAY`), pero el dispositivo terminó en el **recovery stock** con el kernel stock (`6.6.118-android15-8-g0908354dac1b-ab16143355-4k`, `kleaf@build-host`). No hubo escrituras ni cambios en particiones; el dispositivo se recuperó a Android normal y las particiones de arranque coinciden bit a bit con los backups. La validación funcional del kernel Fase 1 queda **pendiente**.

---

## 1. Verificación previa de hashes (paso 1)

- `analysis/phase1/SHA256SUMS.phase1`: **23/23 OK**; `core_hashes.txt`: **OK** (incluye `Image` = `0778c046…`, `vmlinux` = `dd2888bc…`, config, symvers, BTF, dummy.ko, tarball fuente).
- Backups globales `/home/lucas/yupei-backup/recovery-global-OS4.0.2.0/SHA256SUMS`: **5/5 OK** (`boot_b`, `init_boot_b`, `vendor_boot_b`, `dtbo_b`, `vbmeta_b`).
- No se usó ningún artefacto de la ROM china (`~/Descargas/yupei_images_OS4.0.5.0.XPZCNXM_…tgz` permanece separada).

## 2. Inspección del `boot_b.img` original y dependencias (paso 2)

`/home/lucas/yupei-backup/recovery-global-OS4.0.2.0/boot_b.img` (100 663 296 B, 0x6000000 = tamaño de `boot_b`; SHA-256 `ccea0a19…`):

| Campo / componente | Valor |
|---|---|
| Formato | Android boot image **v4** (`ANDROID!`), page size 4096, `header_size=1584`, `header_version=4` |
| `kernel_size` | 36 801 024 B (offset 4096; kernel arm64 **sin comprimir**, empieza por `4d5a40fa…` = stub PE/Image de arm64) |
| `ramdisk_size` | 0 (no hay ramdisk en `boot_b`) |
| `os_version` / `cmdline` / `reserved` | `0` / vacío / ceros |
| `signature_size` | 0 |
| AVB embebido | dos bloques `AVB0` en `0x231a000` y `0x231a8c0` (avbtool 1.3.0, hash descriptors con `image_size` 36 806 656 y 36 801 024) + `vbmeta` en `0x231e000` (2432 B, avbtool 1.4.0, `image_size=36823040`, `flags=0`) + footer `AVBf` en los últimos 64 B del partition (`original_image_size=0x231e000`, `vbmeta_offset=0x231e000`, `vbmeta_size=0x980`) |
| `vbmeta_b` (partición separada) | 131 072 B, `AVB0` req 1.0, `flags=0`, `rollback_index=0`, `release=avbtool 1.4.0` |

Dependencias del arranque (verificadas en los backups, sin modificarlas):

- **`init_boot_b.img`**: boot v4, `kernel_size=0`, `ramdisk_size=2 301 929 B`; ramdisk **LZ4 legacy** (`02 21 4c 18`). Contiene el ramdisk genérico/Magisk (el pstore de recovery muestra `magiskinit: Charger mode or ramdisk is recovery, abort`, indicando init_boot con Magisk).
- **`vendor_boot_b.img`**: `VNDRBOOT` v4, page 4096, `vendor_ramdisk_size=37 805 849 B` (LZ4 legacy, primeros bytes `02 21 4c 18 65 23 29 00`), **DTB FDT** `d00dfeed…` de 1 446 153 B, tabla de ramdisks (1 entrada) y bootconfig de 204 B (`androidboot.hardware=qcom`, `androidboot.memcg=1`, …). Cmdline de vendor_boot incluye `video=vfb:640x400,bpp=32,memsize=3072000 erofs.reserved_pages=64 swinfo.fingerprint=yupei:15/OS4.0.1.1.XPZMI:user mtdoops.fingerprint=… bootmonitor.fingerprint=…`.
- El firmware del dispositivo es global `OS4.0.2.0.XPZMIXM`; el `vendor_boot_b` de fábrica lleva fingerprint `OS4.0.1.1.XPZMI` (dato del propio backup, no modificado).

## 3. Generación de `boot-test.img` (paso 3)

Generado en `/tmp/opencode/kbuild/analysis/phase1/ramboot/boot-test.img` a partir de `boot_b.img` original + `analysis/phase1/Image`:

- Header: copia literal de los 4096 B del header original; **único cambio**: `kernel_size` (offsets 8–11) de 36 801 024 a **36 276 736**; el resto de campos (header v4, `header_size=1584`, `ramdisk_size=0`, `os_version=0`, `cmdline` vacío, `signature_size=0`, reserved ceros) idéntico.
- Payload: `Image` de Fase 1 en offset 4096 (verificado byte a byte); padding de 1 536 B de ceros hasta página (4096).
- Tamaño resultante: **36 282 368 B** (`0x229a000`), menor que el partition `boot_b` (96 MiB, `0x6000000`).
- **AVB**: no se incluyó el footer/AVB embebido del original. No se puede reutilizar la firma AVB original con un kernel distinto sin la clave privada, y regenerar/alterar AVB está prohibido por las restricciones; se generó una imagen v4 sin firmar (como las que usa el port para `fastboot boot`). El `vbmeta_b` y la verificación de la tablet **no se tocaron**; la imagen resultante no lleva bloques `AVB0`/`AVBf`.
- SHA-256: **`1be5b4655004ed7bc6d35dfd5f8a3e15d2b6a08cb15cfd2eed1f91739ebd6288`**.
- Manifiesto: `ramboot/SHA256SUMS` (boot-test, Image, boot_b original) y `analysis/phase2/boot-test.SHA256SUMS`.

## 4. Verificación de compatibilidad y fastboot (pasos 4 y 5)

- Cabecera parseada tras generar: `magic=ANDROID!`, `kernel_size=36 276 736`, `ramdisk_size=0`, `header_version=4`, `header_size=1584`, `signature_size=0`; `file` la reconoce como `Android bootimg, kernel`.
- Fastboot (solo `getvar`, sin escribir): `product=yupei`, `current-slot=b`, `slot-count=2`, `unlocked=yes`, `is-userspace=no`, `secure=yes`, `verification-state?`; `partition-type:boot_b=raw`, `partition-size:boot_b=0x6000000`, `has-slot:boot=yes`. Captura en `analysis/phase2/fastboot-getvar-all.txt` (SHA-256 `7c1a4c…`).
- Estado de slots en fastboot (solo lectura): `slot-unbootable:a=yes` (preexistente), `slot-unbootable:b=no`, `slot-retry-count:b=6`, `slot-successful:b=yes`, `current-slot=b`.
- **Evidencia de soporte de `fastboot boot` en `yupei`**: `archpad/docs/PORTING.md` (§ “Lessons from bring-up”, punto 3) documenta que `fastboot boot` se usó en este dispositivo (`flash.sh --test`), que **solo sustituye el kernel** y que toma la ramdisk de `init_boot`; también indica que el bootloader desbloqueado con `vbmeta` stock acepta imágenes sin firmar. No existe un `getvar` que exponga “fastboot boot soportado”; el comando se aceptó al ejecutarse (ver §5). Si el comando hubiera fallado, el procedimiento era detenerse sin flashear.

## 5. Ejecución del arranque temporal (con confirmación del usuario)

Comandos ejecutados (solo `fastboot boot`, **ningún `fastboot flash`/`erase`/`set_active`**):

```text
adb -s 33449f2c reboot bootloader
fastboot boot /tmp/opencode/kbuild/analysis/phase1/ramboot/boot-test.img

Sending 'boot.img' (35432 KB)                      OKAY [  0.763s]
Booting                                            OKAY [  0.248s]
Finished. Total time: 1.104s
```

El bootloader aceptó y “arrancó” la imagen (rc=0), pero el resultado observable fue:

- El usuario vio en pantalla el **menú principal del recovery de Xiaomi** con el mensaje **“Couldn't mount filesystem”**.
- ADB mostró el dispositivo en estado **`recovery`** (no `device`).
- `uname` y `/proc/version` en ese estado devolvían el **kernel stock**:
  `6.6.118-android15-8-g0908354dac1b-ab16143355-4k ... kleaf@build-host ... #1 SMP PREEMPT Thu Aug 20 09:40:32 UTC 2026` — **no** el kernel Fase 1 (`6.6.118-4k ... lucas@lucas-ThinkPad-E570 ... Ubuntu clang 18.1.3`).
- Propiedades en recovery: `ro.build.version.incremental=OS4.0.1.1.XPZMI`, `ro.boot.slot_suffix=_b`.

### Evidencia en pstore (leída con root en Android normal)

- `/sys/fs/pstore/console-ramoops-0` (`analysis/phase2/console-ramoops-0.txt`, 203 506 B, SHA-256 `eae303f2…`): corresponde a un arranque con **kernel stock** y cmdline `… bootmonitor.bootmode=recovery …`; incluye `magiskinit: Charger mode or ramdisk is recovery, abort`. **No contiene** ninguna traza de `Linux version 6.6.118-4k (lucas@lucas-ThinkPad-E570)` ni panic del kernel Fase 1.
- `/sys/fs/pstore/pmsg-ramoops-0` (`analysis/phase2/pmsg-ramoops-0.txt`, 101 214 B, SHA-256 `749d1594…`): contiene logs de recovery con `recovery: [0.001009] I:Boot command: boot-recovery` y la secuencia de menú (`GetMenuSelection`, `mi_screen: chosen_item[0]`, `enter finish_recovery`). Es decir, el bootloader/recovery registró un arranque en modo **boot-recovery**, no un arranque normal con el kernel Fase 1.
- No se encontró un `console-ramoops` del kernel Fase 1: o bien el bootloader no lo ejecutó, o falló antes de dejar traza en pstore y el posterior arranque de recovery sobrescribió ramoops. No hay evidencia suficiente para distinguir ambos casos.

### Intentos de salida y recuperación

- Tras el intento, `adb reboot` desde recovery y `fastboot reboot` normal volvieron a recovery en ese momento (el dispositivo seguía con `Boot command: boot-recovery`).
- El usuario reinició manualmente el dispositivo; entonces arrancó **Android normal** correctamente (estado `device`).

## 6. Estado final y verificación de integridad

Tras el reinicio manual del usuario:

- `adb state=device`, `sys.boot_completed=1`, `ro.build.version.incremental=OS4.0.2.0.XPZMIXM`, slot `_b`, `uname -r=6.6.118-android15-8-g0908354dac1b-ab16143355-4k` (kernel stock original).
- SystemUI y launcher activos (`pidof com.android.systemui com.miui.home` → `3862 3871`), pantalla `Physical size: 2136x3200`, Wi‑Fi habilitado. Android funcional normal.
- **Hashes actuales de particiones en la tablet comparados con los backups** (leídos con root desde la tablet):

| Partición | SHA-256 actual en tablet | Igual al backup |
|---|---|---|
| `boot_b` | `ccea0a19ddcd0e245f376a197dfa2191f9722ab5a14aec3d26dd8d3e4590f2aa` | ✅ |
| `init_boot_b` | `1a866dbbf009e5401c1d6ed1b4d4fb80dba0e2e675e4ddf9cc94537be598d9cd` | ✅ |
| `vendor_boot_b` | `5cfc1d847391f2457f8f33227e0b5429e635fb66284f926dbc8eae77c260b0d7` | ✅ |
| `dtbo_b` | `1da7f147f9ac524cc6febd636af4fb6d7932e44c5afdb37cd98b592815505492` | ✅ |
| `vbmeta_b` | `52f4ae7f43b70ebb4ebe616ac76c3675e762ab5932387e981c470e61a70174af` | ✅ |

- `config.gz` actual del dispositivo (`analysis/phase2/current_config.gz`, SHA-256 `726dd5d3…`): comparado con `phase1.config` difiere solo en las líneas de compilador, `CONFIG_UAPI_HEADER_TEST=y` y las 4 opciones añadidas por Fase 1 (diff 32 líneas), confirmando que el dispositivo sigue con la config stock. El `current_config.gz` actual incluye `CONFIG_ARM64_ERRATUM_4118414=y` (por defecto en el Kconfig; también está `=y` en `phase1.config`).
- **No se ejecutó** `fastboot flash`, `erase`, `set_active`, ni se modificó `vbmeta`, AVB, dm-verity, userdata ni slot activo. La única acción sobre el dispositivo fue `fastboot boot` (RAM) y reinicios.

## 7. Validación funcional del kernel Fase 1: estado

Como el kernel Fase 1 **no llegó a ejecutarse**, ninguno de los puntos de validación post-arranque solicitados se pudo realizar sobre él:

| Comprobación solicitada | Estado | Motivo / evidencia |
|---|---|---|
| `uname` y `/proc/config.gz` muestran kernel Fase 1 | ❌ **NO** | `uname` devolvió el kernel stock de recovery; `/proc/config.gz` actual es el stock de Android normal; no hay traza del kernel Fase 1 |
| `dmesg` sin errores KMI/símbolos/panics | ⛔ No evaluable | No hay `dmesg` del kernel Fase 1; pstore solo contiene el kernel stock de recovery |
| Pantalla, GPU, táctil, Wi‑Fi, Bluetooth, audio, almacenamiento | ⛔ No evaluado sobre Fase 1 | Solo se verificó que Android stock sigue funcional tras recuperar (SystemUI/launcher, pantalla 2136×3200, Wi‑Fi on) |
| Temperaturas, frecuencias, governors, DVFS, CPU idle, suspensión | ⛔ No evaluado sobre Fase 1 | No ejecutado |
| `PID_NS`, `IPC_NS`, `USER_NS`, `POSIX_MQUEUE` en runtime | ⛔ No evaluado | No ejecutado |
| Comparar módulos cargados vs HyperOS original | ⛔ No evaluado | Kernel Fase 1 no ejecutado |
| Reinicio normal y kernel original funcionando | ✅ **SÍ** | Tras reinicio manual del usuario: Android normal con kernel stock original (`6.6.118-android15-8-g0908354dac1b…`) y hashes de particiones intactos |

## 8. Análisis del fallo (hipótesis, no concluyentes)

Evidencia objetiva:

1. `fastboot boot` transfirió la imagen y respondió `OKAY`/`Booting OKAY`, pero el siguiente arranque observado fue **recovery stock** (`boot command: boot-recovery`), con kernel stock y `magiskinit` abortando por modo recovery.
2. No hay traza del kernel Fase 1 en pstore; no se puede afirmar si el bootloader no ejecutó el kernel o si éste falló antes de escribir ramoops.
3. El `boot-test.img` no lleva el footer/AVB embebido del `boot_b` original (firma AVB inválida si se conservara, imposible re-firmar sin clave; regenerar AVB prohibido).
4. El port Arch documenta `fastboot boot` funcionando en **OS4.0.5.0** con imágenes v4 creadas por `mkbootimg` (con ramdisk en la imagen y cmdline específico), no necesariamente en la combinación actual **global OS4.0.2.0** ni con una imagen sin ramdisk/AVB.

Hipótesis a comprobar (sin afirmar ninguna):

- **H1 (bootloader/AVB):** el bootloader de OS4.0.2.0 no arranca una imagen v4 sin AVB/estructura esperada y cae a recovery aunque el bootloader esté desbloqueado; o el `fastboot boot` de esta versión exige una imagen con componentes/verificación distintos.
- **H2 (formato de imagen):** falta de ramdisk en `boot-test.img` o campos de cabecera/cmdline distintos a los que espera el camino `fastboot boot` (aunque el `boot_b` de fábrica tiene `ramdisk_size=0` y cmdline vacío).
- **H3 (fallo temprano del kernel Fase 1):** el kernel Fase 1 arranca y falla antes de dejar rastro en pstore (posible incompatibilidad de compilador/config o de init/vendor modules), y el bootloader/bootmonitor acaba en recovery. El `console-ramoops` actual no permite confirmarlo porque fue sobrescrito por el arranque de recovery.

No se ha intentado ningún flasheo ni se ha tocado AVB/vbmeta para “forzar” el arranque.

## 9. Limitaciones y próximos pasos seguros (no ejecutados)

1. **No repetir a ciegas**: antes de un nuevo intento, preservar evidencia de pstore/después de cada intento y considerar una prueba de control.
2. **Control con kernel stock (diagnóstico):** generar un `boot-test-stock.img` con el **mismo método** (header v4, solo reemplazo de payload, sin AVB) pero con el kernel stock original extraído de `boot_b.img`; si `fastboot boot` de esa imagen también acaba en recovery → problema de formato/aceptación del bootloader (H1/H2), no del kernel Fase 1. Si arranca Android normal con kernel stock → el problema está en el kernel Fase 1 o su Image (H3) y habría que revisar `earlycon`/pstore antes de repetir.
3. **Diagnóstico de imagen**: probar una imagen v4 construida como la del port (con ramdisk propio o con cmdline de la imagen) **solo si se mantiene la restricción de no modificar vbmeta/AVB**; documentar antes si el bootloader de OS4.0.2.0 acepta imágenes sin firma. No alterar `vbmeta`.
4. **Captura temprana**: añadir a la imagen `earlycon`/`keep_bootcon` si es viable y leer pstore/ramoops inmediatamente tras el intento; revisar particiones `oops`/`blackbox` (solo lectura) por si el bootmonitor de Xiaomi registró el motivo.
5. **Compatibilidad de versión**: contrastar el comportamiento con el port Arch (basado en China `OS4.0.5.0.XPZCNXM`) sin mezclar componentes de ROM china en este dispositivo global; no asumir que el bootloader de `OS4.0.2.0` se comporta igual.
6. Solo tras conseguir un arranque real del kernel Fase 1 se ejecutará la batería completa de validación de §7 (uname/config/gz, dmesg/KMI/módulos, hardware, energía, namespaces) y se actualizará este informe.

## 10. Recuperación y estado de artefactos

- **Procedimiento de recuperación:** no fue necesario usar fastboot flash; el dispositivo se recuperó con un reinicio manual. Los backups globales siguen en `/home/lucas/yupei-backup/recovery-global-OS4.0.2.0/` y coinciden con las particiones actuales (§6). Si en el futuro se necesitara restaurar: fastboot flash de `boot_b`, `init_boot_b`, `vendor_boot_b`, `dtbo_b`, `vbmeta_b` desde esos backups verificados (previa confirmación; no realizado ahora) o fastboot ROM global `OS4.0.2.0.XPZMIXM`. La ROM china `OS4.0.5.0.XPZCNXM` sigue separada en `~/Descargas` y no se usó.
- **Artefactos de este intento:**
  - `analysis/phase1/ramboot/boot-test.img` — SHA-256 `1be5b4655004ed7bc6d35dfd5f8a3e15d2b6a08cb15cfd2eed1f91739ebd6288` (36 282 368 B)
  - `analysis/phase1/ramboot/SHA256SUMS` — hashes de boot-test, Image y boot_b original
  - `analysis/phase2/console-ramoops-0.txt`, `pmsg-ramoops-0.txt`, `current_config.gz`, `fastboot-getvar-all.txt`, `boot-test.SHA256SUMS`, `SHA256SUMS.phase2`
- **Declaración de integridad:** no se ejecutó `fastboot flash`, `fastboot erase`, `fastboot set_active` ni ninguna escritura en particiones; `vbmeta`, AVB, dm-verity y userdata quedan intactos; el slot activo sigue siendo `_b`; el dispositivo está en Android normal con el kernel stock original.

## 11. Conclusión

El primer intento de arranque temporal del kernel Fase 1 mediante `fastboot boot` **falló antes de ejecutar nuestro kernel**: el bootloader aceptó la transferencia (`OKAY`), pero el dispositivo arrancó en **recovery stock** (kernel stock, `boot command: boot-recovery`), mostró el aviso de recovery “Couldn't mount filesystem” y no dejó trazas del kernel Fase 1 en pstore. El dispositivo se recuperó completamente con un reinicio manual; Android global `OS4.0.2.0.XPZMIXM` funciona con su kernel original y las cinco particiones de arranque coinciden exactamente con los backups. **La validación funcional de Fase 1 sigue pendiente** y no se declara Docker funcional. No se modificó ninguna partición ni se usó la ROM china.


---

## CORRECCIÓN IMPORTANTE — Evidencia posterior (Fase 2.1, `YUPEI_RAMBOOT_DIFFERENTIAL_ANALYSIS.md`)

La conclusión de §11 (“El primer intento … falló antes de ejecutar nuestro kernel”) queda **corregida** por los registros persistentes `blackbox`/`logfs`/`oops` (mtdoops), que no fueron sobrescritos por recovery:

- El `fastboot boot` **sí descargó y ejecutó** `boot-test.img` (`blackbox`: `Handling Cmd: download:0229a000` → `Download Finished` → `Handling Cmd: boot`; imagen sin AVB, sin ramdisk, cmdline vacío).
- El kernel Fase 1 **se ejecutó** (`oops` 187: `6.6.118-4k #11`, banner de nuestro `Image`, `magiskinit`/init de Android).
- El fallo real fue a los ~3,8 s en userspace Android: (1) `system_dlkm_modprobe.sh` no cargó los módulos de `/system_dlkm` (primer módulo `gzvm.ko`: `Permission denied` → `skip!`), incluido `rfkill.ko`, provocando `Unknown symbol rfkill_*` en `btpower`/`cfg80211`; (2) F2FS no pudo montar `/data` (`charset utf8-12.1.0 not supported`) porque la exportación `utf8_data_table`/`utf8_data_table_new` fue recortada por `CONFIG_TRIM_UNUSED_KSYMS=y` + `CONFIG_UNUSED_KSYMS_WHITELIST="abi_symbollist.raw"` (el kernel stock sí tiene `__ksymtab_utf8_data_table`). `vold` falló y `init` ejecutó `Rebooting into recovery` / `reboot,vold-failed`; de ahí el recovery stock y “Couldn't mount filesystem”.
- Por tanto no fue rechazo del bootloader/AVB ni falta de ramdisk/cmdline. El informe de Fase 2.1 contiene el análisis diferencial, las imágenes de control A/B preparadas y la evidencia reproducible. Las particiones siguen intactas y el dispositivo está en Android global normal.
