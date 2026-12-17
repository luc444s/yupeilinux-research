# YUPEI_DEBIAN_NATIVE_BRINGUP — Bring-up de Debian 13 ARM64 nativo por RAM (Fase 2.2)

**Objetivo:** ejecutar un userspace Linux independiente (Debian 13 ARM64) en Xiaomi Pad 8 (`yupei`, SM8735P) mediante arranque no persistente, **sin** depender de que HyperOS arranque con nuestro kernel.

**Estado de esta fase:** análisis, arquitectura, auditoría y **artefactos preparados y verificados en host** (initramfs BusyBox, rootfs Debian, initramfs Debian combinado y una imagen de sonda para `fastboot boot`). **No se ha ejecutado ningún `fastboot boot` nuevo ni recompilado el kernel todavía.** Cualquier prueba de arranque queda pendiente de confirmación explícita del usuario.

**Restricciones respetadas:** sin `fastboot flash/erase/set_active`, sin tocar `init_boot`, `vbmeta`, AVB ni dm-verity, sin cambio de slot, sin firmware chino en la tablet global, sin montar `userdata` en escritura, sin desactivar `MODVERSIONS` ni falsificar CRC, sin recompilar el kernel hasta demostrar necesidad.

---

## 1. Análisis exhaustivo del port Arch para `yupei`

Fuente: `/tmp/opencode/archpad` (repo git `623f982`; port para HyperOS/China `OS4.0.5.0`). Se han leído `flash.sh`, `tools/mkimages.sh`, `tools/probe-init.sh`, `tools/run-probe.sh`, `initramfs/build-initramfs.sh`, `initramfs/init`, `kernel/yupei-linux.fragment`, `rootfs/build-rootfs.sh`, `rootfs/overlay/usr/lib/yupei/*`, `docs/PORTING.md` y `README.md`.

### 1.1 Empaquetado y arranque de prueba (`flash.sh --test`, `mkimages.sh`)

- `flash.sh --test` solo exige `product=yupei`, `unlocked=yes`, la existencia de `$OUT/boot-test.img` y ejecuta **`fastboot boot "$OUT/boot-test.img"`**. No flashea nada. El `flash.sh` normal sí flashea `vbmeta` stock, `boot`, `init_boot` y `userdata`; **no se usa aquí**.
- `mkimages.sh` empaqueta:
  - `boot.img`: `mkbootimg --header_version 4 --kernel Image --cmdline "firmware_class.path=/vendor/firmware_mnt/image printk.devkmsg=on loglevel=7"`.
  - `init_boot.img`: `mkbootimg --header_version 4 --ramdisk initramfs.cpio.lz4`.
  - `boot-test.img`: kernel + ramdisk propio + cmdline `yupei.debug firmware_class.path=... printk.devkmsg=on loglevel=7`. No añade AVB.
- `initramfs/build-initramfs.sh`: BusyBox estático + `/init`; cpio newc comprimido con **LZ4 legacy** (`lz4 -l -12 --favor-decSpeed`) porque el ramdisk de `vendor_boot` es LZ4 legacy y el kernel concatena ambos.
- `probe-init.sh`/`run-probe.sh`: el port usaba `fastboot flash init_boot` (prohibido en nuestro caso) para insertar un `/init` de sonda con `PROBE=Pn` y `reboot -f`; no es reutilizable sin flasheo.

### 1.2 `initramfs/init` del port (comportamiento y conceptos reutilizables)

1. Monta `proc`, `sysfs`, `devtmpfs`, `devpts`, `configfs`; depende de `CONFIG_DEVTMPFS` que **el kernel Fase 1 no tiene** (`# CONFIG_DEVTMPFS is not set`). Nuestro init de Fase 2.2 usa nodos estáticos + `mdev -s` + enlaces `/dev/block/by-name` por `PARTNAME`.
2. Carga módulos de `/lib/modules` (ramdisk de `vendor_boot`) usando `modules.load`, resolviendo `modules.dep` (dependencias inversas) y `modules.softdep` (`pre:`), respetando `modules.blocklist` y pasando argumentos `<modulo>.<param>=...` desde `/proc/cmdline`. Carga primero `modules.load` (150 módulos: UFS, relojes, reguladores, pinctrl, etc.) y más tarde `modules.load.recovery` (447, superset con USB/diagnóstico/display).
3. Fuerza el controlador USB a modo periférico escribiendo `peripheral` en `/sys/devices/platform/soc/*.ssusb/mode` y `device` en `/sys/class/usb_role/*ssusb-role-switch/role`.
4. Crea gadget **USB NCM** por configfs (`/sys/kernel/config/usb_gadget/g1`, función `ncm.usb0`, VID/PID 0x18D1:0xD001), levanta `usb0` en `172.16.42.1/24`, sirve DHCP con `udhcpd` (172.16.42.2) y lanza `telnetd -b 172.16.42.1 -l /bin/sh`. Este es el mecanismo de shell de depuración probado por el port; lo reutilizamos conceptualmente con implementación propia.
5. `yupei.debug` en cmdline mantiene el shell antes de `switch_root`; `touch /run/continue` o `/run/stay`; `switch_root /newroot /usr/lib/systemd/systemd` para Arch en `userdata`.
6. `start_recorder`/`trace`: escribe vuelo en `/newroot/var/log/...` (requiere montar `userdata`, no permitido para nosotros). Nuestro diseño no monta `userdata`; usa `oops`/`mtdoops`, `pstore`, blackbox y el propio shell USB.
7. `probe`/`PROBE=Pn`: checkpoints por `reboot -f`; idea de diagnóstico temprana; no se usa con flasheo.

### 1.3 Rootfs Arch y scripts de sistema (conceptos)

- `rootfs/build-rootfs.sh`: construye un ext4 completo para `userdata` con Arch Linux ARM, systemd, NetworkManager, sshd, kernel modules GKI + vendor, firmware de `vendor`/`odm` y overlays. **No se reutiliza directamente**: requiere flashear `userdata`, systemd y un rootfs de ~GB; nuestro objetivo es RAM-only y shell mínima.
- Overlays útiles como referencia conceptual:
  - `/usr/lib/yupei/usb-gadget`: NCM + force-peripheral (equivalente a lo integrado en nuestro `/init`).
  - `/usr/lib/yupei/usb-role`: conmutación host/periférico según `/sys/class/typec/port0/data_role`.
  - `/usr/lib/yupei/mount-firmware`: monta `modem`, `dsp`, `bluetooth` y `persist` en **solo lectura** (relevante en fase posterior para Wi-Fi/BT/ADSP; no para la primera shell).
  - `/usr/lib/yupei/wifi-up`: orden Android para `icnss2`/`qca_cld3_wcn7750`, MAC en `persist`, `ini` de `/vendor/etc/wifi`.
  - `/usr/lib/yupei/bluetooth-up`: `btpower`/`rfkill`, `hci_uart`, `btqca`, firmware de `bluetooth`.
  - `docs/PORTING.md` lecciones relevantes: (a) `fastboot boot` **ignora su ramdisk** y el bootloader toma el ramdisk de `init_boot`; (b) `vbmeta` stock debe permanecer (no desactivar verificación); (c) ramdisk LZ4 legacy; (d) `modules.load` no está en orden de dependencias; (e) el controlador USB necesita forzar modo peripheral; (f) no hay VT/fbcon ni salida gráfica en consola; (g) el slot A/B y recuperación por fastboot/power.

### 1.4 Licencias del port Arch (importante para reutilización)

- El repositorio `/tmp/opencode/archpad` **no tiene archivo `LICENSE`/`COPYING` ni cabeceras SPDX** en sus scripts, overlays ni herramientas (búsqueda `find … -iname '*licen*'` y `grep -rn SPDX` sin resultados; solo `tools/gen-font.py` menciona que la fuente generada proviene de `lib/fonts/font_8x16.c`, GPL-2.0).
- Por defecto, la ausencia de licencia implica **todos los derechos reservados**: no debemos copiar literalmente su `init`, scripts, overlays ni herramientas a yupeilinux sin autorización/licencia explícita. Sí podemos reutilizar **ideas, interfaces y hallazgos técnicos** (documentados en `PORTING.md`) y reimplementarlos de forma independiente, como se ha hecho en `analysis/phase2.2/build/init`.
- Los parches de kernel del port son parches para el kernel Linux (GPL-2.0); si en el futuro se necesitan (p. ej. Bluetooth `hci_qca`/`btqca`), se pueden aplicar respetando GPL-2.0 y manteniendo la fuente disponible.
- El firmware/DSP/módulos de Xiaomi/Qualcomm son propietarios y se usan tal cual desde las particiones stock; el rootfs Debian y BusyBox tienen sus propias licencias (GPL y otras) y se distribuyen con sus documentos de copyright en `/usr/share/doc`.

---

## 2. Cómo proporcionar nuestro initramfs mediante `fastboot boot` (análisis y alternativas)

### 2.1 Comportamiento observado del bootloader en `OS4.0.2.0`

- En `blackbox`/UEFI (`analysis/phase2.1/blackbox.bin`) el intento de Fase 2 muestra:
  - `Fastboot=1, Recovery=0`; `Handling Cmd: download:0229a000`; `Download Finished`; `Handling Cmd: boot`.
  - `Loading Image recovery_b`, `Loading Image init_boot_b`, `Loading Image pvmfw_b`, `Booting from slot (_b)`; `Load Image init_boot_b total time: 12 ms`; `Load Image boot_b total time: 1 ms` (en `fastboot boot` no lee el kernel de la partición, usa la imagen descargada).
  - El kernel Fase 1 se ejecutó (oops 187), pero el `/init` y el ramdisk fueron los de `init_boot_b` (Magisk/Android), no un ramdisk de nuestro `boot-test.img` (que además tenía `ramdisk_size=0`).
- `docs/PORTING.md` lección 3, evidencia empírica del port en el mismo dispositivo: **`fastboot boot` ignora el ramdisk de la imagen descargada**; el bootloader siempre toma el ramdisk de `init_boot` (y el vendor ramdisk de `vendor_boot`). Solo sustituye el kernel.
- Por tanto, en el estado actual, un `boot.img` con nuestro **ramdisk propio** + kernel Fase 1 **probablemente no ejecutará nuestro `/init`**: el bootloader concatena `vendor_boot_b` (ramdisk de vendor) + `init_boot_b` (ramdisk Magisk stock) y arranca el `/init` de Magisk. La única forma de verificarlo empíricamente sin escribir es una sonda de arranque, preparada abajo y pendiente de confirmación.

### 2.2 Contenido del `init_boot_b` stock (auditado, solo lectura)

Ramdisk descomprimido (`init_boot_b.ramdisk.lz4`, LZ4 legacy): `.backup/init.xz`, `.backup/.magisk`, `.backup/.rmlist`, `overlay.d/sbin/init-ld.xz`, `overlay.d/sbin/magisk.xz`, `init` (magiskinit), `debug_ramdisk/`, `system/bin/{getprop,setprop,modprobe,start,stop,toolbox_ramdisk,snapuserd,...}`, `system/etc/init/snapuserd.rc`, `second_stage_resources/`, `metadata/`. **No contiene un shell utilizable ni un `/init` de propósito general**; es el init de Magisk para Android. No se puede usar como chainloader sin modificar `init_boot` o `userdata`, prohibido/no persistente.

### 2.3 Alternativas no persistentes evaluadas

| Alternativa | Viabilidad | Motivo |
|---|---|---|
| **A. `fastboot boot` con boot.img v4 + ramdisk propio** | **Incierta; sonda preparada** | El port Arch y el UEFI sugieren que ABL ignora el ramdisk de boot y usa `init_boot`; hay que confirmarlo con la sonda. No modifica particiones. |
| **B. Kernel con initramfs empotrado (`CONFIG_INITRAMFS_SOURCE`)** | **Viable y probablemente necesaria**; requiere 1 recompilación | No toca particiones; se carga con `fastboot boot` de una imagen con kernel+initramfs embebido. Con `CONFIG_INITRAMFS_SOURCE=""` actual no existe. Se puede usar un `/deb-init` único y `rdinit=/deb-init` para no chocar con el `/init` de Magisk del ramdisk externo; así el ramdisk externo de `vendor_boot` sigue aportando `/lib/modules`. Alternativa: `CONFIG_INITRAMFS_FORCE=y` (ignora ramdisk externo; habría que incluir módulos en el initramfs). |
| **C. `kexec` desde Android stock root** | **No disponible** | `CONFIG_KEXEC` y `CONFIG_KEXEC_FILE` están **not set** tanto en stock `/proc/config.gz` como en Fase 1 (`# CONFIG_KEXEC is not set`). No se puede cargar otro kernel/initrd desde el kernel en ejecución. |
| **D. Modificar temporalmente `init_boot` y restaurar** | **Prohibido** | Restricción absoluta: no modificar `init_boot` ni flashear particiones. |
| **E. Reutilizar ramdisk Magisk `init_boot` como entrypoint** | **No útil** | No contiene shell/init alternativo; `magiskinit` exige Android/Magisk y `userdata`; no hay `rdinit` alternativo en el ramdisk stock. |
| **F. Rootfs en `userdata` (Arch) o sistema Android** | **No permitido / no necesario** | `userdata` no se puede montar RW; F2FS cifrado/FBE; además el objetivo es RAM-only. |
| **G. `earlycon`/UART solo** | **Solo diagnóstico** | `CONFIG_SERIAL_QCOM_GENI=y`, `CONFIG_SERIAL_EARLYCON=y`; `console=ttynull` por defecto. No entrega un initramfs. |
| **H. `vendor_boot`/`fastboot boot` de otra partición** | **No aplica** | `fastboot boot` acepta una imagen de boot; no hay comando estándar para sustituir `init_boot`/`vendor_boot` sin escribir. |

### 2.4 Imagen de sonda preparada (para confirmar A, no ejecutada)

`/tmp/opencode/kbuild/analysis/phase2.2/phase2.2-probe-ramdisk.img`:

| Campo | Valor |
|---|---|
| Tamaño | 37 445 632 B |
| SHA-256 | `1e14d7e5933717d77cdb67d62eb2446a51632df8a74d3a56e92245ae4d954912` |
| Header | v4, page 4096, `header_size=1584`, `os_version=0`, `signature_size=0`, `reserved=0` |
| Kernel | `Image` Fase 1, 36 276 736 B, SHA-256 `0778c046bd89b92f0b5b66eeab05c217cbb56e10bca79c097f74f7c6383a2bfa` (offset 4096) |
| Ramdisk | `initramfs-busybox.cpio.lz4` (LZ4 legacy), 1 161 545 B, SHA-256 `1ec205f5b35df5ccd6f63d114513caeafef8767839e515961c9032de53e198a1` (offset 36 282 368) |
| `cmdline` | `rdinit=/init loglevel=7 printk.always_kmsg_dump=1` |
| AVB | 0 bloques `AVB0`, sin footer `AVBf`; `vbmeta_b` no se toca |

Si ABL **honra** el ramdisk del boot.img, nuestro `/init` arrancará, cargará módulos de `vendor_boot` y levantará USB NCM/telnet; si ABL lo **ignora** (lo esperado por el port), se ejecutará el `init_boot_b` stock/Magisk y, con el kernel Fase 1, Android fallará a los ~4 s por F2FS/rfkill y acabará en recovery stock, evidencia ya conocida. La sonda no escribe particiones; solo `fastboot boot`.

### 2.5 Consecuencia y recomendación

- **No recompilar aún**: confirmar primero con la sonda si ABL honra el ramdisk de boot. Si lo honra, se puede avanzar con el `Image` de Fase 1 sin recompilar nada (solo initramfs/rootfs).
- Si la sonda confirma que ABL ignora el ramdisk (lo más probable según `PORTING.md`), **la recompilación mínima del kernel queda justificada** para añadir un initramfs embebido (`CONFIG_INITRAMFS_SOURCE`), sin cambiar KMI/exportaciones/CRC y sin tocar particiones. La configuración recomendada es un initramfs pequeño con `/deb-init` y `rdinit=/deb-init` en `cmdline`, dejando que ABL siga aportando el ramdisk de `vendor_boot` con los módulos stock; si se opta por `CONFIG_INITRAMFS_FORCE=y`, habría que incluir los módulos necesarios dentro del initramfs.

---

## 3. Artefactos preparados en host

Directorio base: `/tmp/opencode/kbuild/analysis/phase2.2/` (manifiesto `SHA256SUMS.phase2.2`).

### 3.1 Rootfs Debian 13 ARM64 mínimo (mmdebstrap)

Construido con **mmdebstrap 1.5.7** (extraído localmente de Debian; se usó `--mode=chrootless` bajo `fakeroot` porque el host no permite `sudo`/montajes) contra `http://deb.debian.org/debian`, suite `trixie`:

```sh
fakeroot mmdebstrap --mode=chrootless --architectures=arm64 --variant=minbase \
  --components=main --keyring=tools/root/usr/share/keyrings \
  --include=busybox-static,kmod,iproute2,usbutils \
  --skip=check/chrootless,check/qemu \
  trixie debian-trixie-rootfs http://deb.debian.org/debian
```

Resultado verificado:

- `debian-trixie-rootfs/`: **162 MB** en disco; paquetes `arm64` (`bash 5.2.37`, `dash`, `coreutils`, `busybox-static 1:1.37.0-6+b9`, `kmod`, `iproute2`, `usbutils`, `apt`, `dpkg`, `base-files`, `base-passwd`, libc, etc.). `file` confirma ELF ARM aarch64; `/bin/sh -> dash`; `/bin/bash` y `/bin/busybox` presentes; **no incluye systemd** (minbase sin `systemd-sysv`; `/sbin/init` no existe), lo cual es adecuado para arranque manual por initramfs/shell. `/etc/shadow` con root bloqueado; el acceso inicial será por shell directa de root en el initramfs (bring-up, solo USB físico).
- `debian-trixie-rootfs.tar.gz`: **53 MB**, empaquetado con owners normalizados `0:0`, SHA-256 `997bb71721a254772d536ab6b81b6713af6e3734585acd3140b4a7527a2b70ce`.
- Verificación de ejecución arm64 en host con `qemu-aarch64-static` (extraído local de `qemu-user-static`): `bash`, `busybox`, `apt` arrancan como ELF aarch64 bajo emulación (p. ej. `BusyBox v1.37.0 (Debian 1:1.37.0-6+b9)`), sin ejecutar init del sistema.

### 3.2 Initramfs BusyBox estático mínimo

Fuente BusyBox: paquete Debian `busybox-static` arm64 `1:1.37.0-6+b9` (`/usr/bin/busybox`, ELF64 aarch64 estático, 1 975 064 B).

- `/tmp/opencode/kbuild/analysis/phase2.2/initramfs-busybox/`: `/bin/busybox`, `/bin/sh -> busybox`, `/etc/yupei-usb.list`, `/init` (`build/init`).
- `build/init` (script propio, 5892 B, sintaxis validada con `busybox sh -n` bajo qemu):
  - Monta `proc`, `sysfs`, `devpts`, `configfs`, `pstore`.
  - Crea nodos estáticos `/dev/{console,null,zero,tty,urandom}` (en cpio y como fallback con `mknod`) porque **Fase 1 no tiene `CONFIG_DEVTMPFS`**.
  - Ejecuta `mdev -s` y crea `/dev/block/by-name/<PARTNAME>` leyendo `/sys/class/block/*/uevent`; así funcionan `/dev/block/by-name/oops` y las rutas de firmware si se usan después.
  - Carga `modules.load` desde el ramdisk de `vendor_boot` resolviendo `modules.dep`/`modules.softdep`/`modules.blocklist` y pasando argumentos `<mod>.<param>=` de `/proc/cmdline`; después carga `pm8941-pwrkey`, `block2mtd`, `mtd`, `mtd_blkdevs`, `mtdblock`, `mtdoops` (diagnóstico persistente en `oops`) y el cierre de dependencias USB de `build/usb-modules.list` (41 módulos, generado desde `modules.dep`).
  - Fuerza USB a peripheral (`/sys/devices/platform/soc/*.ssusb/mode`, `/sys/class/usb_role/*ssusb-role-switch/role`), espera UDC, crea gadget configfs **NCM** (`ncm.usb0`, VID/PID `0x18D1:0xD002`), levanta `usb0` en `172.16.42.1/24`, arranca `udhcpd` (172.16.42.2) y `telnetd` en `172.16.42.1:23` con shell `/bin/bash` si existe, si no `/bin/sh`.
  - No monta `userdata` ni ninguna partición de datos; todo el rootfs vive en RAM.
  - Mantiene PID 1 vivo y recolecta hijos.
- Empaquetados (cpio newc con owners 0:0 y nodos de dispositivo codificados sin root):
  - `initramfs-busybox.cpio` — 1 983 292 B — SHA-256 `ff54ce5207f9c249408d34c7a11222f9dde1974858bce0b1c273dde61d9f5b90`
  - `initramfs-busybox.cpio.gz` — 995 KB — SHA-256 `3aee11057f231254112a672c9f57e12369bb3b4e8c6c83f083786afb82e9b4fb`
  - `initramfs-busybox.cpio.lz4` (LZ4 legacy, magic `02 21 4c 18`) — 1 161 545 B — SHA-256 `1ec205f5b35df5ccd6f63d114513caeafef8767839e515961c9032de53e198a1`

### 3.3 Initramfs Debian combinado (rootfs Debian + `/init` en RAM)

- `initramfs-debian-trixie.cpio`: **158 616 168 B** (152 MiB), 5850 entradas, `/init` + rootfs Debian completo + `/etc/yupei-usb.list` + nodos `/dev`; SHA-256 `9614ac86e151a0f116a2ef74b92954ccca5bb1a6921f52fbb6cf97ebd690d49d`.
- `initramfs-debian-trixie.cpio.gz`: **~54 MB** (63 584 581 B comprimido), SHA-256 `42b0515a664f22ca7b50609794a2c38a6115a449e2c8f7bd2417a9233c73b488`.
- `initramfs-debian-trixie.cpio.lz4` (LZ4 legacy): **61 MB**, SHA-256 `ba79a428fa6062f43ad594266578bb92385e1ef424058cb38344e57cf2ca42e5`.
- Con el `Image` Fase 1 (36,3 MB) + initramfs gzip (54 MB), la imagen de boot embebida rondaría **~90 MB**, por debajo de los 96 MiB (`0x6000000`) de `boot_b` pero muy cerca del límite; además el arranque desde RAM requiere descomprimir ~159 MB (sin problema con 8 GB de RAM). Para la primera shell se recomienda la vía en dos etapas: initramfs BusyBox pequeño (995 KB) + subir el rootfs Debian por USB NCM a `/tmp` (tmpfs RAM) o empotrar el combinado solo tras medir el tamaño real del kernel recompilado. El rootfs Debian puede reducirse aún más eliminando `doc/man/locale` (~48 MB sin comprimir) si se necesita margen.

### 3.4 Imagen de sonda

`phase2.2-probe-ramdisk.img` — 37 445 632 B, SHA-256 `1e14d7e5933717d77cdb67d62eb2446a51632df8a74d3a56e92245ae4d954912`; inspección en `probe-image-inspect.json`: kernel SHA `0778c046…` (Fase 1), ramdisk SHA `1ec205f5…` (initramfs BusyBox LZ4 legacy), cmdline `rdinit=/init loglevel=7 printk.always_kmsg_dump=1`, sin AVB. **No ejecutada.**

---

## 4. Transporte de shell y dependencias de módulos

### 4.1 Transporte primario: USB NCM + telnet

- Opciones del kernel Fase 1 verificadas: `CONFIG_USB_CONFIGFS=y`, `CONFIG_USB_CONFIGFS_NCM=y`, `CONFIG_USB_F_NCM=y`, `CONFIG_USB_LIBCOMPOSITE=y`, `CONFIG_USB_U_ETHER=y`, `CONFIG_USB_GADGET=y`, `CONFIG_USB_DWC3=y`, `CONFIG_USB_DWC3_DUAL_ROLE=y`, `CONFIG_USB_ROLE_SWITCH=y`, `CONFIG_TYPEC_UCSI=y`, `CONFIG_CONFIGFS_FS=y`, `CONFIG_SERIAL_QCOM_GENI=y`, `CONFIG_SERIAL_QCOM_GENI_CONSOLE=y`.
- En host Linux: tras arrancar el initramfs, debe aparecer una interfaz USB CDC NCM (nombre `usb0`/`enx…`); configurar `172.16.42.2/24` y `telnet 172.16.42.1` (el `udhcpd` del gadget asigna 172.16.42.2). Comandos reproducibles en host:
  ```sh
  ip -br link                      # localizar interfaz NCM nueva
  sudo ip link set <iface> up
  sudo ip addr add 172.16.42.2/24 dev <iface>
  telnet 172.16.42.1               # shell root en RAM (initramfs o Debian)
  ```
- Alternativa/fallback: USB ACM (`CONFIG_USB_CONFIGFS_ACM=y`, `CONFIG_USB_F_ACM=y`, `CONFIG_USB_U_SERIAL=y`) expondría `/dev/ttyACM0` en host y `/dev/ttyGS0` en dispositivo; no se activa en la primera sonda para reducir variables (NCM es el mecanismo ya probado por el port). UART de depuración: `CONFIG_SERIAL_QCOM_GENI=y`, `CONFIG_SERIAL_QCOM_GENI_CONSOLE=y`, `CONFIG_SERIAL_EARLYCON=y`; `console=ttynull` por defecto, por lo que **no hay consola gráfica ni fbcon** (`CONFIG_VT` off, `CONFIG_DRM_FBDEV_EMULATION` off).

### 4.2 Módulos imprescindibles (desde `vendor_boot` para la shell)

- **Almacenamiento/SoC base**: `modules.load` de `vendor_boot` (150 módulos) incluye `pinctrl-tuna/kera/sun`, `clk-qcom`, `clk-rpmh`, `gcc-tuna/kera/sun`, `dispcc-*`, `rpmh-regulator`, `arm_smmu`, `qcom-spmi-pmic`, `sdhci-msm`, `cqhci`, `ufs_qcom`, `phy-qcom-ufs-*`, `qcom-scm`, `gunyah_loader`, `gh_*`, `hwid`, `socinfo`, etc. **No se monta `userdata`**; solo se necesita enumeración UFS y `/dev/block/by-name` para diagnóstico/firmware futuro.
- **USB gadget**: cierre de 41 módulos calculado con `modules.dep` (`build/usb-modules.list`): `dwc3-msm`, `phy-msm-ssusb-qmp`, `phy-msm-m31-eusb2`, `phy-msm-snps-eusb2`, `repeater`, `repeater-qti-pmic-eusb2`, `redriver`, `wcd_usbss_i2c`, `ucsi_qti_glink`, `qti_pmic_glink`, `pmic-glink-debug`, `nb7vpq904m` + dependencias (`qcom-scm`, `gh_rm_drv/dbl/msgq/arm_drv`, `smem`, `hwid`, `socinfo`, `minidump`, `mem_buf_dev`, etc.). Todos existen en el ramdisk de `vendor_boot` (comprobado: 0 ausentes).
- **Diagnóstico**: `pm8941-pwrkey`, `block2mtd`, `mtd`, `mtd_blkdevs`, `mtdblock`, `mtdoops` (también en `vendor_boot`); `init` los carga temprano.
- **Pantalla (fase posterior)**: `msm_drm` (`stock_vendor_dlkm/modules.load:536`, también ramdisk recovery línea 439) y `msm_kgsl` (`:562`); dependen de decenas de módulos vendor (ADSP/remoteproc, SMMU, sinc, DRM helpers, etc.) y firmware de `vendor/odm`; no necesarios para la shell (sin VT/fbcon; panel no se inicializa).
- **Conectividad (fase posterior)**: `icnss2` (`:298/:415`), `qca_cld3_wcn7750` (`:296/:413`), `wlan_firmware_service`, `cnss_nl`, `cnss_prealloc`, `cnss_utils`, `qcom_q6v5_pas`, `adsp_loader_dlkm`; requieren firmware, `/vendor/etc/wifi`, MAC en `persist` (solo lectura) y `rfkill`. Bluetooth: `btpower` (`:406/:513`) depende de `rfkill`, `cnss_utils`, `qcom_aoss`, `pinctrl-msm`; `hci_uart`/`btqca` para el attach. **`rfkill.ko` está en `system_dlkm` y ahora no carga con Fase 1** (ver auditoría); Wi-Fi/BT quedan bloqueados hasta resolver módulos GKI/firma, no son necesarios para la shell.
- **Firmware/particiones**: los módulos USB/SoC de `vendor_boot` no requieren firmware de `vendor`; para Wi-Fi/display/audio hará falta montar en **solo lectura** `modem`, `dsp`, `bluetooth` y `persist` (como `mount-firmware` del port) o copiar firmware al rootfs; nunca `userdata` RW.

---

## 5. Auditoría de `system_dlkm`, `vendor_dlkm` y `vendor_boot`

| Conjunto | Módulos / tamaño | Firma | Vermagic / release | Listas / dependencias | Restricciones observadas |
|---|---|---|---|---|---|
| **`system_dlkm`** (`/system_dlkm/lib/modules/6.6.118-android15-8-g0908354dac1b-ab16143355-4k/`) | 96 `.ko`, 7.4 MB | **Todos firmados** (`~Module signature appended~`, clave GKI stock) | `6.6.118-android15-8-g0908354dac1b-ab16143355-4k` | `modules.load` 78 entradas; primera `kernel/arch/arm64/geniezone/gzvm.ko`; línea 63 `kernel/net/rfkill/rfkill.ko` | `/vendor/bin/system_dlkm_modprobe.sh` recorre el dir; si el primer `modprobe gzvm.ko` falla → `skip!` y **no carga ninguno** de los 78. En Fase 1 (`uname -r=6.6.118-4k`, clave de firma propia) `gzvm.ko` falla con `Permission denied` (ver `oops` 187); por eso `rfkill.ko` no se carga y `btpower`/`cfg80211` dan `Unknown symbol rfkill_*`. No se deben falsificar CRC ni desactivar MODVERSIONS; para usarlos habría que resolver release/firma/claves o aportar módulos propios compatibles. |
| **`vendor_boot`** (`vendor_boot_b.img`, ramdisk `/lib/modules`) | 449 `.ko`, ~86 MB | **No firmados** (0 con `sig_key`) | `6.6.57-android15-8-gac38060c57b2-4k` (vendor) | `modules.load` 150; `modules.load.recovery` 447; `modules.dep` 449; `modules.softdep` 37; `modules.blocklist` 63 | Se cargan en Fase 1 pese a `6.6.57` vs `6.6.118`/`-4k` porque `same_magic()` ignora la release cuando el módulo tiene CRCs (`MODVERSIONS`) y `CONFIG_MODULE_SIG_PROTECT=y` permite módulos no firmados; los **CRC de símbolos** siguen siendo obligatorios y `check-kmi.py` verificó 852 módulos stock contra 4274 símbolos exportados: OK. |
| **`vendor_dlkm`** (`stock_vendor_dlkm/` extraído de global) | 403 `.ko`, ~118 MB | **No firmados** (0 con `sig_key`) | `6.6.57-android15-8-4k` / `6.6.57-android15-8-gac38060c57b2-4k` | `modules.load` 565 entradas; `cfg80211` depende de `rfkill`; `btpower` de `rfkill`; `msm_drm`/`msm_kgsl` para pantalla/GPU | Necesarios en fases posteriores (display, Wi-Fi/BT); no están en el ramdisk `vendor_boot`; habría que copiarlos al rootfs Debian en RAM o montar `vendor_dlkm` de solo lectura (lógico dentro de `super`, no montado ahora). No mezclar con la ROM china. |

- **`MODVERSIONS`**: `CONFIG_MODVERSIONS=y` en stock y Fase 1; no se ha desactivado ni se falsificarán CRCs. `CONFIG_MODULE_SIG_PROTECT=y`; `CONFIG_TRIM_UNUSED_KSYMS=y` con `CONFIG_UNUSED_KSYMS_WHITELIST="abi_symbollist.raw"` (en Fase 1 faltó la exportación `utf8_data_table`, causa del fallo F2FS de Android; no afecta a Debian/BusyBox, pero es un antecedente a corregir si se quiere Android/HyperOS o módulos que la usen).
- **`vendor_dlkm`/`vendor_boot` contienen módulos GPL y propietarios**; los `.ko` de Xiaomi/Qualcomm se usan desde el stock; no se recompilan porque parte de sus fuentes no está publicada (ver `PORTING.md`).

---

## 6. Diagnóstico persistente/recuperable para fallos tempranos

- **`oops`/`mtdoops` (persistente, probado en Fase 2):** el kernel stock/Fase 1 tiene cmdline `block2mtd.block2mtd=/dev/block/by-name/oops,2097152,0 mtdoops.mtddev=0 mtdoops.record_size=2097152 mtdoops.dump_oops=1 printk.always_kmsg_dump=1`, y `mtdoops` volcó el `LAST KMSG` de Fase 1 en el registro `oops` 187 pese a que `pstore` fue sobrescrito. Nuestro `init` carga `block2mtd`/`mtd`/`mtdoops` temprano y crea `/dev/block/by-name/oops`; **no escribe manualmente particiones** (el volcado lo hace el mecanismo de diagnóstico del kernel ya configurado). Leer `oops` es la primera acción tras cualquier fallo.
- **`pstore`/`ramoops`:** `CONFIG_PSTORE_RAM/CONSOLE/PMSG=y`; región DT 4 MiB en `0xA3500000` (console 2 MiB, pmsg 2 MiB). El init monta `pstore` en `/sys/fs/pstore`; sirve si se lee antes de reiniciar en recovery, pero se sobrescribe en arranques posteriores.
- **`blackbox`/`logfs`:** UEFI/ABL logs persistentes (`blackbox` 164 MiB, `logfs` 8 MiB), útiles para confirmar si el kernel fue cargado/descargado, boot mode, etc. En boot corto (<30 s) el bloque de kernel de `blackbox` puede ser de un arranque previo; no confundirlo con el UEFI log.
- **Diagnóstico antes de que Linux inicialice pstore:** `earlycon`/`keep_bootcon` + `earlycon=msm_geni_serial,0x898000` (UART; requiere hardware/cable) y `printk.always_kmsg_dump=1` en cmdline; `oops` solo funciona si `mtdoops` se carga (nuestro init lo hace; para fallos antes de init no habrá `oops` de kernel, solo `blackbox` UEFI). Evitar `console=ttynull` si se usa UART; no hay fbcon/VT.
- **Recuperación:** cada arranque es no persistente; si el initramfs se cuelga o USB no responde, un reinicio manual (Power) vuelve a Android stock. Antes/después de cada prueba verificar `adb state`, `sys.boot_completed`, `uname -r` y hashes de `boot_b/init_boot_b/vendor_boot_b/dtbo_b/vbmeta_b/recovery_b` contra los backups; **nunca** flashear.

---

## 7. ¿Es posible ejecutar Debian completamente desde RAM sin montar `userdata`?

**Sí.** Todo el diseño lo permite y es la vía recomendada:

- El rootfs Debian (162 MB sin comprimir; 53 MB tar.gz; 54 MB cpio.gz) se puede:
  1. **Empotrar en el initramfs** (`initramfs-debian-trixie.cpio.gz`, ya preparado) para que el kernel lo descomprima en `rootfs`/RAM y ejecute `/init`; no se toca `userdata`.
  2. **Cargarlo en dos etapas** (recomendado para el primer arranque): initramfs BusyBox mínimo (995 KB) → shell USB NCM → subir `debian-trixie-rootfs.tar.gz` desde el host por USB NCM (p. ej. `nc`/`tftp`/`httpd` de BusyBox) a un `tmpfs` en RAM (`/run` o `/tmp`) y extraerlo en `/newroot`; luego `chroot /newroot /bin/bash` o `switch_root`. No se necesita `userdata`, FBE ni claves de Android.
- Capacidad: 8 GB de RAM frente a ~160 MB (o ~54 MB comprimido) de rootfs; no hay swap ni persistencia (esperado en RAM-boot). Los logs de la sesión se pierden al reiniciar salvo `oops`/`blackbox`/lo que se copie por la red USB.
- `userdata` no se monta en ningún modo (ni lectura): no es necesario y evita riesgos de F2FS/FBE/escritura.
- Limitación de entrega: `fastboot boot` con ramdisk propio está por confirmar (sonda); si ABL lo ignora, hará falta el kernel con initramfs embebido para llevar el initramfs a RAM, pero el rootfs Debian en sí sigue siendo RAM-only.

---

## 8. Qué soluciones del port Arch podemos reutilizar (respetando licencias)

**Reutilizable como idea/interface (reimplementado):**

- Estrategia de carga de módulos vendor desde el ramdisk de `vendor_boot` (`modules.load` + `modules.dep` + `modules.softdep` + `modules.blocklist` + argumentos por cmdline).
- Gadget USB NCM por configfs y forzado de `dwc3` a peripheral; idea de `usb-role` para alternar host/peripheral.
- Esquema de depuración `yupei.debug`/shell USB antes de rootfs; idea de checkpoints `PROBE`.
- Montaje **en solo lectura** de firmware (`modem`/`dsp`/`bluetooth`/`persist`) y orden conceptual de Wi-Fi/BT (fases posteriores).
- Hallazgos de `docs/PORTING.md` (ramdisk LZ4 legacy, `vbmeta` stock, `fastboot boot` solo kernel, sin VT/fbcon, etc.).

**No reutilizable sin permiso/licencia explícita:** código literal de `initramfs/init`, `usb-gadget`, `usb-role`, `wifi-up`, `bluetooth-up`, `mount-firmware`, scripts de build, overlays systemd, `check-kmi.py`/tools, etc. (repositorio sin LICENSE/SPDX). Nuestro `build/init` es una implementación original para yupeilinux; el rootfs Debian/BusyBox conserva sus licencias y documentos en `/usr/share/doc`. Los parches de kernel, si se usan, son GPL-2.0; el firmware/módulos Xiaomi/Qualcomm son propietarios y se toman del stock sin red, sin mezclar global/china.

---

## 9. Plan de ejecución reproducible y compuertas de confirmación

### Estado previo capturado (2026-12-17T16:27:35Z, sin arranque de Fase 2.2)

Android normal global `OS4.0.2.0.XPZMIXM`, slot `_b`, `sys.boot_completed=1`, kernel stock `6.6.118-android15-8-g0908354dac1b-ab16143355-4k`, SystemUI/launcher activos. Hashes actuales = backups: `boot_b ccea0a19…`, `init_boot_b 1a866dbb…`, `vendor_boot_b 5cfc1d84…`, `dtbo_b 1da7f147…`, `vbmeta_b 52f4ae7f…`; `recovery_b acb13096…` (referencia). Archivos en `analysis/phase2.2/phase2.2-pre-state.txt` y `phase2.2-pre-partition-hashes.txt`.

### Paso 0 (hecho): preparación host

Artefactos listos en `/tmp/opencode/kbuild/analysis/phase2.2/` (`SHA256SUMS.phase2.2`): initramfs BusyBox, rootfs Debian + tar, initramfs Debian combinado, sonda `phase2.2-probe-ramdisk.img`, logs de auditoría y estado.

### Paso 1 (pendiente de tu confirmación individual): sonda de prioridad de ramdisk

- Entrar en fastboot (`adb reboot bootloader`), verificar `product=yupei`, `current-slot=b`, `unlocked=yes`, y ejecutar **solo**:
  ```sh
  fastboot boot /tmp/opencode/kbuild/analysis/phase2.2/phase2.2-probe-ramdisk.img
  ```
- **Si ABL honra el ramdisk propio:** aparecerá dispositivo USB NCM; el host configura 172.16.42.2/24 y `telnet 172.16.42.1` da shell BusyBox (`uname -r = 6.6.118-4k`); no hizo falta recompilar kernel. Recoger `/run/initramfs.log`, `dmesg`, `ip addr`, `ls /lib/modules`, `/sys/class/udc`, y verificar hashes de particiones.
- **Si ABL ignora el ramdisk (esperado):** se ejecutará `init_boot_b` Magisk con el kernel Fase 1; Android fallará a ~4 s (F2FS/rfkill) y entrará en recovery stock; no responde telnet. Reiniciar manualmente si es necesario; leer `oops`/`blackbox`; verificar hashes. Esto demuestra la necesidad de la vía B (initramfs embebido).

### Paso 2: si la sonda confirma que el ramdisk de boot.img se ignora — recompilación mínima justificada (requiere nueva confirmación)

- Mantener configuración KMI de Fase 1 sin cambios (sin tocar `MODVERSIONS`/whitelist/CRC; no es necesario habilitar opciones que cambien layouts para la primera shell).
- Añadir **solo** `CONFIG_INITRAMFS_SOURCE` apuntando a `initramfs-busybox` (o un directorio staging con `/deb-init` único) y cambiar el script a `/deb-init`; construir con `make ... Image` usando `-j$(nproc)`; colocar `/deb-init` en el initramfs y arrancar con `cmdline` que incluya `rdinit=/deb-init` (el `/init` del ramdisk Magisk externo no lo pisa). El ramdisk de `vendor_boot` seguirá aportando `/lib/modules` en el overlay externo; si se usara `CONFIG_INITRAMFS_FORCE=y`, habría que incluir los módulos USB/SoC dentro del initramfs.
- Verificar que el `Image` mantiene las exportaciones/CRC de Fase 1 (repetir comparación estática; sin falsificar CRCs), construir una imagen `fastboot boot` v4 sin AVB (kernel + cmdline; no requiere ramdisk si es embebido) y pedir confirmación individual antes del arranque.

### Paso 3: shell nativa mínima sobre USB NCM (confirmación antes de cada arranque)

- Arrancar, comprobar en host USB NCM + telnet `172.16.42.1`; recoger `uname -a`, `/proc/cmdline`, `/run/initramfs.log`, `lsmod`/`/sys/module`, `ip addr`, `cat /sys/class/udc/...`, `/sys/fs/pstore`; verificar que **no** se montó `userdata` (`mount`).
- Si USB NCM no aparece: mirar `oops`/`pstore`/`blackbox`, probar fallback ACM (`ttyGS0`) o UART (`earlycon=msm_geni_serial,0x898000` si se dispone de cable), sin flashear.

### Paso 4: Debian nativo en RAM

- **Ruta recomendada (dos etapas):** con la shell USB arriba, subir `debian-trixie-rootfs.tar.gz` (53 MB) desde host por USB NCM a RAM (`/run`/tmpfs), extraer en `/newroot` (nunca `userdata`), montar allí `proc`/`sys`/`devpts`/`dev` con nodos estáticos o bind, y ejecutar `chroot /newroot /bin/bash` o `switch_root /newroot /bin/bash` (para un primer shell; systemd no está en minbase). Verificar `cat /etc/debian_version`, `uname -r` (6.6.118-4k), `mount`, `ls /`, y ausencia de montaje de `userdata`.
- **Ruta combinada:** usar `initramfs-debian-trixie.cpio.gz` como initramfs empotrado/entregado (54 MB); el `/init` propio monta todo y el shell telnet ya es Bash de Debian; cuidado con el tamaño del Image (~90 MB < 96 MiB) y con el orden de overlays si se deja el ramdisk externo.
- Después: añadir solo lo siguiente en orden de prioridad: (1) diagnóstico y estabilidad de shell, (2) almacenamiento/lectura de firmware en solo lectura si se requiere, (3) pantalla (`msm_drm`, `msm_kgsl`, firmware) —no hay consola gráfica por defecto—, (4) Wi-Fi/BT tras resolver `rfkill`/`system_dlkm` firmado, (5) systemd/Docker/multimedia solo cuando la shell nativa sea estable.

### Paso 5: verificación y recuperación después de cada prueba

- Tras cada prueba: comprobar `adb devices` / estado, `sys.boot_completed=1`, `uname -r` stock, y hashes de `boot_b`, `init_boot_b`, `vendor_boot_b`, `dtbo_b`, `vbmeta_b` contra backups; no ejecutar `flash`/`erase`/`set_active`; si hay recovery, reinicio manual y recogida de `oops`/`blackbox`/`pstore`.

---

## 10. Bloqueos y riesgos identificados

1. **Prioridad de ramdisk de `init_boot` en ABL** (principal bloqueo de entrega de initramfs por `fastboot boot`); sonda preparada, resultado pendiente de confirmación. Si se confirma, la recompilación mínima con initramfs empotrado es necesaria; no hay `kexec` (`CONFIG_KEXEC/KEXEC_FILE` off) ni otra vía no persistente limpia.
2. **`system_dlkm` firmado**: 96 módulos GKI firmados con clave stock; no cargan con Fase 1 (release distinto/clave no confiable; `gzvm.ko` falla con `Permission denied`, script se salta todo el directorio incluido `rfkill.ko`). Esto bloquea Wi-Fi/BT (vía `rfkill`) y algunos módulos GKI hasta resolver el esquema de módulos (no es necesario para shell/BusyBox/Debian mínimo).
3. **Sin `CONFIG_DEVTMPFS`/`VT`/`FHANDLE`/`TMPFS_XATTR` en Fase 1**: la shell BusyBox/Bash funciona con nodos estáticos + `mdev`, sin consola gráfica; systemd/udev y gráficos quedan para una fase posterior que probablemente requiera recompilación KMI-safe (opciones ya analizadas por el port en `yupei-linux.fragment`).
4. **Pantalla/conectividad**: módulos en `vendor_dlkm` (no en ramdisk `vendor_boot`), firmware en `vendor/odm/modem/dsp/bt` y MAC en `persist`; no son necesarios para la primera shell; no se ha montado ninguna de esas particiones.
5. **Tamaño de initramfs combinado**: 54 MB gzip + Image 36 MB ≈ 90 MB, cerca del límite de 96 MiB de `boot_b`; usar initramfs mínimo + transferencia USB a RAM o recortar rootfs si se empotra.
6. **Seguridad**: shell root sin autenticación sobre USB durante el bring-up (solo acceso físico); es temporal y aceptable para pruebas controladas; más adelante añadir autenticación/telnet deshabilitado y systemd/SSH.

---

## 11. Resumen de artefactos y hashes

En `/tmp/opencode/kbuild/analysis/phase2.2/` (ver `SHA256SUMS.phase2.2`):

| Archivo | Tamaño | SHA-256 |
|---|---:|---|
| `initramfs-busybox.cpio` | 1,9 MB | `ff54ce5207f9c249408d34c7a11222f9dde1974858bce0b1c273dde61d9f5b90` |
| `initramfs-busybox.cpio.gz` | 995 KB | `3aee11057f231254112a672c9f57e12369bb3b4e8c6c83f083786afb82e9b4fb` |
| `initramfs-busybox.cpio.lz4` | 1,2 MB | `1ec205f5b35df5ccd6f63d114513caeafef8767839e515961c9032de53e198a1` |
| `initramfs-debian-trixie.cpio` | 152 MB | `9614ac86e151a0f116a2ef74b92954ccca5bb1a6921f52fbb6cf97ebd690d49d` |
| `initramfs-debian-trixie.cpio.gz` | 54 MB | `42b0515a664f22ca7b50609794a2c38a6115a449e2c8f7bd2417a9233c73b488` |
| `initramfs-debian-trixie.cpio.lz4` | 61 MB | `ba79a428fa6062f43ad594266578bb92385e1ef424058cb38344e57cf2ca42e5` |
| `debian-trixie-rootfs.tar.gz` | 53 MB | `997bb71721a254772d536ab6b81b6713af6e3734585acd3140b4a7527a2b70ce` |
| `phase2.2-probe-ramdisk.img` | 37 MB | `1e14d7e5933717d77cdb67d62eb2446a51632df8a74d3a56e92245ae4d954912` |
| `build/init` | 5,8 KB | `4dc9237607e110062e3edb3dc6507e3255b7c715715e8c1a37c1aa7a79e84025` |
| `build/usb-modules.list` (41 módulos) | — | `31289c9b32f5b1e571626345f57f2fafc91bc9fa951aa432b98566648342526a` |
| `build/build_cpio.py` | — | `684363ec57da6a68e020b2b5d05b2f25aa101b740cf56be544be02f9b0e99d3f` |

**Siguiente acción:** solicitar confirmación individual para ejecutar la sonda `fastboot boot phase2.2-probe-ramdisk.img` (Paso 1). No se ejecutará ningún arranque hasta recibirla.
