# Phase 5.7 — Bloqueadores de suspensión

## Estado de validación

**Suspensión completa NO validada.** `freeze`, `s2idle` y `deep` solo tienen sondas puntuales de 5 s; `deep` emite dos `WARNING` de `mi_power`/timekeeping sin resolver. No hay pruebas largas, repetidas, de soak, de estrés ni ciclos de suspensión; el perfil persistente 5.8 (`qcom_lpm` + `sleep_disabled=0`) no valida ni implementa suspensión completa. No usar estos resultados como validación de producción.

## Resueltos / condiciones observadas

1. **DWC3 bloqueaba `freeze` (resuelto con UCSI/ADSP activos):** en el primer intento `a600000.dwc3` devolvía `-16` (`-EBUSY`) desde `dwc3_core_prepare` en `device_prepare`, incluso con cable fuera y gadget UDC desvinculado. La causa observada es que en arranque limpio v22 ADSP está offline y UCSI no registra Type-C; el init fuerza `role=device` y deja `vbus_active=true`, por lo que el desenchufe físico no llega al DRD. Al ejecutar `scripts/bootstrap_telemetry.sh` (ADSP `running`, UCSI/Type-C presentes), el desenchufe se propagó (`state=not attached`, `carrier=0`, `dwc3`/`ssusb` `runtime_status=suspended`) y `freeze` 5 s completó con `suspend_rc=0`, `suspend_stats.success=1` y despertar por IRQ 36 `pm8xxx_rtc_alarm` tras 5787 ms. Evidencia: `evidence/phase5.7_freeze5_success_ucsi/` y `phase5.7_freeze5_blocker.txt`.
2. **`wakeup_count` no retorna con el estado conectado actual:** una lectura limitada a 5 s expira (`rc=124`). La causa observable son wakeup sources permanentemente activas, en especial `a600000.ssusb` y `898000.qcom,qup_uart`; no impidió el `freeze` exitoso con el cable desenchufado.
3. **USB y Bluetooth UART activos:** PowerDet reporta ambas fuentes activas durante cientos de segundos. El UART no puede pasarse a runtime autosuspend sin romper HCI (hallazgo 5.5). En la prueba de suspend se apagaron Wi‑Fi/BT y se desenchufó el USB físicamente.
4. **Telemetría RPMh en el arranque limpio:** `qcom_stats` no está cargado por defecto; el script de ciclo lo carga de forma reversible antes de la prueba, sin confundir APSS RPMh con system suspend.

## Riesgos pendientes de validar

- `s2idle` vía `mem` quedó validado (5 s, RTC, `success=2`). `deep` de 5 s también completó y despertó por RTC (`success=3`, CPU1–7 apagados, `suspend for 5245 ms`), pero emitió dos `WARNING` en `kernel/time/timekeeping.c:821 ktime_get_real_ts64` desde `power_debug_suspend_trace_probe [mi_power]` durante la entrada y salida. No hubo panic/cuelgue; esos WARNING deben investigarse antes de declarar `deep` limpio o repetir pruebas más largas.
- El bootstrap ADSP/UCSI es runtime y no está integrado en el rootfs v22 inmutable; sin él, el desenchufe físico no se detecta y el script aborta de forma segura.
- Callbacks suspend/resume de DRM/MSM, KGSL, touch, WLAN/WPSS, Orne Bluetooth y UCSI/DWC3.
- Votos interconnect/DCVS y dependencias `fw_devlink.strict=1`.
- CDSP sigue offline y WPSS running; no deben cambiarse solo para forzar suspend.
- `disk` está anunciado por configuración genérica, pero no se considera usable ni se probará.

## Decisión

Solo hay **sondas preliminares de 5 s** para `freeze`, `s2idle` vía `mem` y `deep`, con evidencia raw; `deep` tiene la salvedad de los dos WARNING de `mi_power`/timekeeping. La **suspensión completa no está validada** y no se repiten pruebas `deep` más largas automáticamente; primero debe revisarse el warning. Fase 5.8 (`qcom_lpm` awake-idle) tiene A/B/C medidos, D descartado, y un perfil persistente separado verificado en dos arranques (`QCOM_LPM_INTEGRATION.md`), pero Fase 5.8.3 de estabilidad sigue pendiente. Mantener el resguardo de ADSP/UCSI, desenchufe físico confirmado, `dwc3`/`ssusb` en runtime suspended, alarma RTC armada y sin forzar `power/control` ni desvincular el UDC a ciegas.
