# Phase 5.7 — Bloqueadores de suspensión

## Bloqueadores confirmados

1. **DWC3 bloquea `freeze`:** `a600000.dwc3` devuelve `-16` (`-EBUSY`) desde `dwc3_core_prepare` en `device_prepare`, incluso con cable físicamente fuera y gadget UDC desvinculado. El intento no entra en suspend (`0 ms`), por lo que la alarma RTC no puede dispararse durante suspend.
2. **`wakeup_count` no retorna con el estado conectado actual:** una lectura limitada a 3 s expira. La causa observable son wakeup sources permanentemente activas, en especial `a600000.ssusb` y `898000.qcom,qup_uart`; el comportamiento es coherente con la espera de estabilización del framework wakeup, no con una prueba suspend fallida.
3. **USB y Bluetooth UART activos:** PowerDet reporta ambas fuentes activas durante cientos de segundos. El UART no puede pasarse a runtime autosuspend sin romper HCI (hallazgo 5.5).
4. **Ausencia de telemetría RPMh en el arranque limpio:** `qcom_stats` no está cargado. Debe cargarse de forma reversible antes de pruebas, sin confundir APSS RPMh con system suspend.

## Riesgos pendientes de validar

- Callbacks suspend/resume de DRM/MSM, KGSL, touch, WLAN/WPSS, Orne Bluetooth y UCSI/DWC3.
- Votos interconnect/DCVS y dependencias `fw_devlink.strict=1`.
- ADSP y CDSP están offline; WPSS está running. No deben cambiarse solo para forzar suspend.
- `disk` está anunciado por configuración genérica, pero no se considera usable ni se probará.

## Decisión

Se detiene esta rama hasta revisar el comportamiento de `dwc3_core_prepare`/UCSI o obtener excepción de preparación sin forzar controladores. No se avanza a s2idle/deep. La rama 5.8 awake-idle es independiente.
