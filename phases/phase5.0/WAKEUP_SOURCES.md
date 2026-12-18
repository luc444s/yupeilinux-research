# Phase 5.7 — Wakeup sources

## Captura inicial

Fuente: `evidence/phase5.7_suspend_audit_initial.txt`. La tabla completa se conserva sin filtrar.

Hallazgos relevantes:

- `a600000.ssusb`: activa de forma sostenida mientras USB-NCM está conectado.
- `898000.qcom,qup_uart`: activa de forma sostenida con Bluetooth inicializado.
- WLAN expone numerosas fuentes; en la captura no estaban activas permanentemente, aunque el firmware realizaba escaneos y enviaba host-wakeup periódicamente.
- Remoteprocs: ADSP offline, CDSP offline, WPSS running.
- Los contadores de suspend estaban en cero, por lo que aún no hay una fuente de wake de resume atribuible.

## Metodología para próximas pruebas

Comparar snapshots antes y después por `event_count`, `wakeup_count`, `total_time` y `prevent_suspend_time`. Una fuente activa no se deshabilitará sin verificar su función y ruta de recuperación. USB conectado invalida además las mediciones energéticas untethered.
