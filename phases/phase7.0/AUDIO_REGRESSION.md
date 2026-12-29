# Phase 7.0 — Regresión energética del perfil 6.0 y liberación de audio

## Resultado observado

Referencias: Fase 5.8 Escenario A = **377,8 ± 8,4 mW**; Fase 6.0 (3×300 s tras pruebas de audio en el mismo arranque) = **586,8 mW** (+209 mW). En el mismo arranque de 6.0 se observó APSS RPMh con residencia ~1 % (166 entradas / ~35e6 ticks en 300 s) frente a ~85,8 % de 5.8.

## Aislamiento realizado en dispositivo

1. **Arranque limpio 6.0 con audio completo** (card `tuna-mtp-snd-card`, ADSP running, `pd-mapper`, `adsprpcd audiopd`, PipeWire/WirePlumber, módulos de audio): pantalla off, Wi-Fi/BT off, `qcom_lpm sleep_disabled=0`: APSS **79–85 %** en ventanas de 10–20 s. Es decir, la pila de audio cargada y ociosa **no** reproduce por sí sola la caída a 1 %.
2. **Reproducción/captura**: `pw-play` (0,05–1,0), `pw-record` 4 s y loopback altavoz→micro; tras terminar los streams, APSS sigue **80–88 %**. PipeWire mantiene abiertos `controlC0`, `aud_passthru_adsp`, `msm_audio_ion`; no hay PCM abierto sin stream.
3. **Liberación selectiva en el arranque bajo (6.0)**:
   - Parar WirePlumber solo, luego `pipewire`/`pipewire-pulse`/sockets: APSS sigue ~1 %.
   - Parar `adsprpcd` (audiopd): APSS sigue ~1 %.
   - Parar ADSP (`echo stop > remoteproc0/state`, offline): APSS sigue ~1 %.
   - Parar `yupei-gnome-shell.service`: APSS sigue ~1 %.
   - Recargar los módulos de audio por grupos en el perfil sonda sin card (core/spf/gpr, SWR/WCD, amplificadores/machine, macros LPASS, códecs/FastRPC) mantuvo APSS **61–63 %**; no fue posible registrar la card en ese orden (probe diferido), pero descarta que la simple carga de módulos bloquee APSS.
4. **Disparador no determinista**: en un arranque largo de 6.0 la APSS cayó a ~1 % tras una interacción física (botón de encendido y/o ciclo de pantalla); no se reprodujo de forma consistente con ciclos de pantalla por software, botón físico aislado, reproducción/captura, desenchufe/reconexión USB, carga o no del gauge de batería. Se capturó un estado bajo con:
   - `pm_genpd`: display/GDSC/GPU apagados; `sde_cesta` suspended, pero `dmesg` muestra `sde_cesta_check_mode2_entry_status: mode2 entry failed, trial:10, status:0x0` y `mode2 entry failed ret:-16` en el apagado de pantalla.
   - KGSL: `3d00000.qcom,kgsl-3d0` aparece `active` con `runtime_usage=1` (vendor KGSL no expone runtime_status estándar; `gpu_cc_cx_*` GDSC off-0).
   - Interconnect: `llcc_mc`/`ebi` con voto activo de USB (`a600000.ssusb` 1 000 000 KB/s) y `llcvt_state status 0x0`; `cxvt_state` idéntico al estado bueno.
   - `qcom_stats`: `aosd/cxsd/ddr` en 0; APSS apenas avanza; ADSP ~100 %.
   - Clocks/reguladores habilitados y `pm_qos` sin diferencias respecto al estado bueno.  
   **Conclusión**: quedan como sospechosos KGSL/GMU (referencia de energía no liberada), DRM/SDE (secuencia de apagado incompleta) y/o votos residuales RPMh/interconnect; no se declaró una causa raíz única sin una captura baja reproducible.

## Dependencia de la telemetría de batería con ADSP

- Sin ADSP/gauge, `/sys/class/xm_power/fg_master` no existe: `xiaomi_power` registra `get battery power supply failed` y no hay potencia de batería.
- El bootstrap mínimo (enlaces de firmware ADSP + cierre `mca_qcom_battery_gauge`) arranca ADSP y expone `vbatt/ibatt/rsoc/temp/rm`. El perfil 7.0 lo persiste con `yupei-battery-telemetry.timer` a los 20 s (ejecutarlo en el arranque temprano bloqueó el boot; ver `VALIDATION.md`).
- Por ello **ADSP no se detiene** en la política de reposo; la liberación dinámica de audio se limita a los endpoints de usuario y no rompe las PDs de firmware.

## Liberación dinámica implementada

`/usr/local/sbin/yupei-audio-idle`:
- `active`: devuelve éxito si algún proceso cliente mantiene `/dev/snd/pcm*` abierto.
- `release`: solo si no hay cliente PCM, detiene `wireplumber`, `pipewire`, `pipewire-pulse` y sus sockets de usuario; deja intactos `pd-mapper`, `adsprpcd`, ADSP y el driver de sonido.
- `resume`: reinicia los servicios y **restaura** `default_sink=Speakers` y `default_source=Microphone` (sin esto el micrófono capturaba silencio tras el reinicio de WirePlumber; corregido en el artefacto final `48f58308…`).
- `auto`: usado por `yupei-idle-policy` antes de entrar en reposo; no corta audio si hay reproducción/captura activa.
- Se integra con `awake-enter`, `awake-leave` y `suspend`.

## Diferencia medida frente a 5.8

Con la política 7.0 (pantalla off, Wi-Fi/BT off, audio de usuario liberado, `user.slice` congelado durante la medición, `qcom_lpm sleep_disabled=0`, sin suspensión) el consumo medido fue **361,6 ± 11,4 mW** a SoC 5 % (3,685 V), frente a **377,8 ± 8,4 mW** de 5.8 a SoC 51 %. La diferencia de SoC impide atribuir todo el delta a la política, pero el resultado no muestra la regresión de 6.0 en la configuración medida. La causa exacta del estado bajo de 6.0 sigue documentada como bloqueador abierto.
