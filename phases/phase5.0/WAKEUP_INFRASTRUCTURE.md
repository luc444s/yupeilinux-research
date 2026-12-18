# Phase 5.7.1 — Wakeup infrastructure recovery

## HyperOS stock (read-only salvo prueba temporal de alarma)

Capturas: `evidence/phase5.7.1_hyperos_wakeup_audit.txt` y `phase5.7.1_hyperos_rtc_awake_test.txt`.

- `/dev/rtc0` y `/sys/class/rtc/rtc0` existen.
- Driver: módulo `rtc_pm8xxx` (`rtc-pm8xxx.ko`).
- Dispositivo: PMK8550 SPMI, nodo `rtc@6100`.
- IRQ 77: `pm8xxx_rtc_alarm`, dominio `pmic_arb`.
- `device/power/wakeup=enabled`; `wakealarm` es escribible por root.
- Prueba despierta `+5 s`: IRQ 0→1, alarma disparada y limpiada correctamente.
- PDC (`b220000.interrupt-controller`) y AOSS (`c300000.power-controller`) están enlazados a sus drivers.
- Android usa `android.system.suspend-service`; PowerManager reportó autosuspend habilitado. AlarmManager mantenía alarmas `ELAPSED_WAKEUP` y una próxima alarma kernel wakeup.

## Comparación con YupeiLinux v22

- El DT activo contiene el mismo PMK8550 `rtc@6100`.
- El vendor boot contiene `/lib/modules/rtc-pm8xxx.ko`; durante el initramfs se observó cargado, con `rtc0`, `/dev/rtc0` y la misma ruta SPMI.
- El archivo también está preservado como `/opt/yupei/mods/vendor_boot/rtc-pm8xxx.ko` en el rootfs v22.
- Kernel/configuración y KMI no son el bloqueo: `CONFIG_RTC_CLASS`, HCTOSYS/SYSTOHC y las interfaces RTC están habilitadas; el driver es módulo stock.
- La auditoría original fue defectuosa: `find /sys/class/rtc -type f` no seguía el symlink `rtc0`. Se corrigió a `find -L`.
- Debe repetirse la prueba despierta después de completar el rootfs. Un arranque temporal llegó a GNOME, pero el servicio remoto no quedó disponible; no se suspendió el equipo.

## Archpad

Revisión local: `/tmp/opencode/archpad`, commit `623f982`. Su fragmento y documentación no aportan implementación RTC, alarma ni suspend específica; dependen del kernel/DT/vendor boot de yupei. Es referencia útil para el mecanismo de `fastboot boot` y bring-up, pero no constituye evidencia independiente de suspend funcional.

## Estado

La infraestructura RTC existe y funciona en HyperOS. Suspend de YupeiLinux **no está validado**. Próximo paso seguro: comprobar RTC/alarm IRQ en v22 ya estable, luego `freeze` 5 s con RTC y botón físico como recuperación secundaria.
