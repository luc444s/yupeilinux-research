# Phase 5.7 — Suspend/resume

## Estado

**La suspensión completa del sistema NO está validada.** Solo existen sondas preliminares de 5 s (`freeze`, `s2idle` vía `mem` y `deep`) que completaron con RTC y UCSI/ADSP activos (`suspend_stats.success=3`), pero `deep` deja dos `WARNING` de `mi_power`/timekeeping sin resolver. No hay pruebas largas, repetidas, de soak/stabilidad ni ciclos de suspensión/resume; estos resultados no son una validación de suspensión completa ni de producción.

Evidencia principal: `evidence/phase5.7_freeze5_success_ucsi/`, `evidence/phase5.7_s2idle5_success_ucsi/` y `evidence/phase5.7_deep5_success_ucsi/`; resúmenes en `evidence/phase5.7.2_yupeilinux_freeze5_success_ucsi.txt`, `evidence/phase5.7.3_yupeilinux_s2idle5_success_ucsi.txt` y `evidence/phase5.7.4_yupeilinux_deep5_success_warn_ucsi.txt`. Captura inicial: `evidence/phase5.7_suspend_audit_initial.txt`.

## Capacidades anunciadas

- `/sys/power/state`: `freeze mem disk`.
- `/sys/power/mem_sleep`: `s2idle [deep]`; `deep` es el valor seleccionado.
- Kernel: `CONFIG_SUSPEND=y`, `CONFIG_SUSPEND_FREEZER=y`, `CONFIG_PM_SLEEP=y`, PSCI 1.1 en modo OSI.
- Las interfaces anuncian modalidades, pero esto **no demuestra** que `deep` complete suspend/resume en este hardware.
- El intento exitoso de `freeze` aparece en dmesg como `PM: suspend entry (s2idle)`, coherente con el camino s2idle/freeze del kernel.

## Recuperación

- `ramoops` está activo: 4 MiB en `0xa3500000`, montado mediante pstore.
- La imagen estable y el rootfs v22 archivado permanecen sin cambios.
- La afirmación inicial «no hay RTC» era un falso negativo: `find` no seguía el symlink de clase. HyperOS y el initramfs de v22 registran `rtc0` mediante `rtc-pm8xxx` sobre PMK8550 `rtc@6100`; el módulo está en el vendor boot de v22.
- Validado en v22 con systemd running y 0 unidades fallidas: `rtc0`, `rtc_pm8xxx`, wakeup enabled, reloj avanzando y cinco alarmas relativas de 5 s con IRQ `pm8xxx_rtc_alarm` 0→5.

## Bloqueo DWC3 y resolución

- El primer `freeze` 5 s con USB fuera y UDC desvinculado de forma reversible devolvió `-EBUSY` en `device_prepare` desde `dwc3_core_prepare`: `a600000.dwc3`, `last_failed_step=prepare`, `last_failed_errno=-16`, `success=0`, `failed_prepare=4`, sin tiempo suspendido. Evidencia: `evidence/phase5.7_freeze5_blocker.txt` y `phase5.7_freeze5_first/`.
- En un arranque limpio de v22 ADSP está offline (`adsp.mdt` no enlazado) y UCSI no expone `/sys/class/typec` ni `power_supply`. El init fuerza `mode=peripheral` y `role=device`, lo que deja `vbus_active=true`; el desenchufe físico no se propaga al DRD, el UDC permanece `configured/carrier=1` y el script aborta con `UNPLUG_TIMEOUT` sin intentar suspend. Evidencia: `evidence/phase5.7_freeze5_no_ucsi_unplug_timeout.txt`.
- Tras ejecutar `scripts/bootstrap_telemetry.sh` (solo en runtime), ADSP pasa a `running` y aparecen `typec/port0`, `port0-partner` y `ucsi-source-psy-... online=1` con `data_role=[device]`/`power_role=[sink]`.
- Con UCSI operativo, `scripts/phase57_autonomous_cycle.sh` (`ARM=1 MODE=freeze DURATION=5 WAIT_UNPLUG=600`) detectó el desenchufe físico a los 18 s: `udc=a600000.dwc3 state=not attached carrier=0 dwc3_pm=suspended/auto/0 ssusb_pm=suspended/auto/0`.
- Con `dwc3` y `ssusb` en runtime suspended, `freeze` de 5 s retornó `suspend_rc=0`; alarma relativa `+5 s` armada (`armed=21765024`, `rtc_before=21765019`, `rtc_after=21765025`, `elapsed=6 s`); despertó por IRQ 36 `pm8xxx_rtc_alarm`; `suspend for 5787 ms`, AP total resume 24 ms.
- `suspend_stats`: `success=1`, `fail=0`, `failed_prepare=0`, `last_failed_dev` vacío. Post-resume: `systemd=running`, 0 unidades fallidas, USB enumerado (`UDC=a600000.dwc3`, `state=configured`, `carrier=1`), `typec port0 data_role=[device]`, ADSP `running`, battery legible.
- `wakeup_count` limitado a 5 s sigue expirando (`rc=124`) con wakeups activas, pero no impidió los ciclos `freeze`/`s2idle` exitosos. No se escribió `power/control` ni se forzó runtime PM ni se desvinculó el UDC a ciegas.
- **`s2idle` vía `mem` (5 s):** con el mismo resguardo (ADSP/UCSI, desenchufe físico detectado a los 46 s, `dwc3`/`ssusb` en `suspended`), el script seleccionó `s2idle` en `mem_sleep` y escribió `mem` en `/sys/power/state`. Retornó `suspend_rc=0`; alarma `+5 s` (`armed=21765187`, `rtc_before=21765182`, `rtc_after=21765188`, `elapsed=6 s`), despertar por IRQ 36 `pm8xxx_rtc_alarm`, `suspend for 5456 ms`, AP total resume 32 ms. `suspend_stats`: `success=2`, `fail=0`, `failed_prepare=0`, `last_failed_dev` vacío. Post-resume: `systemd=running`, 0 unidades fallidas, USB enumerado, `typec` `data_role=[device]`, ADSP `running`, battery legible. `mem_sleep` quedó en `[s2idle] deep` (cambio runtime de la prueba).
- **`deep` (5 s):** con autorización explícita del usuario por riesgo de cuelgue, ADSP/UCSI activos, desenchufe físico detectado a los 10 s y `dwc3`/`ssusb` en `suspended`, se seleccionó `deep` en `mem_sleep` y `mem` en `/sys/power/state`. Retornó `suspend_rc=0`; `PM: suspend entry (deep)`, CPU1–CPU7 apagados con `psci: CPUx killed`, alarma `+5 s` (`armed=21765306`, `rtc_before=21765301`, `rtc_after=21765307`, `elapsed=6 s`), despertar por IRQ 36 `pm8xxx_rtc_alarm`, `suspend for 5245 ms`, AP total resume 35 ms, `Restarting tasks ... done.`, `PM: suspend exit`. `suspend_stats`: `success=3`, `fail=0`, `failed_prepare=0`, `last_failed_dev` vacío. Post-resume: `systemd=running`, 0 unidades fallidas, USB enumerado, `typec` `data_role=[device]`, ADSP `running`, battery 3856/949000/52/330.
- **Salvedad `deep`:** durante la entrada y salida de `deep` aparecen dos `WARNING: CPU: 0 PID: 16744 at kernel/time/timekeeping.c:821 ktime_get_real_ts64+0x124/0x134` con `lr : power_debug_suspend_trace_probe+0x84/0x1cc [mi_power]`, llamados desde `trace_suspend_resume`/`suspend_devices_and_enter`. No hubo panic ni cuelgue, pero el warning debe investigarse antes de considerar `deep` limpio. `mem_sleep` queda en `s2idle [deep]`.

## Matriz provisional

| Modalidad | Anunciada | Probada | Resultado |
|---|---:|---:|---|
| freeze | Sí | Sí (5 s) | **OK** con ADSP/UCSI activos, desenchufe físico y wake RTC; dmesg lo registra como `s2idle` |
| s2idle (`mem`) | Sí | Sí (5 s) | **OK** con ADSP/UCSI activos, desenchufe físico y wake RTC; `success=2` |
| deep (`mem`) | Sí, seleccionada | Sí (5 s) | **Completa con salvedad**: despierta por RTC, `success=3`, pero emite dos WARNING de `ktime_get_real_ts64` desde `mi_power` |
| disk/hibernation | Sí | No | Fuera del alcance inicial y no segura en rootfs RAM/NBD |

## Próximo criterio de avance

Las pruebas guardadas de 5 s son **sondas preliminares**, no una validación de suspensión completa: `freeze`, `s2idle` y `deep` despertaron por RTC en pruebas puntuales, pero `deep` tiene los dos `WARNING` de `mi_power`/timekeeping pendientes de análisis y no hubo duración mayor, repetición, soak ni ciclos. No se declarará suspensión completa validada hasta resolver esos warnings, investigar los callbacks/riesgos listados y ejecutar un plan de estabilidad explícito (sin repetir pruebas `deep` automáticamente). El bootstrap ADSP/UCSI es runtime y no está integrado en el rootfs v22 inmutable; el perfil persistente 5.8 de `qcom_lpm` solo persiste `qcom_lpm` + `sleep_disabled=0` y tampoco valida suspensión del sistema.
