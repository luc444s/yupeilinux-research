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

## Estructura del repositorio

```text
phases/          Documentación, scripts, parches, artefactos y evidencia por fase
backups/         Manifiestos y validación GPT (las imágenes .img no se versionan)
reports/         Análisis previos del dispositivo, kernel y energía
research/        Notas y material de investigación (dumps grandes ignorados)
install.sh       Instalador/actualizador de componentes de usuario en un YupeiLinux ya arrancado
```

## Instalación

No existe un instalador único del sistema operativo completo. El motivo es deliberado: el arranque implica escritura en GPT/UFS y en `vbmeta_a`, y las imágenes base (rootfs, boot) pesan cientos de MB y no están en git. El camino seguro es:

1. Leer `phases/phase8.1/README.md` y hacer backups verificados de particiones críticas y bordes GPT.
2. Seguir el plan de aprovisionamiento de `phases/phase8.6/APPROVAL_REQUEST.md` y `APPROVAL_VBETA_FIX.md`.
3. Construir/escribir el rootfs persistente con los scripts de `phases/phase8.2`–`8.3` y el arranque persistente de `phases/phase8.4`.
4. Usar `yupei-boot` (`phases/phase8.7`) para alternar entre Android y Debian.

### Instalador de mejoras de usuario (`install.sh`)

En una tablet que ya arranca YupeiLinux/Debian, `install.sh` aplica las mejoras de las fases 8.7 y 9.x de forma guiada, con backups y sin tocar particiones ni el bootloader:

```bash
# Ver qué componentes detecta y si el dispositivo es compatible
./install.sh check

# Instalar componentes concretos (como root, en la tablet)
sudo ./install.sh install boot          # yupei-boot en Debian + servicio oneshot
sudo ./install.sh install brightness   # gsd-power para brillo GNOME
sudo ./install.sh install session      # respetar idle-delay de GNOME
sudo ./install.sh install limiter      # límite de carga al 80 % + UPower/GNOME
sudo ./install.sh install autosuspend  # fix de auto-suspend con USB conectado
sudo ./install.sh install zramd        # yupei-zramd (se instala sin habilitar)

# O el bloque userspace completo:
sudo ./install.sh install all
```

También existen los instaladores originales por fase (`install-gnome-shell.sh`, `install-session-manager.sh`, `install-battery-limiter.sh`, `install-auto-suspend.sh`, `install-device.sh`, etc.) con su propia documentación y criterios de rollback.

> **Advertencia:** no instales `phases/phase8.9` (parche Nanosic) ni actives `yupei-auto-suspend.service` sin seguir las pruebas y criterios de aceptación de sus README. La escritura en particiones de arranque requiere aprobación explícita y backups previos.

## Evidencia y reproducibilidad

- Cada fase guarda la salida real del dispositivo (JSON, `dmesg`, `journal`, hashes SHA-256, capturas de estado) en `evidence/`.
- Los scripts de build verifican los SHA-256 de los perfiles padre antes de construir.
- Los binarios pequeños versionados (`yupei-pogo-governor`, `yupei-zramd`, parche Nanosic, APK) tienen su SHA-256 documentado.
- Los `.img` de particiones, rootfs tarballs y build dirs (`target/`, `__pycache__/`) quedan fuera de git.

## Créditos y estado legal

Proyecto de investigación personal sobre un dispositivo con bootloader desbloqueado. Reutiliza componentes open source de Qualcomm/Android (AudioReach, FastRPC, pd-mapper), código vendor de Xiaomi/Qualcomm y referencias de la comunidad (archpad, Linux mainline/msm, Mesa/Turnip, Mutter). Las licencias de cada componente upstream aplican a sus fuentes; no se incluye ninguna licencia propia todavía.
