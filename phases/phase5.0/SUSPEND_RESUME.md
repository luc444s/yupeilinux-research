# Phase 5.7 — Suspend/resume

## Estado

**Auditoría inicial completada; ciclos suspend/resume bloqueados por seguridad.** No se ha escrito en `/sys/power/state`.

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
- No hay RTC registrado en `/sys/class/rtc`; por tanto no existe `wakealarm` utilizable.
- USB y UART son wakeup sources activas. No deben considerarse una recuperación autónoma garantizada.

El script `scripts/phase57_suspend_cycle.sh` falla de forma segura si no existe RTC, si no se arma explícitamente o si se solicita un modo no permitido. En el estado actual debe terminar con código 3 y no suspender.

## Matriz provisional

| Modalidad | Anunciada | Probada | Resultado |
|---|---:|---:|---|
| freeze | Sí | No | Bloqueada: sin wakealarm independiente |
| s2idle (`mem`) | Sí | No | Bloqueada: sin wakealarm independiente |
| deep (`mem`) | Sí, seleccionada | No | No asumir funcionalidad; requiere prueba progresiva |
| disk/hibernation | Sí | No | Fuera del alcance inicial y no segura en rootfs RAM/NBD |

## Próximo criterio de avance

Antes del primer ciclo de 5 s debe existir al menos una ruta autónoma verificada (RTC u otro wake IRQ probado), además del reinicio físico/bootloader. Después se ejecutará `freeze` antes de `mem`, conservando pstore y validando display, GPU, Wayland, entrada, radios, audio, sensores, USB, batería, systemd y filesystem.
