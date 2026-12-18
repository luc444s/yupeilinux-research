# Phase 5.7 — Suspend/resume

## Estado

**Auditoría inicial completada y corregida; ciclos suspend/resume aún no ejecutados.** No se ha escrito en `/sys/power/state`.

Captura inicial: `evidence/phase5.7_suspend_audit_initial.txt`.

## Capacidades anunciadas

- `/sys/power/state`: `freeze mem disk`.
- `/sys/power/mem_sleep`: `s2idle [deep]`; `deep` es el valor seleccionado.
- Kernel: `CONFIG_SUSPEND=y`, `CONFIG_SUSPEND_FREEZER=y`, `CONFIG_PM_SLEEP=y`, PSCI 1.1 en modo OSI.
- Las interfaces anuncian modalidades, pero esto **no demuestra** que `deep` complete suspend/resume en este hardware.
- Contadores de suspensión: cero éxitos y cero fallos; no había intentos previos.

## Recuperación

- `ramoops` está activo: 4 MiB en `0xa3500000`, montado mediante pstore.
- La imagen estable y el rootfs v22 archivado permanecen sin cambios.
- La afirmación inicial «no hay RTC» era un falso negativo: `find` no seguía el symlink de clase. HyperOS y el initramfs de v22 registran `rtc0` mediante `rtc-pm8xxx` sobre PMK8550 `rtc@6100`; el módulo está en el vendor boot de v22.
- HyperOS validó `wakealarm` despierto: una alarma `+5` incrementó la IRQ `pm8xxx_rtc_alarm` de 0 a 1 y después se limpió.
- Falta repetir esa validación después de que v22 complete el cambio al rootfs, antes de usarla como recuperación de suspend.
- USB y UART son wakeup sources activas. No deben considerarse una recuperación autónoma garantizada.

El script `scripts/phase57_suspend_cycle.sh` sigue fallando de forma segura si no existe RTC, si no se arma explícitamente o si se solicita un modo no permitido.

## Matriz provisional

| Modalidad | Anunciada | Probada | Resultado |
|---|---:|---:|---|
| freeze | Sí | No | Pendiente: validar RTC ya en rootfs v22 |
| s2idle (`mem`) | Sí | No | Pendiente después de freeze |
| deep (`mem`) | Sí, seleccionada | No | No asumir funcionalidad; requiere prueba progresiva |
| disk/hibernation | Sí | No | Fuera del alcance inicial y no segura en rootfs RAM/NBD |

## Próximo criterio de avance

Antes del primer ciclo de 5 s debe existir al menos una ruta autónoma verificada (RTC u otro wake IRQ probado), además del reinicio físico/bootloader. Después se ejecutará `freeze` antes de `mem`, conservando pstore y validando display, GPU, Wayland, entrada, radios, audio, sensores, USB, batería, systemd y filesystem.
