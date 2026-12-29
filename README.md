# YupeiLinux

> Debian 13 ARM64 nativo, con GNOME Wayland, en una Xiaomi Pad 8 — conviviendo con HyperOS mediante arranque A/B.

**YupeiLinux** es el resultado de llevar Linux completo a la Xiaomi Pad 8 (`yupei`, Qualcomm SM8735P): kernel Android 6.6.118-4k reutilizado sin romper su KMI, rootfs Debian 13 arm64 persistente, escritorio GNOME funcional, audio, conectividad, gestión de energía y un selector de arranque propio entre Android y Debian.

*English: YupeiLinux is a research and bring-up project that runs native Debian 13 ARM64 with GNOME Wayland on the Xiaomi Pad 8, while keeping HyperOS bootable through an Android A/B slot setup. Every phase is documented with scripts, raw device evidence and safety notes.*

> **Estado:** proyecto de investigación/bring-up para un dispositivo concreto, documentado fase a fase. Incluye un instalador automático desde el PC (`install.sh`) validado en hardware; requiere bootloader desbloqueado, ROM global, Android con root `adb` para el backup inicial y aceptar el borrado de `userdata` Android en modo dual. Las imágenes grandes (`*.img`, `*.tar.gz`, `*.cpio*`) no se versionan: se descargan y verifican automáticamente desde la release de GitHub. Cada fase conserva scripts, parches y evidencia de validación.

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

### One-click: `install.sh`

Requisitos: Linux en el PC con `adb`, `fastboot`, `python3`, `tar`, `mkfs.ext4`, `e2fsck`, `ip` y `sudo`; Xiaomi Pad 8 (`yupei`) con bootloader desbloqueado, ROM global (`OS4.0.2.0.XPZMIXM`) y Android arrancado con depuración USB y root Magisk autorizado (`adb shell su -c id` → `uid=0`).

En Debian/Ubuntu, instala las dependencias del host con:

```bash
sudo apt-get update
sudo apt-get install -y adb fastboot python3 tar e2fsprogs iproute2 sudo gzip ca-certificates
```

(`e2fsprogs` proporciona `mkfs.ext4` y `e2fsck`; `iproute2` proporciona `ip`.)

O instala automáticamente las dependencias del host (detecta Debian/Ubuntu,
Arch, Gentoo, Slackware o macOS/Homebrew):

```bash
./host-deps.sh          # o ./host-deps.sh --print para ver los comandos
```

#### Otras plataformas

**Arch Linux**

```bash
sudo pacman -S --needed android-tools python tar e2fsprogs iproute2 sudo gzip ca-certificates
```

**Gentoo**

```bash
sudo emerge --noreplace dev-util/android-tools dev-lang/python app-arch/tar \
  sys-fs/e2fsprogs sys-apps/iproute2 app-admin/sudo app-arch/gzip app-misc/ca-certificates
```

**Slackware** (paquetes base; `adb`/`fastboot` no vienen en el set base)

```bash
sudo slackpkg install python3 tar e2fsprogs iproute2 sudo gzip ca-certificates
# adb/fastboot: SlackBuild de android-tools (slackbuilds.org) o platform-tools oficiales:
# https://dl.google.com/android/repository/platform-tools-latest-linux.zip
```

**macOS (Homebrew)**

```bash
brew install python e2fsprogs gnu-tar
brew install --cask android-platform-tools
```

En macOS solo están soportados `--download-only` y la planificación offline con `--gpt-dir`; el `--apply` completo necesita Linux (interfaz USB NCM con `ip`, `mkfs.ext4`/`e2fsck` y el entorno de fastboot), por ejemplo una VM Linux con paso USB.

#### Compilación de dependencias desde código

El instalador en sí es Python 3 (solo stdlib) + shell POSIX: no necesita compilación. Si no tienes paquetes precompilados, estas son las dependencias habituales desde código:

**e2fsprogs (`mkfs.ext4`, `e2fsck`)**

```bash
curl -fLO https://mirrors.edge.kernel.org/pub/linux/kernel/people/tytso/e2fsprogs/v1.47.4/e2fsprogs-1.47.4.tar.gz
tar xf e2fsprogs-1.47.4.tar.gz
cd e2fsprogs-1.47.4
./configure --prefix=/usr/local
make -j"$(nproc)"
sudo make install
```

Dependencias de build: `autoconf automake libtool pkg-config` (Debian: `build-essential autoconf automake libtool pkg-config`; Arch: `base-devel`; Gentoo: `sys-devel/autoconf sys-devel/automake sys-devel/libtool dev-util/pkgconf`; Slackware: `gcc make autoconf automake libtool pkg-config`). En macOS instala antes `brew install autoconf automake libtool pkg-config gettext` y usa `--disable-uuidd --disable-nls`.

**iproute2 (`ip`, solo Linux)**

```bash
git clone https://git.kernel.org/pub/scm/network/iproute2/iproute2.git
cd iproute2
./configure
make -j"$(nproc)"
sudo make install
```

Dependencias de build: `bison flex` y `libmnl`/`libcap` (`libmnl-dev libcap-dev` en Debian/Ubuntu; `libmnl libcap` en Arch; `net-libs/libmnl sys-libs/libcap sys-devel/bison sys-devel/flex` en Gentoo). No compila en macOS.

**Python 3**

```bash
curl -fLO https://www.python.org/ftp/python/3.12.3/Python-3.12.3.tar.xz
tar xf Python-3.12.3.tar.xz
cd Python-3.12.3
./configure --prefix=/usr/local --enable-optimizations
make -j"$(nproc)"
sudo make altinstall
```

(En la mayoría de distros basta el `python3` del sistema; en Arch el paquete es `python`, en Gentoo `dev-lang/python`.)

**adb y fastboot**

La vía práctica y reproducible es el ZIP oficial de Android Platform Tools (Linux/macOS), que ya incluye `adb` y `fastboot`:

```bash
# Linux x86_64 (usar -darwin.zip en macOS)
curl -fLO https://dl.google.com/android/repository/platform-tools-latest-linux.zip
unzip platform-tools-latest-linux.zip -d "$HOME/.local/share"
export PATH="$HOME/.local/share/platform-tools:$PATH"
```

Compilarlos desde código requiere el árbol AOSP (`repo init -u https://android.googlesource.com/platform/manifest`, `repo sync`, `source build/envsetup.sh`, `m platform-tools`/`m adb fastboot`), que ocupa cientos de GB y no es necesario para usar el instalador; en Slackware el SlackBuild `android-tools` automatiza esa compilación. El instalador solo necesita que `adb` y `fastboot` estén en `PATH`.

```bash
git clone https://github.com/luc444s/yupeilinux-research.git
cd yupeilinux-research

# 1) Planificar sin tocar la tablet (opcional; pide modo dual/solo Linux y tamaños)
./install.sh

# 2) Instalar de verdad: detecta desbloqueo/ROM global, pregunta dual boot y
#    espacio, descarga y verifica los assets de la release, hace backups,
#    flashea, escribe GPT/rootfs y deja YupeiLinux en el slot A.
sudo ./install.sh --apply
```

`sudo ./install.sh --apply` es interactivo: pregunta **dual boot** o **solo Linux**, los GiB para Android y Linux, muestra el plan y exige escribir `INSTALAR`.

Para una ejecución no interactiva determinista (mismos parámetros y assets siempre desde la release):

```bash
# Dual boot: 40 GiB Android + resto Linux, rootfs reconstruido desde la release
sudo ./install.sh --mode dual --android-gib 40 --apply --confirm INSTALAR

# Reinstalar encima de un YupeiLinux existente conservando su ext4/datos
# (solo permitido si el plan mantiene exactamente los LBA de yupeilinux)
sudo ./install.sh --mode dual --android-gib 40 --preserve-linux --apply --confirm INSTALAR

# Solo Linux (usa todo el espacio de userdata; Android deja de arrancar)
sudo ./install.sh --mode linux-only --apply --confirm INSTALAR
```

Por defecto los archivos se descargan de:

`https://github.com/luc444s/yupeilinux-research/releases/latest/download`

y se verifican por SHA-256 antes de usarlos. Si el repo tiene `origin` de GitHub, esa URL se deriva automáticamente; para apuntar a otra release usa `--release-url https://github.com/luc444s/yupeilinux-research/releases/download/TAG` o la variable `YUPEI_RELEASE_URL`.

Para pre-descargar y verificar todo en una carpeta local del propio repo, sin tocar la tablet:

```bash
./install.sh --download-only --work-dir ./yupei-downloads
```

Assets de la release (`v0.1.0`):

| Asset | Contenido | SHA-256 |
|---|---|---|
| `rootfs-phase7.2-charger-fast-v1.tar.gz` | Rootfs Debian 13 ARM64 del perfil 7.2 | `97b6dfbe…` |
| `boot-p84-persist-v2.img` | Kernel `Image-p84` + initramfs persistente (arranque temporal/recuperación) | `96526aac…` |
| `boot-a-p84-avb-v2.img` | Boot v4 del slot A con kernel 4K y footer AVB | `f9abbd79…` |
| `yupei-rom-slot-a-OS4.0.2.0.XPZMIXM.tar.gz` | Solo `vendor_boot`, `init_boot`, `dtbo`, `vbmeta`, `vbmeta_system`, `recovery`, `metadata` y `misc` de la ROM Xiaomi | `9f8dd50c…` |

El kernel (`Image-p84`, config, `System.map`, `Module.symvers`, log) está en `phases/phase8.4/kernel-build/`; el código fuente completo y `out-p84` están en https://github.com/luc444s/yupei-kernel-gki.

Si prefieres usar tus propios archivos locales en lugar de la release, colócalos en rutas relativas al repo y pásalos por argumento:

```bash
./install.sh --download-only \
  --rootfs ./assets/rootfs-phase7.2-charger-fast-v1.tar.gz \
  --boot-image ./assets/boot-a-p84-avb-v2.img \
  --temp-boot-image ./assets/boot-p84-persist-v2.img \
  --rom ./assets/images
```

Para regenerar los assets de release localmente:

```bash
python3 release/build-release-assets.py --out dist
```

> **Aviso:** el modo dual boot **recrea `userdata` Android desde cero** (se pierden los datos de Android; haz backup antes). Solo Linux elimina `userdata` de la GPT. `--apply` fue validado de extremo a extremo en la Xiaomi Pad 8 en modo dual con `--preserve-linux` (ver [`phases/phase10.0-installer/README.md`](phases/phase10.0-installer/README.md)); las rutas fresh-install y solo-Linux comparten el mismo código pero conviene probarlas con backup. Para operaciones manuales paso a paso, sigue `phases/phase8.1`–`8.7`.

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
