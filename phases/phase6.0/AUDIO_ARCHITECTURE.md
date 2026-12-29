# FASE 6.0.4/6.0.5/6.0.6 — Arquitectura y estado del audio (Yupei)

## Estado

**Auditoría completada; pila de audio en preparación.** Actualmente el perfil 5.8 no tiene tarjeta ALSA ni reproducción/captura; la integración de AudioReach se está construyendo y validando de forma incremental en runtime antes de crear el perfil `phase6.0-hardware-audio-v1`.

## Línea base observada (perfil 5.8, Debian 13 ARM64)

- `/proc/asound/cards`: `--- no soundcards ---`; `/dev/snd` contiene solo `timer`; `/proc/asound/pcm` vacío. `aplay`, `arecord`, `amixer`, `alsactl` no están instalados.
- `remoteproc0` (`3000000.remoteproc-adsp`) **offline**; `remoteproc1` CDSP offline; `remoteproc2` WPSS running. El arranque registra `Direct firmware load for adsp.mdt failed with error -2` porque `/lib/firmware/adsp*` no existe.
- `/vendor/firmware_mnt/image` contiene `adsp.mdt`, `adsp.b00…b52`, `adsp_dtb.mdt`/`.b00…` (firma stock, lectura).
- `/dev/block/by-name/dsp_b` es `ext4` (`LABEL=dsp`) y contiene `/vendor/dsp/adsp/` con bibliotecas de audio del ADSP (`libc++.so.1`, módulos de códecs, `fastrpc_shell_0`, etc.) y `/vendor/dsp/cdsp/`. En el baseline `/vendor/dsp` **no está montado** (sí lo están `modem`, `bluetooth` y `persist`).
- Los módulos de audio vendor están presentes en `/opt/yupei/mods/vendor_dlkm` (entre otros `spf_core_dlkm`, `audio_pkt_dlkm`, `audpkt_ion_dlkm`, `gpr_dlkm`, `q6_dlkm`, `adsp_loader_dlkm`, `audio_prm_dlkm`, `q6_pdr_dlkm`, macros `lpass_cdc_*`, `wsa884x_dlkm`, `sia91xx_dlkm`, `machine_dlkm`, etc.) pero **no cargados** por el servicio filtrado de Fase 5.8.
- `/usr/lib/aarch64-linux-gnu/pipewire-0.3` y WirePlumber 0.5.8 existen; PipeWire/WirePlumber están activos como usuario `yupei`. No existen `/etc/pipewire`, `/etc/wireplumber` ni el plugin PAL.
- El perfil usa `CONFIG_DEVTMPFS=n` (se conserva por KMI). `yupei-devnode` no contemplaba nodos `/dev/snd/*`, `/dev/msm_audio_ion*`, `/dev/aud_passthru_adsp`, `/dev/apr_apps2` ni `/dev/fastrpc*`.

## Arquitectura nativa reutilizable (confirmada en `archpad` y dispositivo)

1. **Firmware y ADSP**
   - Montar `dsp` (lectura) en `/vendor/dsp`.
   - Enlazar los mapas de protection domains `*.jsn` desde `/vendor/firmware_mnt/image` a `/lib/firmware` **antes** de cargar `qcom_q6v5_pas`: `pd-mapper` los enumera en el directorio del firmware (`/lib/firmware`, porque `firmware_class.path` del kernel es `/lib/firmware`). Sin esos enlaces falla con `no pd maps available`.
   - **No** enlazar `adsp.*`/`adsp_dtb.*` en `mount-firmware`: `qcom_q6v5_pas` auto-arranca el ADSP durante su probe si `adsp.mdt` está disponible, adelantándose a los listeners. Los enlaces `adsp.*`/`adsp_dtb.*` se crean en `/usr/lib/yupei/start-adsp`, ya con `pd-mapper` y `adsprpcd audiopd adsp` activos.
   - Antes de arrancar el ADSP deben estar activos el localizador de protection domains (`pd-mapper`, linux-msm) y el listener FastRPC del audio PD (`adsprpcd audiopd adsp`, `ADSP_LIBRARY_PATH=/vendor/dsp/adsp;/vendor/dsp;/vendor/lib/rfsa/adsp;/usr/lib/rfsa/adsp`). Sin ellos el firmware de audio no responde (`q6 state is down` / framework SPF-APM inactivo). `adsprpcd` espera con inotify a `/dev/fastrpc-adsp-secure`; el nodo se crea con `yupei-devnode scan` tras arrancar el ADSP (FastRPC rpmsg child).
   - Arrancar únicamente el ADSP (`remoteproc0`); **CDSP se mantiene offline** para no introducir coste/regresión energética.
2. **Módulos kernel vendor** (sin recompilar kernel)
   - Cargar en el orden stock los módulos de audio existentes con `yupei-modload.sh` (que resuelve `modules.dep`: p. ej. `spf_core_dlkm`, `audio_pkt_dlkm`, `audio_prm_dlkm`, `q6_pdr_dlkm`, `lpass_cdc_*_macro_dlkm`, `wsa884x_dlkm`, `sia91xx_dlkm`, `machine_dlkm`, etc.).
   - Resultado esperado (documentado y a verificar en Yupei): tarjeta ALSA `tuna-mtp-snd-card` con PCMs backend.
3. **Usuarios AudioReach/FastRPC**
   - FastRPC (quic/fastrpc): `adsprpcd` + `libadsprpc`.
   - `pd-mapper` (linux-msm) con parche de ruta de firmware sin salto de línea final.
   - AudioReach (`audioreach/build-audioreach.sh`): graph services (GSL + ACDB loader), graph manager (AGM), PAL, plugin PipeWire, tinyalsa/tinycompress/audio-route. El plugin PAL se adapta para mapa de 4 canales (FL FR LB RB) de los cuatro amplificadores.
4. **Configuración Xiaomi (stock ODM/vendor)**
   - `resourcemanager_tuna_mtp.xml`, `mixer_paths_tuna_mtp.xml` (mezcla de `mixer_paths_tuna_mtp.xml` + `mixer_paths_overlay_static.xml` de Xiaomi), `card-defs.xml`, `usecaseKvManager.xml`, `backend_conf.xml`.
   - `acdbdata/tuna_mtp/Mi_acdb_cal.acdb` y `Mi_workspaceFileXml.qwsp` (calibración/escena; **no se modifican ganancias ni protecciones**).
   - Los XML Android no se usan directamente como UCM2; PAL/AGM consumen su formato esperado con los ajustes Linux de `device-configs.sh`.
5. **PipeWire / WirePlumber / GNOME**
   - Sink de altavoces de 4 canales mapeado `RL FL RR FR`, upmix `simple` (izquierda a ambos altavoces izquierdos, derecha a ambos derechos), sink/headset y fuentes de micrófono; desactivar monitores V4L2/libcamera que bloquean WirePlumber.
   - Reglas udev para `aud_pasthru_adsp`, `apr_apps2`, `msm_audio_ion*` (grupo `audio`); ampliar `yupei-devnode` para crear esos nodos con `CONFIG_DEVTMPFS=n`.

## Evidencia de auditoría

- `evidence/phase6.0_audit_20261218/01_device_input_asound_audit.txt`
- `evidence/phase6.0_audit_20261218/02_device_input_audio_dirs_audit.txt`
- `evidence/phase6.0_audit_20261218/03_device_deep_input_audio_audit.txt`
- `evidence/phase6.0_audit_20261218/04_device_vendor_archpad_strings_audit.txt`
- `evidence/phase6.0_audit_20261218/09_device_desktop_pipewire_audit.txt`
- `evidence/phase6.0_audit_20261218/11_device_gnome_environment_audit.txt`
- `evidence/phase6.0_audit_20261218/13_device_devnode_audit.txt`
- `evidence/phase6.0_audit_20261218/14_device_partition_dsp_audit.txt` (pendiente de anexar si se conserva)
- `archpad`: `/tmp/opencode/archpad/docs/PORTING.md` (§27–28, audio), `audioreach/`, `fastrpc/`, `pd-mapper/`, `rootfs/overlay/etc/{pipewire,wireplumber,udev}` (referencia de diseño; no se copia sin adaptar).

## Restricciones de seguridad aplicadas al audio

- Comenzar por volumen mínimo y señales cortas; no modificar ganancias, controles de protección de altavoces, térmicas ni calibraciones desconocidas.
- No recompilar kernel; reutilizar módulos vendor existentes (KMI 6.6.118).
- Mantener `CDSP` offline, no tocar firmware/particiones, no forzar reguladores/relojes.
- **La suspensión completa sigue sin validar**; estas pruebas son de audio en awake-idle.
