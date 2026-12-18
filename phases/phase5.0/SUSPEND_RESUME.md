# Phase 5.7 — Suspend/resume

## Estado

**`freeze` y `s2idle` vía `mem` de 5 s validados con RTC y UCSI/ADSP activos; `deep` pendiente. System suspend parcialmente validado; no se declara `deep`.**

Evidencia principal: `evidence/phase5.7_freeze5_success_ucsi/` y `evidence/phase5.7_s2idle5_success_ucsi/`, resúmenes en `evidence/phase5.7.2_yupeilinux_freeze5_success_ucsi.txt` y `evidence/phase5.7.3_yupeilinux_s2idle5_success_ucsi.txt`. Captura inicial: `evidence/phase5.7_suspend_audit_initial.txt`.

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

## Matriz provisional

| Modalidad | Anunciada | Probada | Resultado |
|---|---:|---:|---|
| freeze | Sí | Sí (5 s) | **OK** con ADSP/UCSI activos, desenchufe físico y wake RTC; dmesg lo registra como `s2idle` |
| s2idle (`mem`) | Sí | Sí (5 s) | **OK** con ADSP/UCSI activos, desenchufe físico y wake RTC; `success=2` |
| deep (`mem`) | Sí, seleccionada | No | No asumir funcionalidad; requiere prueba progresiva y validar wake RTC en `deep` |
| disk/hibernation | Sí | No | Fuera del alcance inicial y no segura en rootfs RAM/NBD |

## Próximo criterio de avance

Antes de probar `deep`, confirmar con el usuario por el riesgo de cuelgue que requeriría recuperación física; después ejecutar una prueba guardada de 5 s con ADSP/UCSI activos, desenchufe físico confirmado, ambos dispositivos DWC3/SSUSB en runtime suspended, alarma RTC armada y evidencia raw archivada. Si un intento falla, registrar `last_failed_dev/step/errno` y detenerse. El bootstrap ADSP/UCSI es runtime y no está integrado en el rootfs v22 inmutable.
