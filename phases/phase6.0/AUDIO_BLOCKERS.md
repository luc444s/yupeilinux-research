# FASE 6.0 — Bloqueadores y riesgos de audio (estado inicial)

## Bloqueadores actuales (línea base 5.8)

1. **Sin tarjeta ALSA ni usuarios AudioReach instalados:** `/proc/asound/cards` vacío; faltan `pd-mapper`, `adsprpcd`/FastRPC, PAL/AGM/GSL y el plugin PipeWire `libpipewire-module-pal`.
2. **ADSP offline:** `/lib/firmware/adsp.mdt` y `adsp_dtb.mdt` no están enlazados desde `/vendor/firmware_mnt/image`; además el audio PD necesita `pd-mapper` y `adsprpcd audiopd adsp` activos antes de arrancar el ADSP.
3. **Partición `dsp` no montada:** `/vendor/dsp/adsp` (bibliotecas DSP) no está disponible en `/vendor/dsp`; el dispositivo sí tiene `dsp_b` ext4 (verificado).
4. **Módulos de audio no cargados:** todos existen en `/opt/yupei/mods/vendor_dlkm`, pero el servicio filtrado de Fase 5.8 no los carga; hay que respetar orden/dependencias y verificar compatibilidad KMI.
5. **`CONFIG_DEVTMPFS=n`:** los nodos de ALSA/AudioReach/FastRPC (`/dev/snd/*`, `/dev/msm_audio_ion*`, `/dev/aud_pasthru_adsp`, `/dev/apr_apps2`, `/dev/fastrpc*`) no se crean con el `yupei-devnode` actual; se amplió la lista blanca y se validará.
6. **Configuración Xiaomi:** los XML/ACDB no están en el rootfs; hay que extraerlos del ROM stock y adaptarlos con el script de `archpad` (no son UCM2 directos).
7. **Sin herramientas ALSA de prueba:** `aplay`/`arecord`/`amixer` no están instalados en el baseline; se usarán herramientas del contenedor/estáticas o PipeWire/agm hasta decidir si se añaden al perfil. No se instalarán paquetes innecesarios en el rootfs sin justificar.

## Riesgos / precauciones

- **Protección de altavoces:** no tocar ganancias ni desactivar protecciones (los amplificadores SIA91xx y su tuning viven en el ACDB/mixer de Xiaomi). Empezar con volumen mínimo y tono corto; no reproducir a máxima ganancia ni con señales de larga duración hasta validar la ruta.
- **Calibración/Acdb:** `Mi_acdb_cal.acdb` y `Mi_workspaceFileXml.qwsp` son de Xiaomi/Qualcomm; se usan sin modificar. Si AudioReach no carga la calibración o falla un backend, se documenta el bloqueo en vez de reinventar parámetros.
- **ADSP/FastRPC:** un fallo de arranque de ADSP puede dejar el audio PD sin servicio; el perfil debe permitir rollback limpio (reinicio al perfil 5.8) y no forzar firmware ni cambiar particiones. No se arranca CDSP.
- **Consumo:** la pila de audio/ADSP añade actividad; se medirá el Escenario A (5×300 s, sin audio) frente a 377.8 ± 8.4 mW y se documentará cualquier incremento. ADSP ya era necesario para telemetría de batería en mediciones previas; aquí se persiste ADSP/audio, por lo que la comparación debe incluir el coste del stack.
- **Suspensión:** sigue **no validada**; no se configura suspensión ni se usan pruebas de audio con pantalla apagada/suspend.

## Pendiente de resolver en 6.0.4–6.0.8

- Completar build e instalación de FastRPC, `pd-mapper` y AudioReach; comprobar `tuna-mtp-snd-card` y rutas de reproducción/captura.
- Validar reproducción segura en altavoces (volumen mínimo, estéreo 4 canales, silencio, liberación de recursos) y captura de micrófonos (ALSA/PipeWire/GNOME).
- Validar PipeWire/WirePlumber + GNOME tras dos reinicios; medir Escenario A y documentar resultados/bloqueos.
