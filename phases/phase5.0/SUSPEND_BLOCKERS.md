# Phase 5.7 — Bloqueadores de suspensión

## Bloqueadores confirmados

1. **RTC pendiente de revalidar en el rootfs:** el supuesto RTC ausente fue un error del colector al no seguir `/sys/class/rtc/rtc0`. HyperOS y el initramfs v22 prueban que DT, SPMI, IRQ y `rtc-pm8xxx.ko` existen. Falta verificar persistencia tras el cambio a rootfs y alarma despierta allí.
2. **`wakeup_count` no retorna con el estado conectado actual:** una lectura limitada a 3 s expira. La causa observable son wakeup sources permanentemente activas, en especial `a600000.ssusb` y `898000.qcom,qup_uart`; el comportamiento es coherente con la espera de estabilización del framework wakeup, no con una prueba suspend fallida.
3. **USB y Bluetooth UART activos:** PowerDet reporta ambas fuentes activas durante cientos de segundos. El UART no puede pasarse a runtime autosuspend sin romper HCI (hallazgo 5.5).
4. **Ausencia de telemetría RPMh en el arranque limpio:** `qcom_stats` no está cargado. Debe cargarse de forma reversible antes de pruebas, sin confundir APSS RPMh con system suspend.

## Riesgos pendientes de validar

- Callbacks suspend/resume de DRM/MSM, KGSL, touch, WLAN/WPSS, Orne Bluetooth y UCSI/DWC3.
- Votos interconnect/DCVS y dependencias `fw_devlink.strict=1`.
- ADSP y CDSP están offline; WPSS está running. No deben cambiarse solo para forzar suspend.
- `disk` está anunciado por configuración genérica, pero no se considera usable ni se probará.

## Decisión

No se ejecuta `echo freeze|mem > /sys/power/state` hasta validar `wakealarm` dentro del rootfs v22 y asegurar una fuente secundaria. Esta parada cumple las restricciones del plan y preserva v22.
