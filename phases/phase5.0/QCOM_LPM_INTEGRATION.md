# Phase 5.8 — Integración qcom_lpm

## Estado

**A/B/C medidos con `qcom_lpm`; D descartado por el usuario y no medido.** v22 permanece intacta y `qcom_lpm` sigue siendo una carga runtime reversible (no integrada en rootfs).

## Preparación realizada

- Script `scripts/phase58_lpm_physical_abcd.sh`: escenarios A–D (seleccionables con `SCENARIOS`), cinco ejecuciones de 300 s con intervalo 10 s, settle 120 s.
- Destino persistente durante la sesión: `/var/tmp/phase58_lpm_*` (RAM rootfs; recuperar por Telnet antes de reiniciar).
- Carga reversible de `qcom_stats` y `qcom_lpm`; exige `sleep_disabled=0`, `prediction_disabled=0`, governor `qcom-cpu-lpm` y USB físicamente desconectado (UDC `not attached`, carrier 0, `dwc3`/`ssusb` en `suspended`).
- Preflight exige ADSP `running`, UCSI `online=1`, Wi‑Fi asociado y, para C/D, HID conectado.
- Rollback: `sleep_disabled=1`, governor `menu`, restaurar radios/display; reinicio limpio para descargar `qcom_lpm`.

## Mediciones válidas (2026-04-13, USB físicamente desconectado)

Condiciones comunes en las cinco corridas de cada escenario: pantalla DPMS Off (`bl_power=4`, `drm active=0`), USB `state=not attached`, `external_power=False` en los 30/30 intervalos por corrida, temperatura/voltaje capturados, governor `performance`, `qcom_lpm` `sleep_disabled=0`, `prediction_disabled=0`. Sin carga de batería.

| Escenario | Condiciones | Potencia media ± DE (mW) | Mediana (mW) | IC 95 % (mW) | APSS RPMh | WPSS RPMh | ADSP RPMh | IRQ/s |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| **A** | Wi‑Fi OFF, BT OFF | **377.8 ± 8.4** | 378.7 | 367.4–388.2 | ~85.8 % | ~100 % | ~100 % | 52.6 |
| **B** | Wi‑Fi asociada, BT OFF | **833.6 ± 40.6** | 845.3 | 783.2–884.1 | ~72.7 % | ~42.3 % | ~100 % | 190.3 |
| **C** | Wi‑Fi OFF, BT ON, HID conectado | **634.8 ± 5.0** | 633.8 | 628.6–641.0 | ~0.8 % | ~100 % | ~100 % | 54.1 |

Corridas individuales (mW):

- A: `384.7, 378.7, 373.7, 365.7, 386.2`
- B: `845.3, 865.5, 806.8, 873.2, 777.4`
- C: `633.8, 641.7, 629.3, 631.2, 637.8`

Evidencia cruda con `SHA256SUMS`:

- A/B: `evidence/phase5.8_lpm_ab_20260413T195022Z/` (5 JSON A, 5 JSON B, condiciones A/B, `run.log`).
- C: `evidence/phase5.8_lpm_cd_20260413T205354Z/` (5 JSON C, condiciones C, `run.log`, `conditions_D_before.txt` del intento D abortado; **sin JSON D**).

## Comparación con Fase 5.6 (sin USB)

| Escenario | v22 5.6 (mW) | 5.8 con qcom_lpm (mW) | Diferencia | Nota |
|---|---:|---:|---:|---|
| A | E_A 603.4 ± 13.8 | 377.8 ± 8.4 | **−225.6 mW (−37.4 %)** | Mejora clara; APSS duerme ~86 % |
| B | E_B 634.1 ± 18.9 | 833.6 ± 40.6 | **+199.5 mW (+31.5 %)** | Anómalo; ver abajo |
| C | E_C 666.6 ± 8.1 | 634.8 ± 5.0 | −31.8 mW (−4.8 %) | Mejora pequeña; APSS RPMh colapsa a ~0.8 % |
| D | E_D 711.5 | — | — | Descartado por el usuario; no medido |

Observaciones:

- **B es válido en condiciones pero anómalo** frente a 5.6: presenta ~190 IRQ/s (frente a ~52–54 en A/C), mucho tráfico `WLAN_CE_7`, intervalos alternantes ~350–1400 mW y WPSS durmiendo solo ~42 %. No debe presentarse como regresión limpia de `qcom_lpm` sin repetir B en una ventana Wi‑Fi más tranquila o analizar el tráfico de red.
- **C:** el enlace Bluetooth/HID con `ttyHS0` activo mantiene despierto el APSS (residencia RPMh ~0.8 %), por lo que la ganancia de `qcom_lpm` es mínima; el consumo se mantiene cerca de 5.6.
- **D descartado:** el mouse Logi M196 se desconecta si no se mueve. Un intento C/D abortó en el settle de D (21:24:49) con `mouse_connected=0`, sin aceptar datos D. Se verificó que un movimiento mínimo mantiene la pantalla en DPMS Off (`bl_power=4`, `drm active=0`), pero el usuario indicó que el consumo de D es irrelevante y se descartó; el runner D-only se detuvo antes del desenchufe y se limpió el estado. No existe medición D válida.
- El runner C/D-only mantiene Bluetooth encendido durante la espera de desenchufe para evitar que el HID tenga que reconectar tras reactivar BT; A/B usan `bt_off` como en el diseño original.

## Pendiente / siguientes pasos

- Decidir si se repite B en una ventana Wi‑Fi tranquila para separar el efecto de red de `qcom_lpm`.
- Completar Fase 5.8.3 (estabilidad: arranques, idle 1 h, cargas CPU/GPU, Wi‑Fi/BT/USB, batería) antes de integrar `qcom_lpm` en un rootfs versionado.
- Mantener v22 y boot image estables intactos; para descargar `qcom_lpm` de forma limpia se requiere reinicio (no tiene `module_exit`).
