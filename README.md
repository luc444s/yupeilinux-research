# YupeiLinux

> Debian 13 ARM64 nativo, con GNOME Wayland, en una Xiaomi Pad 8 — conviviendo con HyperOS mediante arranque A/B.

**YupeiLinux** es el resultado de llevar Linux completo a la Xiaomi Pad 8 (`yupei`, Qualcomm SM8735P): kernel Android 6.6.118-4k reutilizado sin romper su KMI, rootfs Debian 13 arm64 persistente, escritorio GNOME funcional, audio, conectividad, gestión de energía y un selector de arranque propio entre Android y Debian.

*English: YupeiLinux is a research and bring-up project that runs native Debian 13 ARM64 with GNOME Wayland on the Xiaomi Pad 8, while keeping HyperOS bootable through an Android A/B slot setup. Every phase is documented with scripts, raw device evidence and safety notes.*

> **Estado:** proyecto de investigación/bring-up para un dispositivo concreto, documentado fase a fase. No es una imagen instalable "todo en uno": requiere bootloader desbloqueado, backups verificados y seguir las notas de cada fase. Las imágenes grandes (`*.img`, `*.tar.gz`, `*.cpio*`) no se versionan; sí se incluyen scripts, parches, artefactos pequeños y toda la evidencia de validación.

## Lo que ya funciona

- **Debian 13 ARM64 nativo** con `systemd` como PID 1, rootfs ext4 persistente en UFS y arranque controlado entre Android (slot B) y Debian.
- **Escritorio GNOME 48 Wayland** con sesión mínima propia, brillo nativo (`gsd-power`), apagado de pantalla por inactividad y sesión gráfica configurable.
- **Pantalla y táctil**: panel dual-DSI 3200×2136 a 120 Hz con KMS atómico de dos planos, táctil THP vía `uinput` y control de backlight.
- **GPU Adreno 825**: Mesa con Turnip/Zink y parches de Mutter para split-scanout, 8 bpc y backlight.
- **Conectividad**: Wi-Fi WCN7750 (WPSS), Bluetooth QCA por UART, teclado magnético Nanosic y botones físicos (volumen, encendido y pulsación larga).
- **Audio**: pila AudioReach/ADSP, FastRPC, `pd-mapper`, PipeWire/WirePlumber y configuración Xiaomi ACDB/mixer sin modificar calibraciones.
- **Batería y carga**: `/sys/class/power_supply/battery` estándar, UPower/GNOME Settings, carga por host a 500 mA, carga rápida QC3/HVDCP con el cargador original y límite de carga al 80 % integrado en GNOME.
- **Energía**: `awake-idle` ~361 mW medidos, `s2idle` ~44 mW nominales con alarma RTC, despertar por botón físico/RTC, auto-suspensión consciente del USB conectado y `yupei-zramd` (Rust + DAMON) como compresión proactiva de ZRAM.
- **Multiarranque**: CLI Rust `yupei-boot` sin dependencias para GPT A/B + UFS boot LUN, integración Debian con systemd y mosaico nativo en Quick Settings de Android (APK Kotlin + módulo Magisk).

## Hardware y base

| Elemento | Detalle |
|---|---|
| Dispositivo | Xiaomi Pad 8 (`yupei`, SM8735P) |
| Pantalla | Dual-DSI 3200×2136 @ 120 Hz, 12-bit/8 bpc |
| GPU | Adreno 825 (Turnip/Zink) |
| Kernel | Android GKI `6.6.118-4k`, KMI preservada (4274 símbolos, 852 módulos vendor) |
| Sistema | Debian 13 ARM64 + GNOME 48 Wayland |
| Convivencia | HyperOS `OS4.0.2.0.XPZMIXM` en slot B; Debian en slot A / partición `yupeilinux` |

## Kernel GKI y `out-p84`

El código fuente completo del kernel GKI `6.6.118-4k` y el árbol de compilación `out-p84` se publican en un repositorio separado:

- Repo: https://github.com/luc444s/yupei-kernel-gki
- Release con el `out-p84` completo (`yupei-kbuild-out-p84.tar.zst`, 782 MB): https://github.com/luc444s/yupei-kernel-gki/releases/tag/gki-6.6.118-p84

En este repo quedan los artefactos principales de Fase 8.4 (`Image-p84`, `Image-original-85d9f93b`, `config-p84`, `System.map`, `Module.symvers`, log) en `phases/phase8.4/kernel-build/` y la release del instalador.

## Mapa de fases

Cada carpeta de `phases/` contiene su documentación, scripts y evidencia cruda. El historial de git tiene un commit por fase explicando qué se consiguió y qué quedó bloqueado.

| Fase | Resultado |
|---|---|
| `2.4` | Initramfs embebido, shell USB NCM y Debian 13 en RAM |
| `3.0` | Arranque nativo con systemd, rootfs persistente externo, display KMS y táctil |
| `4.0` | GNOME Wayland + Adreno 825, Wi-Fi/Bluetooth, boot del panel y teclado Nanosic |
| `5.0–5.8` | Medición de consumo, governors, radios, PM y perfil persistente `qcom_lpm` |
| `6.0` | Audio AudioReach/ADSP + PipeWire y botones físicos |
| `7.0` | Perfil Ultra Deep Idle, instrumentación y suspensión protegida con RTC |
| `7.1` | Batería estándar + UPower + carga visible en GNOME |
| `7.2` | Cargador stock temprano, autenticación one-wire, PD y quick-charge |
| `8.0–8.5` | Auditoría de almacenamiento, backups, GPT/ext4 persistente, HyperOS restaurado y validado |
| `8.6` | Auditoría A/B, fix AVB de `vbmeta_a`, fixes de audio/lid/zram, pogo-governor y auto-suspend |
| `8.7` | CLI Rust `yupei-boot` (A/B GPT + UFS boot LUN) |
| `8.8` | Integración Debian systemd + mosaico Android Quick Settings |
| `8.9` | Parche de wake Nanosic para evitar resumes espurios por IRQ 246 |
| `9.0` | `yupei-zramd`: ZRAM proactiva con DAMON en Rust |
| `9.1–9.2` | Brillo GNOME y apagado de pantalla por `idle-delay` |
| `9.3` | Límite de carga al 80 % vía pogo-governor + UPower/GNOME |
| `9.4` | Auto-suspensión con USB conectado (no aborta en `dwc3`) |
| `10.0` | Instalador automático `install.sh` validado en hardware (errores y milestone documentados) |

## Estructura del repositorio

```text
phases/          Documentación, scripts, parches, artefactos y evidencia por fase
backups/         Manifiestos y validación GPT (las imágenes .img no se versionan)
reports/         Análisis previos del dispositivo, kernel y energía
research/        Notas y material de investigación (dumps grandes ignorados)
install.sh          Instalador automatizado host-side (unlock, dual/Linux-only, GPT, backup, instalación)
install-userland.sh Instalador/actualizador de componentes de usuario en un YupeiLinux ya arrancado
installer/          Planificador GPT y orquestador Python del instalador host-side
```

## Instalación

### Instalador automatizado desde el PC (`install.sh`)

`install.sh` es el instalador/planificador **host-side** para una Xiaomi Pad 8 (`yupei`) conectada por USB. Por defecto solo planifica (`--dry-run`):

1. Detecta el dispositivo vía `adb`/`fastboot` y comprueba `product=yupei` y que el bootloader esté **desbloqueado** (`unlocked=yes` / `verifiedbootstate=orange`). Si está bloqueado, aborta.
2. Verifica que sea la **ROM global** (`yupei_global`, `ro.boot.hwc=GL`, `ro.boot.ptcountrycode=global`, build terminada en `MIXM` como `OS4.0.2.0.XPZMIXM`). Si detecta **ROM china** (`ro.boot.hwc=CN`, `XPZCNXM`, fingerprint `yupei`) o no puede confirmar que sea global, **bloquea la instalación**.
3. Pregunta si quieres **dual boot Android + YupeiLinux** o **solo Linux**, y el espacio en GiB para Android y Linux (si no indicas tamaño de Linux, usa todo el espacio restante).
4. Calcula una GPT nueva a partir de la GPT real del dispositivo (LBA 4096, conserva las 32 parejas A/B de Qualcomm) y muestra el plan.
5. Con `--apply` y confirmación explícita (`INSTALAR`): hace backup de bordes GPT y particiones críticas en el host, construye el rootfs ext4, flashea la cadena de arranque del slot A, escribe GPT y rootfs, recrea `userdata` Android (solo dual boot), instala `yupei-boot` y deja el slot A activo para arrancar YupeiLinux.

```bash
# 1) Planificación (no escribe nada en la tablet)
./install.sh

# 2) Igual con parámetros explícitos: dual boot 40 GiB Android / resto Linux
./install.sh --mode dual --android-gib 40

# 3) Solo Linux (usa todo el espacio de userdata; Android deja de arrancar)
./install.sh --mode linux-only

# 4) Aplicar en la tablet (requiere root en el host y root adb/Magisk en Android)
#    --preserve-linux conserva intacta la partición ext4 yupeilinux existente
#    (solo si el plan mantiene exactamente sus LBA de inicio/fin)
sudo ./install.sh --mode dual --android-gib 40 --preserve-linux --apply \
  --rom /ruta/al/ROM/images \
  --rootfs /ruta/rootfs-phase7.2-charger-fast-v1.tar.gz
```

#### Descarga automática de imágenes y kernel

El rootfs Debian no es una ISO oficial de Debian: es un rootfs **Debian 13
trixie ARM64** con los perfiles, drivers, firmware y servicios de este proyecto
(`rootfs-phase7.2-charger-fast-v1.tar.gz`, 635 MB, SHA-256 `97b6dfbe…`). Por
tamaño no vive en git; se publica como *asset* de una GitHub Release junto con
las imágenes de arranque y un paquete con las 8 imágenes necesarias de la ROM
Xiaomi. El kernel (`Image-p84`, configuración, `System.map`, `Module.symvers`,
log) sí está en el repo (`phases/phase8.4/kernel-build/`).

El instalador resuelve cada asset así: si existe en la ruta local lo verifica
por SHA-256; si falta, lo descarga de la release (`--release-url`, variable
`YUPEI_RELEASE_URL`, o automáticamente `releases/latest/download` del remoto
`origin` de GitHub) y verifica su SHA-256 antes de usarlo.

```bash
# Descargar y verificar todo lo necesario sin tocar la tablet
./install.sh --download-only --work-dir ./yupei-downloads

# O indicar una release concreta
./install.sh --download-only --release-url https://github.com/USUARIO/REPO/releases/download/TAG
```

Assets que espera la release:

| Asset | Contenido | SHA-256 |
|---|---|---|
| `rootfs-phase7.2-charger-fast-v1.tar.gz` | Rootfs Debian 13 ARM64 del perfil 7.2 | `97b6dfbe…` |
| `boot-p84-persist-v2.img` | Kernel `Image-p84` + initramfs persistente (arranque temporal/recuperación) | `96526aac…` |
| `boot-a-p84-avb-v2.img` | Boot v4 del slot A con kernel 4K y footer AVB | `f9abbd79…` |
| `yupei-rom-slot-a-OS4.0.2.0.XPZMIXM.tar.gz` | Solo `vendor_boot`, `init_boot`, `dtbo`, `vbmeta`, `vbmeta_system`, `recovery`, `metadata` y `misc` de la ROM | `9f8dd50c…` |

Para preparar esos assets localmente antes de subirlos a la release:

```bash
python3 release/build-release-assets.py --out dist
# opcional: solo el archivo de ROM necesario
python3 release/build-release-assets.py --out dist --skip-copy-big
```

También puedes usar tu propia ROM Xiaomi extraída (`--rom /ruta/images`) o el
`.tar.gz` completo; el instalador extrae/verifica solo las imágenes necesarias.

Requisitos para `--apply`:
- Host Linux con `adb`, `fastboot`, `python3`, `tar`, `mkfs.ext4`, `e2fsck` y `ip`; ejecutarse como root (configura la interfaz USB NCM del host y escribe los artefactos).
- Tablet con bootloader desbloqueado, Android con rooteo Magisk autorizado para `adb shell su` (para leer la GPT y hacer el backup de particiones críticas) y depuración USB.
- ROM global (`OS4.0.2.0.XPZMIXM`) extraída o su `.tar.gz`, o el asset de ROM de la release.
- Rootfs pineado e imágenes de arranque: locales o descargados automáticamente de la release con `--release-url`/`YUPEI_RELEASE_URL`.
- Kernel: `phases/phase8.4/kernel-build/Image-p84` está en git; las imágenes de arranque que lo incorporan están en la release o en las rutas locales de `phases/phase8.4/boot` y `phases/phase8.6/work`.

> **Aviso:** el modo dual boot **recrea `userdata` Android desde cero** (se pierden los datos de Android; haz backup lógico antes). Solo Linux elimina `userdata` de la GPT. El planificador GPT está probado contra backups reales y `--dry-run` funciona sin dispositivo; el flujo `--apply` completo requiere validación en hardware. Para operaciones manuales paso a paso, sigue `phases/phase8.1`–`8.7`.

### Mejoras de usuario en una tablet ya instalada (`install-userland.sh`)

Si la tablet ya arranca YupeiLinux/Debian, `install-userland.sh` aplica las mejoras de usuario de las fases 8.7 y 9.x con backups, sin tocar particiones ni el bootloader:

```bash
./install-userland.sh check
sudo ./install-userland.sh install boot|brightness|session|limiter|autosuspend|zramd|all
```

> **Advertencia:** no instales `phases/phase8.9` (parche Nanosic) ni actives `yupei-auto-suspend.service` sin seguir las pruebas y criterios de aceptación de sus README.

## Evidencia y reproducibilidad

- Cada fase guarda la salida real del dispositivo (JSON, `dmesg`, `journal`, hashes SHA-256, capturas de estado) en `evidence/`.
- Los scripts de build verifican los SHA-256 de los perfiles padre antes de construir.
- Los binarios pequeños versionados (`yupei-pogo-governor`, `yupei-zramd`, parche Nanosic, APK) tienen su SHA-256 documentado.
- Los `.img` de particiones, rootfs tarballs y build dirs (`target/`, `__pycache__/`) quedan fuera de git.

## Créditos y estado legal

Proyecto de investigación personal sobre un dispositivo con bootloader desbloqueado. El código y la documentación propios de YupeiLinux se publican bajo licencia **MIT** (ver [`LICENSE`](LICENSE)). Reutiliza componentes open source de Qualcomm/Android (AudioReach, FastRPC, pd-mapper), código vendor de Xiaomi/Qualcomm y referencias de la comunidad (archpad, Linux mainline/msm, Mesa/Turnip, Mutter); las licencias de cada componente upstream aplican a sus fuentes. El kernel GKI del repositorio separado `yupei-kernel-gki` se distribuye bajo GPL-2.0.
