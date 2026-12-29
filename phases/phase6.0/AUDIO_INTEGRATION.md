# FASE 6.0 — Integración de audio (estado de implementación)

## Perfil objetivo

`phase6.0-hardware-audio-v1`, derivado del perfil inmutable `phase5.8-qcom-lpm-persist-v1`
(SHA256 `01e946f9b47925672bab0f5db7131a7f9a0c187e6e4d0fed546db72b08f05556`), sin modificar
v22 (`d25ce048…`) ni `boot-p30-ram4.img` (`d9c216f2…`).

El artefacto raíz se construye con `scripts/phase60_build_profile.sh` y se
archiva separado en `phase6.0/phase6.0-hardware-audio-v1/`.

## Pila de usuarios compilada

Se compila de forma cruzada en el host (x86_64 Debian 13) contra un sysroot
arm64 Debian 13 (glibc 2.41, PipeWire 1.4.2, ALSA 1.2.14, GLib 2.84), usando
`scripts/cross/` — ver `scripts/cross/README.md`. Así se conserva el ABI exacto
del rootfs Debian y se evita la compilación lenta bajo QEMU/Arch (que además
habría enlazado contra glibc/PipeWire más nuevos).

Componentes (fuentes upstream open source, mismas que `archpad`):

- **FastRPC** (`quic/fastrpc`): `adsprpcd` + `libadsprpc`, `libcdsprpc`,
  `libsdsprpc`, `libgdsprpc` y listeners.
- **pd-mapper** (`linux-msm/qrtr` + `linux-msm/pd-mapper`) con el parche de
  ruta de firmware sin salto de línea final.
- **AudioReach** (`tinyalsa`, `tinycompress`, `audio-route`,
  `audioreach-graphservices`, `audioreach-conf`, `audioreach-graphmgr`,
  `audioreach-pal`, `audioreach-pipewire-plugin`), con el parche de mapa de
  reproducción de 4 canales (`LB/RB` además de `FL/FR`).
- **Configuración Xiaomi** generada por `device-configs.sh` desde el ROM stock
  (`OS4.0.5.0.XPZCNXM`): `resourcemanager_tuna_mtp.xml`,
  `mixer_paths_tuna_mtp.xml` (base + `mixer_paths_overlay_static.xml`),
  `card-defs.xml`, `usecaseKvManager.xml`, `backend_conf.xml`,
  `acdbdata/tuna_mtp/Mi_acdb_cal.acdb` y `Mi_workspaceFileXml.qwsp`.
- Copia de `/vendor/lib/rfsa/adsp` del ROM stock para FastRPC/`adsprpcd`.

La calibración ACDB y el mixer de Xiaomi se instalan **sin modificar** sus
ganancias/escenas/protecciones; el volumen de prueba se mantiene en el mínimo
seguro.

## Integración en el rootfs (perfil)

Cambios respecto al perfil 5.8 (todos en el nuevo artefacto):

- `mount-firmware`: añade montaje read-only de `/vendor/dsp` (`dsp_b`),
  enlaces `/lib/firmware/*.jsn` desde `/vendor/firmware_mnt/image` (mapas de
  protection domains que enumera `pd-mapper`) y ejecuta `/sbin/ldconfig`.
  Los enlaces `adsp.*`/`adsp_dtb.*` se crean más tarde en `start-adsp` para
  que `qcom_q6v5_pas` no auto-arranque el ADSP antes de los listeners.
- `yupei-devnode`: crea nodos con `CONFIG_DEVTMPFS=n` para `/dev/snd/*`,
  `/dev/msm_audio_ion*`, `/dev/aud_pasthru_adsp`, `/dev/apr_apps2`,
  `/dev/audio*`, `/dev/adsp_apps*` y `/dev/fastrpc*` (grupo `audio`, 0660).
  Se ejecuta tras arrancar ADSP (para `/dev/fastrpc-adsp-secure`) y tras
  registrar la tarjeta (para `/dev/snd/*` y `/dev/msm_audio_ion*`).
- `udev/70-yupei-audio.rules` de archpad para `uaccess`/grupo audio.
- Servicios (todos `WantedBy=graphical.target`, ordenados antes de
  `yupei-gnome-shell.service` y después de `yupei-vendor-modules.service`):
  - `yupei-pd-mapper.service`: `pd-mapper` con `Restart=always`, después de
    firmware y módulos vendor (ya existen `remoteproc0..2` y los `.jsn`).
  - `yupei-audiopd.service`: carga `frpc-adsprpc`, luego ejecuta
    `adsprpcd audiopd adsp`; `adsprpcd` espera `/dev/fastrpc-adsp-secure`
    (inotify) hasta que el ADSP arranca y `yupei-devnode` materializa el nodo.
  - `yupei-dsp.service`: crea los enlaces `adsp*` y arranca **solo ADSP**
    (deja CDSP offline); ejecuta `yupei-devnode scan` tras 0.5 s para el nodo
    FastRPC.
  - `yupei-audio-modules.service`: carga la lista de módulos vendor de audio
    en orden stock, espera la tarjeta `tuna-mtp-snd-card` y ejecuta
    `yupei-devnode scan` para `/dev/snd/*`.
  - `yupei-powerkey.service` y `yupei-gnome-shell.service` para botones/GNOME.
- PipeWire/WirePlumber: sink de 4 canales `RL FL RR FR`, upmix `simple`,
  fuentes/sinks de micrófono/auriculares, y monitores V4L2/libcamera off.

## Build cruzado (Debian 13 arm64)

`scripts/cross/cross_build_audio.sh` clona y compila los upstream listados
arriba en un contenedor nativo `amd64` (`yupei-phase6-cross`) con
`gcc-aarch64-linux-gnu` y `--sysroot=/sysroot` (extraído de paquetes Debian 13
arm64 por `get_sysroot.sh`). Se parchea el plugin PipeWire con el mismo mapa de
4 canales que archpad y, para PipeWire 1.4.2, se elimina la inicialización de
`spa_audio_info_mp3.channel_mode` (añadida en versiones posteriores; el sink de
offload MP3 no se usa). Los commits exactos de cada upstream quedan en
`out/BUILD_COMMITS.txt`.

## Estado de validación

**Pendiente de completar:** pruebas físicas de altavoces y micrófonos, dos
reinicios del perfil y medición del Escenario A. Los resultados y cualquier
bloqueador se añadirán aquí y en `PHASE6_VALIDATION.md` y
`AUDIO_BLOCKERS.md`.
