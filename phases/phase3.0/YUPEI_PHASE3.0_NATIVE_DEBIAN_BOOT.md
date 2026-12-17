# YUPEI_PHASE3.0_NATIVE_DEBIAN_BOOT — Arranque nativo de Debian 13 ARM64, systemd, rootfs persistente, pantalla y táctil

**Dispositivo:** Xiaomi Pad 8 (`yupei`, SM8735P), HyperOS global `OS4.0.2.0.XPZMIXM`, slot activo `_b`, bootloader desbloqueado (`verifiedbootstate=orange`).
**Base de partida:** Fase 2.4 (`YUPEI_PHASE2.4_EMBEDDED_INITRAMFS.md`), kernel `6.6.118-4k`, `Module.symvers` con 4274 símbolos y CRC idénticos a Fase 1 (`sha256 5fb33787…`).
**Estado final:** **COMPLETADA con las limitaciones indicadas en §9** (arranque asistido por host vía `fastboot boot`; rootfs persistente en el host servido por USB NCM/HTTP; sin escribir en particiones internas Android). Validado en dispositivo: systemd como PID 1, `switch_root`, rootfs persistente entre reinicios, pantalla con contenido Linux vía KMS atómico de 2 planos, eventos multitáctiles Linux vía `uinput`, recuperación Telnet exclusivamente en `usb0`, retorno a Android stock y las 6 particiones originales idénticas bit a bit.

---

## 1. Restricciones respetadas

- No se ejecutó `fastboot flash`, `erase`, `set_active` ni ninguna operación destructiva. Solo `fastboot getvar` y `fastboot boot` (no destructivo).
- No se escribió en ninguna partición original de Android. Todas las pruebas de rootfs persistente se apoyan en un `rootfs.tar.gz` alojado en el host y transferido por USB NCM (almacenamiento externo reversible).
- `vbmeta_b`, AVB, dm-verity y slot `_b` intactos. `verifiedbootstate=orange`, `flash.locked=0`, `slot=_b` tras todas las pruebas.
- KMI preservada estrictamente: `Module.symvers` final idéntico byte a byte a Fase 2.4 (4274 símbolos, 0 CRC cambiados, 0 añadidos, 0 eliminados); 852 módulos vendor OK; BTF idéntico; layouts de 17 structs con 0 diferencias.
- Telnet de recuperación ligado **exclusivamente** a `172.16.42.1:23` en `usb0`.
- Artefactos de Fase 2.4 conservados en `/tmp/opencode/kbuild/analysis/phase2.4/`. El `Image` de Fase 2.4 (`1556a327…`) y sus ficheros no se modificaron.
- Se registraron todos los errores reales y se corrigieron de forma incremental (ver §5 y §7).

---

## 2. Resumen de resultados frente a criterios de éxito

| Criterio | Resultado | Evidencia |
|---|---|---|
| Debian arrancado con systemd como PID 1 | **SÍ** | `/proc/1/comm = systemd`, `/proc/1/exe -> /usr/lib/systemd/systemd`, `/proc/1/cgroup = 0::/init.scope`; `systemctl is-system-running = degraded` (solo `dbus.service/socket` fallan, ver §6.4) |
| Rootfs persistente y reinicios reproducibles | **SÍ, con almacenamiento externo en host** | `POST /rootfs.tar.gz` (PUT HTTP) + reinicio a Android + nuevo `fastboot boot` + descarga → `/root/yupei-persist-marker.txt` con SHA-256 `5c4660…` idéntico antes/después (run5→run6) |
| Pantalla mostrando contenido generado desde Linux | **SÍ** | `kmsatomic` (2 planos, atomic commit OK, `plane 96` + `plane 128`, 3200×2136@120, connector 68 DSI-1); confirmación visual del usuario: pantalla de colores/banner visible |
| Eventos táctiles funcionales desde Linux | **SÍ** | `yupei-thp-touch` (`/dev/input/event4`): 12 936 eventos en 19,97 s, 5 slots simultáneos (0–4), 41 pulsaciones, 145 tracking IDs, X 2–2675, Y 4–2120 (`run6/evtest4.log`, `evtest4-summary.json`) |
| Acceso remoto de recuperación disponible | **SÍ** | `ss -ltn`: único listener `172.16.42.1:23` en `usb0`; shell root Debian por Telnet sobre USB NCM |
| Retorno exitoso a HyperOS stock | **SÍ** | `sys.boot_completed=1`, build `CP2A.260605.016`, `slot=_b`, `orange`, `unlocked`, kernel stock `6.6.118-android15-8-…`, SystemUI/NotificationShade activos |
| 6 particiones originales verificadas bit a bit contra backups | **SÍ** | `boot_b ccea0a19…`, `init_boot_b 1a866dbb…`, `vendor_boot_b 5cfc1d84…`, `dtbo_b 1da7f147…`, `vbmeta_b 52f4ae7f…`, `recovery_b acb13096…` idénticos antes y después (run6) |
| Preservar 4274 símbolos KMI y CRC | **SÍ** | `crc_diff.json`: baseline 4274, option 4274, changed 0, removed 0, added 0; `Module.symvers` SHA `5fb33787e8a144b47344b532f18b3d9e5e885bc4b868630135afdb67bf82808c` |
| Compatibilidad 852 módulos vendor | **SÍ** | `checkkmi.txt`: `checked 852 stock modules against 4274 exported symbols: OK` |

---

## 3. Investigación de almacenamiento y estrategia de persistencia

### 3.1 Topología observada (solo lectura, vía Android root)

- LUNs UFS: `sda` (256 GB), `sdb`/`sdc` (xbl/xbl_config A/B, 12 MB), `sdd` (8 MB: ALIGN_TO_128K/cdt/ddr), `sde` (1,5 GB: boot/vendor_boot/dtbo/vbmeta/recovery/modem/dsp/etc. A/B), `sdf` (64 MB: modemst/persist), `sdb`/`sdc` pequeños.
- En `sda`: `super` (`/dev/block/sda33`, 27 262 976 sectores = 13,0 GiB) y `userdata` (`/dev/block/sda34`, 484 151 256 sectores = 242 GB), además de `metadata`, `oops`, `logfs`, `blackbox`, `rawdump`, `rescue`, `vm-persist`, etc. Total **135** entradas en `/dev/block/by-name`.
- `lpdump /dev/block/sda33` (metadatos LP 10.2, slot 1/`_b`): `vendor_b` en el sector 11 866 112 (extensión única de 3 276 688 sectores), `odm_b`, `vendor_dlkm_b`, `system_dlkm_b`, `product_b`, `system_ext_b`, `mi_ext_b`.
- No hay lector SD extraíble: no aparecen `mmcblk*` y el DT no define `cd-gpios`/`non-removable` para tarjeta; `sdhci@8804000` es `mmc1` interno sin uso como almacenamiento externo.
- `userdata` está cifrada (FBE) y gestionada por Android/Keymaster: no es accesible desde el initramfs sin las claves de Android; escribir/repartirla rompería Android y está prohibido sin autorización.
- Firmware vendor/odm se obtuvo en solo lectura desde Android (`/odm/firmware` 7,7 MB, `/vendor/firmware` 8,3 MB) y se copió al rootfs Debian (sin montar `super` en escritura). Se conserva así la cadena de firmware de pantalla/táctil sin modificar particiones.

### 3.2 Opciones evaluadas

| Opción | Resultado |
|---|---|
| Rootfs en `userdata` (Arch) / repartir `userdata` | **Rechazada**: destructiva, FBE, rompe Android; requiere autorización explícita y análisis de riesgos |
| Escribir en `oops`/`rescue`/`vm-persist` | **Rechazada**: son particiones originales; escritura prohibida sin autorización |
| USB OTG / SD externa | **No disponible físicamente** en esta sesión; el DT no muestra SD extraíble y el puerto USB se usa como periférico NCM para recuperación |
| **NBD sobre USB NCM (rootfs ext4 2 GiB en host)** | **Implementado y probado en host** (cliente ARM64 estático `nbd-client.c`, servidor `qemu-nbd` puerto 10809, imagen `disk/yupei-rootfs.ext4` 2 GiB, `mke2fs -d`, propietario 0:0). **No se pudo usar en el kernel final**: `nbd.ko` externo necesita símbolos no exportados por la KMI de Fase 2.4 (`blk_queue_rq_timeout`, `sk_set_memalloc`, `invalidate_disk`, etc.); habilitar `CONFIG_BLK_DEV_NBD=y` en el kernel cambiaba 551 CRC de símbolos exportados (build descartado `Image-INVALID-mixed-crc.img`). Mantener KMI tuvo prioridad. |
| **Rootfs en tmpfs + persistencia externa por HTTP PUT/GET sobre USB NCM** | **ELEGIDA y validada**. El host sirve `http/rootfs.tar.gz`; el initramfs lo descarga y extrae en `/newroot` (tmpfs 3 GiB) y hace `switch_root`. El script `/usr/local/sbin/yupei-save-rootfs.sh` empaqueta `/` (excluyendo `proc/sys/dev/run/tmp` y cachés apt) y lo sube por HTTP PUT al host. Reversible, sin tocar almacenamiento interno. |

### 3.3 Análisis de riesgos pendiente para almacenamiento interno / dual boot

Si en una fase posterior se autoriza persistencia interna o dual boot autónomo, las alternativas y riesgos serían:

1. **Fichero raíz en `userdata` vía Android** (p. ej. `/data/yupei/rootfs.img`): requiere acceso a `userdata` descifrada desde Android (Magisk/Termux) o desde el initramfs con Keymaster/FBE, lo que introduce dependencia de Android/Magisk (prohibida en el objetivo) o de montar `userdata` (no disponible sin claves). Riesgo de corrupción de datos de usuario y de invalidar OTA.
2. **Repartir `userdata` o crear partición nueva**: escritura en tabla de particiones/GPT o `lpmake` sobre `super`; pérdida irreversible de datos de Android, riesgo de brick, ruptura de AVB/OTA; requiere backups completos y autorización explícita.
3. **Usar slot `_a` para Linux** (flashear `boot_a`/`init_boot_a`/`vendor_boot_a` y `set_active a`): permitiría dual boot real Android (`_b`) / Linux (`_a`), pero modifica particiones originales, el mecanismo A/B (`misc`/slot metadata) y probablemente `vbmeta`/AVB; además el bootloader limita intentos por slot y requiere `qbootctl`/marcar boot exitoso. No ejecutado.
4. **USB OTG con SSD/pendrive**: opción más limpia si se dispone de hardware; requiere un hub/adaptador que permita a la vez almacenamiento y recuperación (o red Wi-Fi), y seguiría dependiendo de `fastboot boot` salvo flasheo de arranque.

Ninguna de estas operaciones se ha realizado; la Fase 3.0 se mantiene íntegramente reversible con almacenamiento externo en host.

---

## 4. Implementación: kernel, initramfs y rootfs

### 4.1 Kernel Fase 3.0

- **Configuración:** idéntica a Fase 2.4 salvo `CONFIG_INITRAMFS_SOURCE` apuntando a `analysis/phase3.0/initramfs-embedded.list`. Se descartaron los cambios `DEVTMPFS`, `BLK_DEV_NBD`, `CGROUP_PIDS` porque alteraban CRC de símbolos exportados y no eran imprescindibles (ver §5.2).
- **Recompilación final incremental:** solo regeneró el initramfs empotrado y enlazó `vmlinux`/`Image` (`build-initramfs5.log`, RC=0).
- **`Image` final:** 37 915 136 B, SHA-256 `85d9f93b261c3776da4b97512bc4f0733ee2c62ae476a6ba61b2040a4831ad76`.
- **Initramfs gzip empotrado:** 1 635 068 B, SHA-256 `6f0a4e4d…`; cpio 3 346 944 B (`ab6c3440…`), contiene `/deb-init`, `/yupei/bin/busybox`, `/yupei/bin/sh`, `/yupei/bin/nbd-client`, `/yupei/bin/yupei-watchdog`, `/yupei/etc/yupei-usb.list` y nodos estáticos `/dev/console,kmsg,null,zero,tty,urandom,random,ptmx`.
- **KMI/validación:**
  - `Module.symvers` SHA `5fb33787e8a144b47344b532f18b3d9e5e885bc4b868630135afdb67bf82808c` = Fase 2.4 (4274 símbolos).
  - `crc_diff.json`: `changed 0, removed 0, added 0`.
  - `check-kmi.py`: `checked 852 stock modules against 4274 exported symbols: OK`.
  - BTF: SHA `04b4f32aebe75aa1619b30083359208a1ca9f83b8a513b8c6e377cab74cf783b` = Fase 2.4 (`cmp` idéntico).
  - Layouts (`struct_dump.sh` + `compare_layouts.py`): `compared 17 structs: 0 differences`.

### 4.2 `/deb-init` v4

- Monta `/dev` (devtmpfs si existe; en este kernel sin `DEVTMPFS`, monta **tmpfs** como punto de montaje y crea nodos estáticos; esto es esencial para poder mover `/dev` con `mount --move`), `/proc`, `/sys`, `/dev/pts`, `/sys/kernel/config`, `/sys/fs/pstore`, `/sys/fs/cgroup` (cgroup2) y `/run` (tmpfs).
- Carga módulos desde el ramdisk de `vendor_boot` (`/lib/modules/modules.load` + cierre USB de 41 módulos) con resolución de `modules.dep`/`softdep`/`blocklist`, protección contra ciclos (`ATTEMPTED`) y variables `local`.
- Crea gadget USB NCM configfs (`0x18D1:0xD003`, `yupeilinux phase3.0 native debian`), `usb0` en `172.16.42.1/24`, `udhcpd` para `172.16.42.2` y `telnetd` ligado solo a `172.16.42.1:23`.
- Descarga `rootfs.tar.gz` por `wget` desde `http://172.16.42.2:8000/rootfs.tar.gz`, lo extrae en `/newroot` (tmpfs), copia logs a `/newroot/var/log/`, detiene telnet/udhcpd del initramfs, lanza `yupei-watchdog 150` (auto-reinicio a stock si systemd no levanta recuperación en 150 s), mueve `/proc`, `/sys`, `/run` y `/dev` y ejecuta `exec switch_root /newroot /sbin/init`.
- Envía logs de etapas al host mediante `POST /log` (`wget --post-file`) para diagnóstico.
- Si algo falla, mantiene shell de recuperación en el initramfs.

### 4.3 Rootfs Debian 13 ARM64

- Construido con `mmdebstrap 1.5.7 --mode=chrootless` bajo `fakeroot` (requirió parchear `u!` → `u` en `systemd-network.conf` y usar `--extract-hook`/instalación manual chrootless por incompatibilidad de `systemd-sysusers` del host).
- Paquetes: `systemd-sysv` (systemd 257.13), `udev`, `kmod`, `dbus`, `iproute2`, `usbutils`, `libdrm-tests`, `libdrm-dev`, `evtest`, `procps`, `psmisc`, `strace`, `file`, `pciutils`, `busybox-static`, `libc6-dev`, `linux-libc-dev`, `libgcc-14-dev`; se eliminó `ca-certificates` (postinst incompatible con chrootless).
- Overlay: `/usr/local/bin/yupei-busybox`, `/bin/busybox` (applets `telnetd`, `udhcpd`), firmware `/lib/firmware` (ODM+vendor), módulos vendor en `/opt/yupei/mods/{vendor_dlkm,vendor_boot}` (403+449 `.ko` + `modules.dep`/`softdep`/`load`), `yupei-modload.sh`, `yupei-recovery.sh`, `yupei-save-rootfs.sh`, `yupei-drm-test`, `yupei-recovery.service` (en `sysinit.target.wants` y `multi-user.target.wants`).
- `yupei-recovery.service` (`DefaultDependencies=no`, `After=systemd-udevd.service`): reconfigura `usb0`, `udhcpd`, `telnetd -b 172.16.42.1 -p 23 -l /bin/bash`; solo desarma el watchdog si `ss -ltn` confirma `172.16.42.1:23`; sube su log al host.
- Rootfs final guardado desde el dispositivo: `rootfs.tar.gz` 191 554 822 B, SHA-256 `c554cc0ab309022775792e8f1124c59f295337bb2b035199e43926dda7f335af` (incluye las herramientas de traída de pantalla/táctil y el marcador de persistencia).

### 4.4 Imagen de arranque utilizada

`boot-p30-ram4.img` — 37 920 768 B, SHA-256 `d9c216f28b9affa8f7703627601be2ce14ffa4830b0bedf381d3b863742da4bc` (cabecera Android boot v4, kernel `Image` anterior, ramdisk 0, sin AVB).

Cmdline efectiva (ABL conserva la de `vendor_boot` y añade la nuestra; duplicados nuestros al final):
```
rdinit=/deb-init loglevel=7 printk.always_kmsg_dump=1 yupeilinux.marker=phase3.0.native
yupei.root=ram root=/dev/nbd0 rw
msm_drm.dsi_display0=qcom,mdss_dsi_p82_42_02_0a_dualdsi_dsc_vid:
msm_drm.debugpolicy=0x20 msm_drm.oled_wp=777e7d msm_drm.panel_build_id=Pff
firmware_class.path=/lib/firmware log_buf_len=4M panic=20
systemd.log_target=kmsg systemd.log_level=info
```

---

## 5. Cronología de pruebas y errores reales

### 5.1 Incidente de compilación (descartado)

- Un primer `make -C src O=out-baseline` se ejecutó desde el directorio equivocado y creó `src/out-baseline` con una configuración defconfig distinta (no preservaba KMI); se descartó íntegramente.
- Un segundo intento con `CONFIG_DEVTMPFS=y`, `CONFIG_DEVTMPFS_MOUNT=y`, `CONFIG_BLK_DEV_NBD=y`, `CONFIG_CGROUP_PIDS=y` produjo 551 CRC de símbolos exportados cambiados (`Image-INVALID-mixed-crc.img`, no usado). Causa: esas opciones cambian tipos/enums/macros visibles a `genksyms` (p. ej. `cgroup_subsys`).
- Se restauró la configuración de Fase 2.4 (solo `INITRAMFS_SOURCE` cambia), se reconstruyeron los objetos afectados y se verificó `Module.symvers` idéntico. Evidencia negativa conservada en `analysis/phase3.0/`.

### 5.2 Checkpoints de arranque

| Run | Fecha UTC | Imagen / rootfs | Resultado real | Causa / corrección |
|---|---|---|---|---|
| run1 | 2026-12-17 18:42 | `boot-p30-ram.img` (Image `cabacd…`? initramfs con recuperación multi-user y BusyBox renombrado) | USB NCM OK, descarga HTTP OK, `switch_root` ejecutado, Telnet no volvió | El servicio de recuperación usaba `/usr/local/bin/yupei-busybox`; BusyBox solo reconoce applets si `argv[0]` es `busybox` (`applet not found`). El watchdog no existía aún; pstore solo retuvo el bucle `xiaomi_power` (14 KB). Reinicio manual del usuario. |
| run2 | 20:00 | `boot-p30-ram3.img` con watchdog/service en `sysinit` (BusyBox aún `yupei-busybox`) | Systemd arrancó y ejecutó servicio; Telnet no, watchdog no disparó (desarmado erróneamente tras fallo de pgrep) | Corregido a `/bin/busybox` y desarme condicionado a `ss -ltn`; añadido `kill_by_cmdline` para matar telnetd/udhcpd reales (comm `busybox`). |
| run3 | 20:03 | `boot-p30-ram3` antes de corrección final | Telnet caído, se confirmó watchdog y reinicio automático a Android a los 150 s (auto-recuperación) | Demostró el watchdog; se corrigió kill de telnetd antiguo que ocupaba el puerto 23. |
| run4 | 20:08 | `boot-p30-ram4.img`, rootfs `56e7b296…` | **Systemd PID1 OK**, Telnet OK, `msm_drm` carga y enlaza panel; `DRM_DRAW_OK` y **usuario confirma pantalla de colores**; táctil con SPI sin cargar `msm_gpi`/`bam_dma` → `spi_geni_prepare_message -22`; un `rmmod spi_msm_geni` provocó cuelgue/panic y reinicio automático (`panic=20`) | Orden de módulos SPI corregido (`msm_gpi`+`bam_dma` antes de `spi-msm-geni`); nunca hacer `rmmod` del controlador SPI en caliente. |
| run5 | 20:13 | `boot-p30-ram4.img`, rootfs `56e7…` | Táctil **sondeado correctamente** (`spi4.0 -> NVT-ts`, 4 dispositivos input); pantalla negra con plano único y modo 60 Hz (`sde error [enc:32] no out fb`, underruns); `evtest` sobre evdev de NT36532 sin eventos | Pantalla: plano único underrun (ver §6.2); táctil: NT36532 en modo THP no emite eventos evdev estándar sin decodificador (ver §6.3). |
| run6 | 20:20 | `boot-p30-ram4.img`, rootfs `628d8083…` (guardado desde run5) | **Persistencia OK** (marcador sobrevive); `msm_drm` + `kmsatomic` 2 planos → **pantalla visible confirmada**; `yupei-touchd` + `uinput` → **12 936 eventos multitáctiles** capturados; reinicio a Android y 6 particiones idénticas. Guardado final rootfs `c554cc0a…` | Cierre de Fase 3.0. |

### 5.3 Otros errores reales registrados

- `dmesg` del kernel Fase 3.0: `OF: graph: no port node found in /soc/qcom,dsi-display-primary` (warning), `cell_id_info read command parsing failed rc=-22` (panel sin celda ID; continúa), `failed to init hw-fences, disabling hw-fences`, `sde error llcc disp slice state`, `sde_cesta ... mode2 entry failed ret:-16`, `hung task: adci_thread blocked` en `qcom_scm` (si_core_module, no bloquea pantalla/táctil), `pm_get_batt_current_now` sin battery supply.
- `systemd` degradado solo por `dbus.service`/`dbus.socket` fallidos (no crítico para la bring-up; no se instaló/ajustó la configuración de D-Bus).
- `udev` no crea los nodos `/dev/dri/card0`, `/dev/input/event*`, `/dev/xiaomi-touch` (sí crea `by-path`); se crean manualmente con `mknod` (mayores/menores en `/sys/class/.../dev` o `/sys/class/misc/.../dev`). Causa probable: kernel sin `CONFIG_DEVTMPFS` + política/ACL de udev en este entorno mínimo (`Failed to apply ACL: Operation not supported`).
- `wget` no está en el rootfs Debian; se usa `/bin/busybox wget`.

---

## 6. Bring-up de hardware

### 6.1 Investigación de la cadena de pantalla (DTBO/DTB + módulos vendor)

- Panel seleccionado por cmdline: `qcom,mdss_dsi_p82_42_02_0a_dualdsi_dsc_vid` (nodo en `dtbo_0_0.dts` líneas 15343–15575, fragment@137 sobre `mdss_mdp`):
  - `qcom,mdss-dsi-panel-name = "xiaomi p82 42 02 0a vid mode dualdsi dsc panel"`, `mi,panel-id = <0x503832 0x42020a>`.
  - Resolución nativa **3200×2136** (dos mitades de 1600×2136, `qcom,mdss-dsi-panel-width=<0x640>`, `height=<0x858>`, topology `<2 2 2>` dual-DSI + DSC video).
  - Modos/refresco: 120/144/90/60/50/48/30 Hz; modo preferido **120 Hz** (`mode[0] 3200x2136x120vid flags=0x8`). `clockrate=0x47606660` (1 197 500 000 Hz).
  - DSC: bpp 8, bpc 10, slice-width 0x320 (800), slice-height 0x18 (24), versión 0x11.
  - Reset `qcom,platform-reset-gpio = tlmm 0x0e` (GPIO 14); TE GPIO 0x4d (77); ESD IRQ GPIOs 0x2f/0x74; supplies `vddil8b` (L8B), `vsp`, `vsn` (`display_panel_vsp/vsn`, GPIO 0x0a/0x0b, 5,8 V), `vdd` (L3D), `vci` (L19B); pinctrl `sde_dsi_active/suspend`, `sde_te_active/suspend`; `dispcc` `mdp_core_clk`.
  - `qcom,dsi-default-panel` apunta a otro panel; por eso es imprescindible el parámetro `msm_drm.dsi_display0=…` (presente en cmdline de Android y añadido en la nuestra).
- **Dependencias de módulos:** cierre de 38 módulos desde `vendor_dlkm` para `msm_drm.ko` (todos presentes): `pm8941-pwrkey`, `synx-driver`, `msm_hw_fence`, `qcom_q6v5_pas`, `qcom_pil_info`, `qcom_ramdump`, `qcom_q6v5`, `qcom_sysmon`, `qcom_va_minidump`, `smmu_proxy_dlkm`, `sync_fence`, `dwc3-msm`, `repeater`, `redriver`, `altmode-glink`, `gh_irq_lend`, `hdcp_qseecom_dlkm`, `drm_display_helper`, `panel_event_notifier`, `msm-mmrm`, `gh_mem_notifier`, `wcd_usbss_i2c`, `fsa4480-i2c`, `ucsi_qti_glink`, `qti_pmic_glink`, `pdr_interface`, `qmi_helpers`, `mca_sysfs`, `smcinvoke_dlkm`, `mem_object`, `si_core_module`, `qseecom_proxy`, `rproc_qcom_common`, `qcom_smd`, `qcom_glink_smem`, `qcom_glink`, `msm_ext_display`, `msm_drm`. Cargados con `/usr/local/sbin/yupei-modload.sh msm_drm` (pasa parámetros `<mod>.<param>=` desde `/proc/cmdline`, resuelve `modules.dep`/`softdep`).
- **Firmware:** copiado de `/odm/firmware` y `/vendor/firmware` a `/lib/firmware` (incluye `gen80000_*`, `novatek_nt36532_yupei_fw_{boe,csot}.bin`, `yupei_nova_*_thp_config.cfg`, etc.); symlinks `/odm/firmware -> /lib/firmware`, `/lib/firmware/o10u -> .`, `/vendor/firmware -> /lib/firmware` para satisfacer `firmware_class.path=/odm/firmware/o10u` y rutas directas. `firmware_class.path=/lib/firmware` en nuestra cmdline.
- Resultado de carga (run6): `dsi-ctrl-0/1 Probe successful`, `Successfully bind display panel 'qcom,mdss_dsi_p82_42_02_0a_dualdsi_dsc_vid'`, `sde hardware revision:0xc0030000`, `Initialized msm_drm 1.4.0`, `card0-DSI-1 connected` con 7 modos 3200×2136; DRM/KMS funcional (sin compositor).
- **Hallazgo clave (de `docs/PORTING.md` del port Arch):** el panel dual-DSI+DSC necesita **un plano por mitad** (source split). Un único plano de ancho completo hace modeset pero provoca underrun continuo (`[sde error] DSI-67 underrun count …`, pantalla negra/gris). Se compiló y usó la herramienta de referencia `kmsatomic.c` de Arch (`kmsatomic-archpad`, commit atómico con 2 planos `96` y `128`, `SRC_X` 0/1600, `SRC_W` 1600, `CRTC_X` 0/1600, `FB_ID` común XRGB8888, `DRM_MODE_ATOMIC_ALLOW_MODESET`):
  ```
  panel connector 68, 3200x2136x120vid 3200x2136@120, crtc 181
  plane 96: max_linewidth=5120 ... pipe_idx=0
  plane 128: max_linewidth=5120 ... pipe_idx=1
  atomic commit OK with 2 plane(s) 96 and 128, showing for 3600 s
  ```
  Confirmación visual del usuario: patrón de colores/banner visible en la tablet.
- Limitaciones de pantalla: no hay compositor ni escritorio; el framebuffer de prueba se muestra mientras `kmsatomic-archpad` está vivo (duración en segundos); `msm_drm` no se carga automáticamente en el arranque systemd (se carga por comando); udev no crea `/dev/dri/card0` (se usa `mknod /dev/dri/card0 c 226 0`); el backlight inicial es 307/4095 (se probó 4095); persisten avisos de ESD/cesta/hw-fences y un hilo `adci_thread` bloqueado en `qcom_scm`; pantalla bajo un solo plano no es funcional.

### 6.2 Táctil

- Controlador: **Novatek NT36532** en `qupv3_se4_spi` (`spi@a90000`, `spi4.0`), nodo DT `novatek@0 compatible="novatek,NVT-ts-spi"`, IRQ GPIO 78 (`0x4e`), `lcd_id` GPIO 27 (`0x1b`), `spi-max-frequency=19200000`, `qcom,rt`, `spi-cs-setup/hold-delay-ns=300`.
- Firmware en `/odm/firmware`: `novatek_nt36532_yupei_fw_csot.bin` (este panel es CSOT según `lcd_id_value=0`), `novatek_nt36532_yupei_fw_boe.bin`, `novatek_nt36532_yupei_mp_*`, `yupei_nova_csot_thp_config.cfg`/`.ini`; copiados a `/lib/firmware`.
- **Orden de módulos necesario (error real si falta):** `msm_gpi` + `bam_dma` → `spi-msm-geni` → `nt36532_touch` + `xiaomi_touch` (el cierre de `nt36532_touch` incluye 52 módulos; `spi-msm-geni` no está en `modules.load` de `vendor_boot`). Sin `msm_gpi`/`bam_dma` el SPI falla con `Failed to get tx DMA ch 0` y `spi_geni_prepare_message: Couldn't select mode -22`; con el orden correcto:
  ```
  SPI driver NVT-ts has no spi_device_id for novatek,NVT-ts-spi   (warning inocuo; enlaza por OF)
  nvt_parse_dt: lcd_id_value = 0, this panel is CSOT
  nvt_ts_check_chip_ver_trim: Cascade Chip / This is NVT touch IC
  nvt_fw_version: fw_ver=7, x_num=60, y_num=40, button_num=0
  /sys/bus/spi/devices/spi4.0/driver -> .../bus/spi/drivers/NVT-ts
  ```
- Dispositivos creados por `xiaomi_touch`/`nt36532_touch`: `event0 NVTCapacitiveTouchScreen`, `event1..3 NVTCapacitivePenM80p/P81c/Q83c`; `/proc/NVTSPI`, `/proc/nvt_fw_version` (fw_ver=7), `/proc/xm_htc_*`; IRQ 230 `xiaomi_tp` (`msmgpio 78 Edge`); `/dev/xiaomi-touch` misc `10:271`; `int_state: 1`.
- **Hallazgo clave (PORTING.md Arch):** en modo Xiaomi THP el NT36532 **no genera eventos input estándar**; transmite frames raw de capacitancia 60×40 a 120 Hz por `/dev/xiaomi-touch` y la HAL propietaria de Android (`libtouchreport_hal.so`) calcula los puntos. Sin ese userspace, `evtest` sobre `event0` no muestra eventos. Se compiló y usó el decodificador independiente `yupei-touchd.c` de Arch (`yupei-touchd-archpad`, estático): lee frames por ioctl `'T'` (SELECT_TOUCH_ID 3, HARDWARE_PARAM 1, SELECT_MMAP 2, GET_FRAME_DATA_INDEX 4), detecta máximos locales + tracking + filtro 1€ y publica un dispositivo multitáctil `uinput` `yupei-thp-touch` (BUS_VIRTUAL 0x2717:0x8820, ABS_X 0..3199, ABS_Y 0..2135, slots 0..9, INPUT_PROP_DIRECT).
- **Validación (run6, `run6/evtest4.log` y `evtest4-summary.json`):**
  - `yupei-touchd: 60x40 cells, frames 8192 x 10, down 260 up 140` (PID 8452).
  - `event4 dev=13:68 name=yupei-thp-touch`; `evtest` sin buffer sobre `/dev/input/event4`.
  - Interacción real del usuario: **12 936 eventos en 19,97 s**, 41 `BTN_TOUCH` down/up, 5 slots simultáneos usados (`0,1,2,3,4`), 145 tracking IDs (`-1..144`), X de 2 a 2675, Y de 4 a 2120; `ABS_MT_POSITION_X/Y`, `ABS_MT_SLOT`, `ABS_MT_TRACKING_ID`, `ABS_MT_TOUCH_MAJOR`, `ABS_X/Y`, `BTN_TOOL_FINGER`. Coordenadas ya en orientación landscape 3200×2136 (columna 0..59 = izquierda→derecha, fila 39..0 = arriba→abajo).
- Limitaciones táctiles: sin driver de lápiz activo/usado; sin gestos Xiaomi (solo multitáctil estándar); el decodificador es una herramienta de usuario (no está integrado como servicio en el rootfs guardado; se arranca manualmente); udev no crea `/dev/input/event4` ni `/dev/xiaomi-touch`/`/dev/uinput` (se crean con `mknod`).

### 6.3 systemd y recuperación

- `/proc/1/comm = systemd`, `/proc/1/exe -> /usr/lib/systemd/systemd`, `/proc/1/cgroup = 0::/init.scope`.
- Montajes (run4): `tmpfs /dev`, `tmpfs /run`, `proc /proc`, `sysfs /sys`, `devpts /dev/pts`, `configfs`, `pstore`, `cgroup2 /sys/fs/cgroup`, `tmpfs /` (3 GiB), `tmpfs /tmp`, `tmpfs /dev/shm`, `mqueue`, `debugfs`, `tracefs`; `/sys` y `/proc` correctamente presentes tras `switch_root`.
- `systemctl is-system-running`: `degraded`; únicos fallos `dbus.service`/`dbus.socket`; activos `systemd-journald`, `systemd-logind`, `systemd-udevd`; `yupei-recovery.service` activo.
- Red: `usb0 UP 172.16.42.1/24`; `ss -ltn` único listener `172.16.42.1:23` (exclusivo USB); `netstat`/`ss` confirman sin listeners en otras interfaces.
- `udevd` procesa uevents (crea `by-path` de DRM), pero no los nodos de dispositivo; se crean manualmente (ver §5.3). `/sys/class/udc`: `a600000.dwc3`.
- `watchdog`: en run3 se comprobó el reinicio automático a Android a los 150 s cuando la recuperación no levantó; en run4–run6 el servicio lo desarmó correctamente tras confirmar `172.16.42.1:23`.

---

## 7. Persistencia, retorno a Android e integridad final

### 7.1 Prueba de persistencia (run5 → run6)

1. En run5: `echo "yupei-phase3-persist-marker-1" > /root/yupei-persist-marker.txt` + timestamp; SHA-256 `5c466062ffd9653c90e54dcdd125b3d89ffcd3e7937e59a1a68a000626f490a0`.
2. `/usr/local/sbin/yupei-save-rootfs.sh`: empaqueta `/` excluyendo `proc sys dev run tmp` y cachés apt; sube 180 003 895 B por `PUT /rootfs.tar.gz`; host responde `OK 180003895 628d8083…`; `httpd.log`: `PUT rootfs.tar.gz size=180003895 sha256=628d8083…`. Host reemplaza atómicamente `http/rootfs.tar.gz` (SHA `628d8083…`).
3. `sync; systemctl reboot --force --no-block` → arranca Android stock (`sys.boot_completed=1`, slot `_b`, `orange`, `unlocked`, kernel stock). Hashes de las 6 particiones idénticos (`run5/post-reboot-partition-hashes.txt`, `PARTITIONS_IDENTICAL`).
4. run6: `fastboot boot boot-p30-ram4.img`; el initramfs descarga el `rootfs.tar.gz` guardado (180 MB) y arranca systemd; `/root/yupei-persist-marker.txt` presente con el **mismo SHA-256** `5c4660…` y mismo timestamp. Persistencia validada entre reinicios.
5. Al final de run6 se guardó de nuevo el rootfs con las herramientas de pantalla/táctil: 191 554 822 B, SHA `c554cc0ab309022775792e8f1124c59f295337bb2b035199e43926dda7f335af` (`http/rootfs.tar.gz`, copia `disk/yupei-rootfs-run6-saved.tar.gz`).

### 7.2 Retorno final a HyperOS stock y hashes (run6)

`systemctl reboot --force --no-block` desde Debian → Android:
```
Thu Dec 17 20:32:56 UTC 2026
1
CP2A.260605.016
_b
orange
0
unlocked
6.6.118-android15-8-g0908354dac1b-ab16143355-4k
mCurrentFocusedWindow = com.android.systemui
mCurrentFocus=Window{90ec0d8 u0 NotificationShade}
```
Hashes finales (idénticos a pre-prueba/backups):
```
boot_b        ccea0a19ddcd0e245f376a197dfa2191f9722ab5a14aec3d26dd8d3e4590f2aa
init_boot_b   1a866dbbf009e5401c1d6ed1b4d4fb80dba0e2e675e4ddf9cc94537be598d9cd
vendor_boot_b 5cfc1d847391f2457f8f33227e0b5429e635fb66284f926dbc8eae77c260b0d7
dtbo_b        1da7f147f9ac524cc6febd636af4fb6d7932e44c5afdb37cd98b592815505492
vbmeta_b      52f4ae7f43b70ebb4ebe616ac76c3675e762ab5932387e981c470e61a70174af
recovery_b    acb130964c0e3fc1e4521bcf4d8239ca4212e747736e0e9e0909fb36174cfdd5
```
`PARTITIONS_IDENTICAL_FINAL` (diff vacío contra `run/pre-partition-hashes.txt` y Fase 2.4). No se ejecutó `fastboot flash`/`erase`/`set_active` en ninguna fase.

---

## 8. Reproducción paso a paso

### 8.1 En host (directorio `/tmp/opencode/kbuild/analysis/phase3.0`)

```sh
# 1) Servidor HTTP (descarga rootfs y recibe PUT de persistencia)
python3 run/yupei_http.py 8000 >> run/httpd-nohup.log 2>&1 &

# 2) Arranque no destructivo: adb reboot bootloader + fastboot boot + NCM
./run/host_boot.sh boot-p30-ram4.img run/runN 180

# 3) Tras ~20-30 s (systemd + recovery), ejecutar comandos por Telnet solo en usb0:
./run/telnet_cmd.sh 8 < run/cmds_systemd.txt

# 4) Traída de pantalla (dos planos) y táctil (decodificador THP)
printf '...' | ./run/telnet_cmd.sh 5   # ver comandos en run/run6/*.raw y §6
```

### 8.2 En Debian (por Telnet `172.16.42.1`, shell root, solo `usb0`)

```sh
# Pantalla: dos planos atómicos (el panel dual-DSI+DSC no funciona con un solo plano)
/usr/local/sbin/yupei-modload.sh msm_drm
mkdir -p /dev/dri
mknod /dev/dri/card0 c 226 0
chmod 666 /dev/dri/card0
setsid /usr/local/bin/kmsatomic-archpad 3600 2 </dev/null >/run/kmsatomic.log 2>&1 &

# Táctil: orden de buses + decodificador THP -> uinput
/usr/local/sbin/yupei-modload.sh msm_gpi bam_dma spi-msm-geni nt36532_touch xiaomi_touch
mkdir -p /dev/input
mknod /dev/xiaomi-touch c 10 271; mknod /dev/uinput c 10 223
mknod /dev/input/event4 c 13 68; chmod 666 /dev/xiaomi-touch /dev/uinput /dev/input/event4
setsid /usr/local/bin/yupei-touchd-archpad </dev/null >/run/touchd.log 2>&1 &
setsid stdbuf -oL -eL evtest /dev/input/event4 </dev/null >/run/evtest4.log 2>&1 &

# Persistencia: guardar estado al host y reiniciar
/usr/local/sbin/yupei-save-rootfs.sh
sync; systemctl reboot --force --no-block
```

> Los mayores/menores de `/dev/input/event4`, `/dev/xiaomi-touch`, `/dev/uinput` deben confirmarse en `/sys/class/input` y `/sys/class/misc` si cambian; `kmsatomic-archpad` y `yupei-touchd-archpad` son binarios estáticos compilados desde `/tmp/opencode/archpad/tools/` (ver §10 licencias/limitaciones).

---

## 9. Limitaciones y dependencias pendientes

1. **Arranque asistido por host**: se usa `fastboot boot` (un solo arranque) y el host debe servir `rootfs.tar.gz` por HTTP sobre USB NCM. Tras reiniciar, el dispositivo vuelve a Android stock; no hay entrada de arranque persistente ni dual boot autónomo (ver análisis de riesgos §3.3).
2. **Persistencia externa, no en bloque interno**: los cambios solo persisten si se ejecuta `yupei-save-rootfs.sh` antes de apagar/reiniciar; el `rootfs` activo es tmpfs (3 GiB) y se descarga/extrae completo en cada arranque (~20–30 s, 180–192 MB por NCM). NBD sobre USB NCM requeriría exportar símbolos adicionales o cambiar `CONFIG_BLK_DEV_NBD` (rompería la KMI de 4274 símbolos/CRC).
3. **Pantalla**: sin compositor/escritorio (por diseño). Requiere cargar `msm_drm` y `kmsatomic` manualmente; el backlight arranca a 307/4095; persisten errores/avisos `cell_id`, `hw-fences`, `cesta mode2`, `adci_thread` bloqueado en SMC; udev no crea `/dev/dri/card0`.
4. **Táctil**: depende de `yupei-touchd` (decodificador THP) y de nodos `mknod`; sin integración como servicio systemd; no se validó lápiz/gestos Xiaomi; coordenadas y orientación validadas en landscape 3200×2136.
5. **systemd degradado por D-Bus**: `dbus.service`/`dbus.socket` fallan; no bloquea arranque ni recuperación. udev no crea nodos de dispositivo en `/dev` (workaround `mknod`).
6. **Sin Wi-Fi/Bluetooth/GPU/audio** en esta fase; `system_dlkm` (p. ej. `rfkill`) sigue bloqueado por firma/release GKI (heredado de Fase 2.2–2.4).
7. **Licencias de herramientas del port Arch**: `kmsatomic.c` y `yupei-touchd.c` provienen de `/tmp/opencode/archpad/tools/` (sin LICENSE explícita en el repo); se usaron binarios compilados para validar la bring-up siguiendo la indicación del usuario. Antes de redistribuir o integrar en un producto, revisar autoría/licencia o reimplementar la lógica (documentada en `docs/PORTING.md` de Arch).
8. **`nbd-client`/imagen ext4**: artefactos preparados y probados a nivel de negociación NBD en host, pero no utilizables con el kernel final por KMI; se conservan como referencia para una fase con cambio de kernel autorizado.

---

## 10. Artefactos y evidencias

Directorio principal: `/tmp/opencode/kbuild/analysis/phase3.0/` (manifiesto `SHA256SUMS.phase3.0`).

| Artefacto | SHA-256 / nota |
|---|---|
| `Image` (kernel final con initramfs Fase 3.0) | `85d9f93b261c3776da4b97512bc4f0733ee2c62ae476a6ba61b2040a4831ad76` (37 915 136 B) |
| `boot-p30-ram4.img` (imagen usada run4–run6) | `d9c216f28b9affa8f7703627601be2ce14ffa4830b0bedf381d3b863742da4bc` |
| `http/rootfs.tar.gz` = `disk/yupei-rootfs-run6-saved.tar.gz` | `c554cc0ab309022775792e8f1124c59f295337bb2b035199e43926dda7f335af` (191 554 822 B) |
| `deb-init` / `tools/deb-init` | `4fdc69a503c797229de906ec4f5ae19bf79360c6bf01f957618e8e06a190d6ff` |
| `busybox` (estático ARM64) | `7d93682be37cf6ed46699f6fff546b80bf133cf8ec342c2d04bc23387f78bc34` |
| `tools/yupei-watchdog` | `ccd134f8ac3eed4bf64f8b920150a30c9c9655c1dedf97d78400acfd497710d4` |
| `tools/kmsatomic-archpad` | `b7374e30c5c552befa2b21c8ca61cc0b50cac4f6f495e5ce47d52d1914806bef` |
| `tools/yupei-touchd-archpad` | `eda02307949869cf234f67bde4f40f0f56dbeb7aa36e5929f6a8f251b986a01d` |
| `tools/yupei-drm-test` | `7cf5e5b453ff4b9c4260c6065450d34204f0ace0e48af8992384ca0880fe2f09` |
| `tools/nbd-client` | `dca6fa5e60bc57ee480768df5fed240e75b1f2cfc7a47cd3ae3d02ec54a3d362` |
| `phase3.0-pre.symvers` = `out-baseline/Module.symvers` | `5fb33787e8a144b47344b532f18b3d9e5e885bc4b868630135afdb67bf82808c` (4274 símbolos, 0 CRC cambiados) |
| `vmlinux.BTF` | `04b4f32aebe75aa1619b30083359208a1ca9f83b8a513b8c6e377cab74cf783b` (= Fase 2.4) |
| `checkkmi.txt` | `checked 852 stock modules against 4274 exported symbols: OK` |
| `crc_diff.json` | `baseline 4274, option 4274, changed 0, removed 0, added 0` |
| `layouts_compare.txt` | `compared 17 structs: 0 differences` |
| `run/run6/evtest4.log` | 1 180 454 B, 14 482 líneas; `sha256 fa48f080…` |
| `run/run6/evtest4-summary.json` | 12 936 eventos, 19.97 s, slots 0–4, 145 tracking IDs |
| `run/run4/systemd-verify.raw` | evidencia systemd PID1, montajes, red, logs |
| `run/run6/post-reboot-state.txt` / `post-reboot-partition-hashes.txt` | retorno Android e integridad final |
| `run/run1/console-ramoops-0.txt` | pstore del primer arranque (solo bucle `xiaomi_power`) |
| `run/run*/*.raw` | logs Telnet de cada checkpoint (systemd, DRM, táctil, kmsatomic, touchd, etc.) |
| `rootfs/`, `overlay/`, `tools/*.c`, `nbd-mod/`, `disk/` | fuentes, overlay, firmware/módulos y artefactos de build |
| `Image-INVALID-mixed-crc.img` | evidencia negativa del build con opciones que alteraban CRC (NO usar) |

Copia en el repositorio de investigación: `phases/phase3.0/` y este informe en `reports/YUPEI_PHASE3.0_NATIVE_DEBIAN_BOOT.md`.

**Conclusión:** Fase 3.0 logra arranque nativo de Debian 13 ARM64 con systemd PID 1, `switch_root`, recuperación USB NCM, rootfs persistente externo/reversible, salida gráfica KMS (dos planos) y multitáctil Linux, preservando íntegramente la KMI de Fase 2.4 y las particiones Android. Las limitaciones restantes (arranque asistido por host, persistencia ligada a guardado en host, carga manual de DRM/táctil y D-Bus degradado) están documentadas con sus causas y alternativas.
