# Phase 7.0 — Yupei Ultra Deep Idle

Perfil independiente: **`phase7.0-ultra-deep-idle-v1`**  
Base inmutable: `phase6.0-hardware-audio-v1` (SHA256 `e97a3da0…`). No se modificaron 6.0, 5.8, v22, la imagen de boot ni particiones/HyperOS. Todo se ejecuta desde el ramdisk reconstruido por el initramfs; el bloqueo de recuperación USB-NCM (`yupei-recovery`) y el arranque a Android quedan intactos.

## Artefacto

- `/home/lucas/yupei-phase7-work/phase7.0-ultra-deep-idle-v1/rootfs-phase7.0-ultra-deep-idle-v1.tar.gz`
- SHA256 final: `422950d99211e9fe03799d85c7d92f0c9968b9db1be6e0e8f3efae572d3d393e` (635 488 225 bytes)
- Build reproducible: `scripts/phase70_build_profile.sh` (verifica SHA del padre 6.0, v22 y boot image; no toca el archivo `no-tocar`).
- Artefacto de la sesión energética 3×100 s: build anterior `1e2a0db6654eb5be74409547d43e03426583367875e97665c3268398cb936010`; el build final añade la restauración explícita de `default_sink=Speakers` y `default_source=Microphone` en `yupei-audio-idle resume` (regresión de micrófono detectada en la recuperación) y difiere el timer de telemetría a `OnBootSec=90s` para evitar una carrera con el bring-up de ADSP/audio que colgó el boot en una prueba; la política de suspensión y la instrumentación son idénticas. El perfil final fue arrancado y verificado: 0 unidades fallidas, timer de batería activo, `yupei-audio-idle release/resume` restaura Speakers/Microphone y `pw-record` captura RMS no nulo (`final_profile_verify_audio_recovery.log`).

## Qué añade el perfil

- `/usr/local/bin/yupei-power-report` **v1.2**: instrumentación corregida.
  - Residencias CPUIdle limitadas a `[0,100]`; valor crudo en `raw_residency_pct` y bandera `counter_anomaly`.
  - Contadores Qualcomm (`qcom_stats`, `subsystem_sleep_state`) convertidos con tick de **19,2 MHz**: `delta_duration_s` y `residency_pct` limitado a 100.
- `/usr/local/bin/yupei-display.py`: control de pantalla por Mutter `DisplayConfig.PowerSaveMode`.
- `/usr/local/sbin/yupei-battery-telemetry` + `.service` + `.timer` (`OnBootSec=20s`): persiste el cierre mínimo stock `mca_qcom_battery_gauge` para telemetría `xm_power/fg_master` sin bloquear el arranque (se descubrió que ejecutarlo durante el arranque temprano colgaba el boot; el timer lo difiere tras el bring-up de audio).
- `/usr/local/sbin/yupei-audio-idle`: libera dinámicamente los endpoints de usuario (WirePlumber/PipeWire/PipeWire-Pulse) solo si no hay ningún cliente con `/dev/snd/pcm*` abierto; `resume` los restaura y repara los dispositivos por defecto Speakers/Microphone. No detiene ADSP ni las PDs de firmware (`pd-mapper`, `adsprpcd`) porque la telemetría de batería depende de ADSP y porque detenerlas no eliminaba el bloqueo observado.
- `/usr/local/sbin/yupei-suspend-guard`: suspensión con **alarma RTC obligatoria** (`s2idle`, `freeze` o `deep`); rechaza entrar sin `rtc0/wakealarm`, registra batería/`qcom_stats`/`suspend_stats`/`dmesg` antes y después, y limpia la alarma al salir.
- `/usr/local/sbin/yupei-idle-policy`: política reversible (`status`, `audio-release/resume/auto`, `freeze-users/unfreeze-users`, `awake-enter/leave`, `suspend <modo> <segundos> [--keep-display-off]`).
- `yupei-idle-policy.service` opcional, condicionada a `/etc/yupei-idle-policy.enable`; por defecto no suspende automáticamente.

## Documentación

- [`AUDIO_REGRESSION.md`](AUDIO_REGRESSION.md) — investigación de la regresión 6.0, LPASS/ADSP/PAL/adsprpcd/pd-mapper/PipeWire/WirePlumber, dependencia de telemetría con ADSP y bloqueadores residuales.
- [`DEEP_STATES.md`](DEEP_STATES.md) — estados profundos Qualcomm, votos, PM QoS, power domains y wakeups soportados por kernel/DT/firmware.
- [`VALIDATION.md`](VALIDATION.md) — resultados medidos, 3×100 s, 20 ciclos, botón físico, RTC, recuperación y criterios de estabilidad.
- [`RECOVERY.md`](RECOVERY.md) — rollback/recuperación y reproducibilidad.

## Evidencia

`evidence/phase7.0_validation_20261219/`: JSON de las 3 corridas awake, `run.log`, resúmenes y logs crudos de las 3 suspensiones de 100 s y 20 ciclos, `suspend_stats`, `dmesg` inicial/compreso, primer intento y recuperación de audio/vídeo/radios. El `dmesg` completo final está comprimido para conservar el log sin inflar el repo.

## Resultado resumido

| Configuración (USB desconectado) | Media | Objetivo | Estado |
|---|---:|---:|---|
| Awake-idle con política (3×100 s) | **361,6 ± 11,4 mW** (373,98 / 351,54 / 359,27) | Nivel 1 ≤ 400 mW | **Cumple** |
| `s2idle` 100 s con RTC (3×100 s) | **~44 mW nominales** (Δ1 mAh · 3,685 V / 300 s; resolución del contador ±22 mW) | Niveles 2, 3 y 4 ≤ 50 mW | **Cumple nominalmente con salvedad de resolución** |
| Estabilidad | **20/20 ciclos OK**, `suspend_stats: success=25 fail=0` | 20 ciclos | **Cumple** |
| Despertar botón físico | IRQ 300 `pmic_pwrkey` Δ=1, RTC Δ=0, 6 s | Botón físico | **Cumple** |
| Despertar RTC | IRQ 36 `pm8xxx_rtc_alarm` en 3×100 s y 20 ciclos | RTC | **Cumple** |
| `deep` | No usado | Solo si soportado y sin warnings | **Bloqueado** por WARNING `mi_power`/timekeeping de Fase 5.7 sin resolver |

Detalle, salvedades de instrumentación (contador coulomb `rm` con resolución de 1 mAh) y bloqueadores en `VALIDATION.md` y `AUDIO_REGRESSION.md`.
