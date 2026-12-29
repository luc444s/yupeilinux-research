# Phase 7.0 — Validación en dispositivo

Perfil: `phase7.0-ultra-deep-idle-v1` (artefacto final SHA256 `422950d99211e9fe03799d85c7d92f0c9968b9db1be6e0e8f3efae572d3d393e`; build de medición `1e2a0db6…`, idéntico en política/telemetría). Fecha de dispositivo 2026-04-13/14 UTC; fechas de host 2026-12-19.

## Condiciones comunes

- Dispositivo Xiaomi Pad 8 (`yupei`), Debian 13 nativa desde ramdisk, kernel 6.6.118-4k #20, sin tocar particiones/HyperOS/v22/5.8/6.0/imagen de boot.
- USB **físicamente desconectado**, `udc=a600000.dwc3 state=not attached`, `carrier=0`, `dwc3=suspended`, `ssusb=suspended`.
- Pantalla DPMS Off (`bl_power=4`, `drm active=0`), Wi-Fi off (`oper=down`, RFKill/fuera), Bluetooth off (`hci=0`, `ttyHS0=suspended/auto`).
- Audio de usuario liberado con `yupei-audio-idle auto`; `user.slice` congelado (`cgroup.freeze=1`) durante las corridas de energía; ADSP running; `qcom_lpm sleep_disabled=0`, `prediction_disabled=0`, gobernador `qcom-cpu-lpm`; `qcom_stats` cargado para telemetría RPMh.
- Batería: SoC 5 % estable durante toda la sesión, `vbatt` 3,684–3,686 V, `temp` 31–33 °C. `rm` del gauge con resolución de 1 mAh (1000 µAh).
- `yupei-power-report` v1.2: residencias limitadas a 100 % y contadores Qualcomm convertidos con tick 19,2 MHz. En las corridas awake no hubo residencias >100 % (máximos CPU0 state2 99,88 %, CPU7 95,98 %); las anomalías crudas quedan en `raw_residency_pct`/`counter_anomaly`.

## 1. Nivel 1 — Awake-idle con política (3 × 100 s)

| Corrida | Potencia media (mW) | V medio (mV) | I medio (µA) | SoC (%) | T (°C) | APSS RPMh | IRQ/s | wakeups/s | CPU0/CPU7 state2 max (%) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 373,98 | 3684,6 | 101 500 | 5 | 33,0 | 93,58 % (Δ792, 93,589 s) | 28,01 | 0,0 | 99,88 / 95,97 |
| 2 | 351,54 | 3684,9 | 95 400 | 5 | 32,5 | 93,79 % (Δ766, 93,810 s) | 27,09 | 0,0 | 99,88 / 95,98 |
| 3 | 359,27 | 3684,9 | 97 500 | 5 | 32,0 | 93,76 % (Δ728, 93,778 s) | 27,07 | 0,0 | 99,87 / 95,98 |

**Media 361,6 ± 11,4 mW** (mediana 359,3; rango 351,5–374,0). **Objetivo Nivel 1 ≤ 400 mW: cumple.** Frente a Fase 5.8 (`377,8 ± 8,4 mW` a SoC 51 %): −16,2 mW nominales, con la salvedad de SoC diferente. Frente a la medición 6.0 (`586,8 mW` a SoC 13 %): −225,2 mW y APSS 93,7 % vs ~1 %. La causa exacta del estado bajo de 6.0 sigue documentada en `AUDIO_REGRESSION.md`.

## 2. Niveles 2–4 — `s2idle` con alarma RTC (3 × 100 s, sin polling durante la suspensión)

Cada entrada se realiza con `/usr/local/sbin/yupei-suspend-guard s2idle 100`: arma `rtc0/wakealarm +100`, escribe `mem` (con `mem_sleep=s2idle`), y al volver captura inmediatamente batería/`qcom_stats`/`suspend_stats`/`dmesg`. No hay lectura de telemetría durante los 100 s.

| Corrida | rc | elapsed RTC (s) | APSS ΔCount / Δduración | ADSP Δduración | `rm` antes → después (µAh) |
|---|---:|---:|---:|---:|---:|
| 1 | 0 | 101 | +1 / 100,94 s | 100,03 s | 478000 → 478000 |
| 2 | 0 | 101 | +1 / 100,89 s | 99,95 s | 478000 → 477000 |
| 3 | 0 | 101 | +1 / 100,89 s | 100,47 s | 477000 → 477000 |

- **Residencia efectiva**: APSS acumula ~100,9 s de estado profundo por cada ~100 s de suspensión (residencia ~99,9 % del intervalo; `success` incrementa en 1 por corrida). ADSP también ~100 %.
- **Energía**: `rm` baja 1000 µAh = 1 mAh en el total de las 3 corridas (intervalo de suspensión 300 s; 318 s de reloj incluyendo huecos de 5 s+logs). A 3,685 V: E = 3,685 V × 0,001 Ah = 3,685 mWh. Potencia nominal: **44,2 mW sobre 300 s de suspensión** (41,7 mW sobre 318 s de pared).
  - **Salvedad de instrumentación**: el contador de carga `rm` tiene resolución de 1 mAh; en 300 s equivale a ±22 mW. Por tanto el resultado nominal **cumple Niveles 2 (≤300), 3 (≤150) y 4 (≤50 mW)**, con horizonte de incertidumbre aproximado 22–66 mW. Para precisión <10 mW haría falta un contador coulomb de mayor resolución o una ventana agregada más larga, que no estaba disponible en `fg_master` (solo `rm`/`ibatt`/`vbatt`; `power_supply/battery` no existe con el cierre mínimo).
- Diferencia frente a awake: ~361,6 → ~44 mW nominales (−88 %).

## 3. Estabilidad — 20 ciclos consecutivos

- **20/20 ciclos `s2idle` de 5 s completados con rc=0** (`cycles/`, `suspend_runs_summary.txt`), `elapsed RTC=6 s` en todos.
- `suspend_stats` final tras la sesión + pruebas de botón: **success=25, fail=0, failed_prepare=0, failed_suspend=0, failed_resume=0**, `last_failed_dev` vacío.
- `systemd=running`, `failed_units=0` tras los 20 ciclos y las pruebas.
- `dmesg`: sin kernel panic, sin nuevos errores de timekeeping, sin nuevos fallos de firmware. Sí aparece el mensaje preexistente `INFO: task adci_thread blocked for more than 120 seconds` (cadena `qcom_scm`/`si_core_module`, autenticación de carga/seguridad Xiaomi), ya presente en `dmesg` antes del inicio de la sesión (línea a 242,65 s; sesión inicia a 246 s) y repetido cada ~120 s durante la suspensión; se documenta como bloqueo preexistente ajeno a la suspensión, no como fallo nuevo de suspend/resume.
- Los `Call trace` nuevos contados son únicamente las repeticiones de ese `hung_task` de `adci_thread`; no hay WARNING de `timekeeping` ni de `mi_power` en `s2idle`.

## 4. Despertar por botón físico y RTC

- **RTC**: en las 3 × 100 s y en los 20 ciclos `dmesg` muestra `Resume caused by IRQ 36, pm8xxx_rtc_alarm`. Evidencia en `suspend/*/cycle.log` y `dmesg-end.txt.gz`.
- **Botón físico** (`button_wake_physical_clean.txt`): con `s2idle` armado a 60 s y USB desconectado, una pulsación de power despertó a los **6 s**:
  - `pmic_pwrkey` IRQ 300: **Δ=1**; `pm8xxx_rtc_alarm` IRQ 36: **Δ=0**.
  - `dmesg`: `PM: pm_system_irq_wakeup: 300 triggered pmic_pwrkey`; `Resume caused by IRQ 300, pmic_pwrkey`; `suspend for 5599 ms`, `AP total resume time 16 ms`.
  - `rc=0`, `systemd=running`, `failed=0`, `udc=not attached`, `dwc3/ssusb=suspended`.
- Primer intento también despertó a los 10 s sin disparar RTC (IRQ 300 registrada en dmesg; `Resume cause unknown` en `mi_power`), guardado en `button_wake_first_attempt.txt`.

## 5. Recuperación funcional

Tras la sesión de 20 ciclos (con `user.slice` descongelado y audio reanudado):

- **Pantalla/GPU/táctil**: `panel_power on` → `bl_power=0`, `dpms=On`, `drm active=1`; GPU Adreno 825 264 MHz, 0 % busy; `xiaomi_touch_resume_work` incrementó eventos (4→6), 15 nodos `/dev/input/event*`, IRQ `xiaomi_tp` activa. Luego `panel_power off` → `bl_power=4`, `active=0`.
- **Audio y micrófono**: `pw-play` rc=0; en la primera recuperación `pw-record` daba RMS 0 porque al reiniciar WirePlumber se perdía el `default_source` (sin `*` en Microphone). Se corrigió `yupei-audio-idle resume` para restaurar `default_sink`/`default_source` esperando a que aparezcan los nodos; en el perfil final `422950…` la prueba mostró `default_sink=46`, `default_source=48`, captura de 372 736 bytes, **RMS=26,5, peak=163** (señal de micrófono no nula). Prueba manual de la misma lógica con IDs dinámicos 47/48: RMS 84,7.
- **Wi-Fi/Bluetooth**: `nmcli radio wifi on` → `enabled`, interfaz `wlan0` presente (`DOWN/<NO-CARRIER>` porque el perfil no guarda red, estado normal); `rfkill unblock bluetooth` → `hci0` presente, `ttyHS0=active/on` (workaround UART aceptado). Sin errores de firmware.
- **Batería/térmica**: `fg_master` legible (`vbatt/ibatt/rsoc/temp/rm`); zonas térmicas activas (aoss, cpu, ddr, gpu, camera, video, nsphvx, nsphmx…); dispositivos de cooling intactos (cpu-hotplug, thermal-pause, cpufreq, panel0-backlight, kgsl, icnss, ufs…). No se modificó ninguna protección térmica.
- **Recuperación de arranque**: el perfil se reconstruye desde el tar en cada `fastboot boot`; si el kernel se cuelga, el watchdog `yupei-watchdog`/reset devuelve a Android (observado durante el desarrollo; ninguna partición fue escrita). `yupei-recovery` USB-NCM/telnet sigue disponible al arrancar.

## 6. Instrumentación corregida

- `yupei-power-report` v1.2 (`schema yupei-power-report/1`):
  - `residency_pct` de CPUIdle y de contadores Qualcomm limitado a `[0,100]`; se conserva `raw_residency_pct` y `counter_anomaly` (resuelve los 119–130 % observados en Fase 5.8 por contabilidad vendor de estados de cluster).
  - `QCOM_TICK_HZ = 19200000.0`; se añaden `delta_duration_s` y `residency_pct` a cada subsistema (`qcom_stats` y `subsystem_sleep_state`) y a los resúmenes; se documenta la unidad en `capabilities`.
- Para suspensión real, `yupei-suspend-guard` toma las muestras **solo antes y después** del intervalo; no ejecuta el monitor periódico durante `s2idle`. La energía de suspensión se deriva del contador `rm` antes/después con la limitación de resolución indicada.

## 7. Pogo (teclado) desconectado — medición informativa con USB conectado

Con el teclado pogo desconectado (`Nanosic ... Connected=[0] Power=[0]`), pantalla off, Wi-Fi/BT off, 100 s con USB conectado (por tanto neto con offset VBUS, **no** comparable en absoluto con las cifras untethered): `mean_all=33,13 mW`, `mean_discharge=73,63 mW`, V=3682,1 mV, I=9 000 µA, IRQ=69,6/s, APSS=80,5 %. JSON en `pogo_detached_attached_idle_100s.json`; la medición untethered equivalente no se ejecutó por tiempo/batería (SoC 3–4 %).

## Bloqueadores / pendientes honestos

1. **Causa raíz del estado bajo de 6.0 no cerrada**: KGSL/GMU, secuencia DRM/SDE (`mode2 entry failed ret:-16`) y votos residuales RPMh/interconnect son sospechosos documentados; no se reprodujo de forma determinista. En la configuración 7.0 medida la regresión sí está ausente (361,6 mW, APSS 93,7 %).
2. **`deep` no validado limpio**: emite WARNING de `mi_power`/timekeeping de Fase 5.7 sin resolver; no se usó para las mediciones.
3. **Resolución del gauge**: `rm` en pasos de 1 mAh; el resultado ≤50 mW es nominal con incertidumbre ±22 mW en 300 s.
4. **Carga en ramboot**: el cierre mínimo de telemetría no incluye el stack completo de carga; el dispositivo carga en Android a 500 mA (observado). No se modificó la política de carga/thermal.
5. **Hung task preexistente `adci_thread`** (`si_core_module`/`qcom_scm`) en `dmesg`, ajeno a suspend/resume.
6. **SoC bajo** (5 % en la sesión, 3–4 % al final): las mediciones son válidas en condiciones equivalentes dentro de la sesión (SoC 5 % estable), pero no a SoC 51 % como 5.8.
