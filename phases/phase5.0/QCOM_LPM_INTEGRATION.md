# Phase 5.8 — Integración qcom_lpm

## Estado

**Preparada pero sin mediciones válidas todavía.** v22 permanece intacta.

## Preparación realizada

- Script `scripts/phase58_lpm_physical_abcd.sh`: escenarios A–D, cinco ejecuciones de 300 s con intervalo 10 s, settle 120 s.
- Destino persistente durante la sesión: `/var/tmp/phase58_lpm_abcd` (RAM rootfs; recuperar por Telnet antes de reiniciar).
- Carga reversible de `qcom_stats` y `qcom_lpm`; exige `sleep_disabled=0`; bootstrap de telemetría de batería y verificación de `vbatt`/`ibatt` antes de medir.
- Rollback: `sleep_disabled=1`, governor `menu`, restaurar radios/display; reinicio limpio para descargar `qcom_lpm`.

## Ejecución 1 cancelada

Se canceló durante la ventana previa a medición porque Wi‑Fi resultó `disconnected`; no se aceptaron datos. Tras intentar reconectar y cancelar, el host perdió USB y el usuario recuperó HyperOS con reinicio físico. No hay evidencia suficiente para atribuir ese evento a suspend.

## Pendiente

Con Wi‑Fi asociado y en una sesión limpia, ejecutar los 20 bloques (mínimo 100 min), recuperar JSON/condiciones, calcular media/mediana/DE/IC y comparar con E_A 603.4, E_B 634.1, E_C 666.6, E_D 711.5 mW.
