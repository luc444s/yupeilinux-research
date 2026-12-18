# Phase 5.8 — Integración qcom_lpm

## Estado

**A/B/C medidos con `qcom_lpm`; D descartado por el usuario y no medido. Perfil persistente v1 creado y verificado en dos arranques; v22 y la imagen de boot siguen intactas.** La suspensión completa del sistema **no está validada** por estas pruebas.

## Preparación realizada

- Script `scripts/phase58_lpm_physical_abcd.sh`: escenarios A–D (seleccionables con `SCENARIOS`), cinco ejecuciones de 300 s con intervalo 10 s, settle 120 s.
- Destino persistente durante la sesión: `/var/tmp/phase58_lpm_*` (RAM rootfs; recuperar por Telnet antes de reiniciar).
- Carga reversible de `qcom_stats` y `qcom_lpm`; exige `sleep_disabled=0`, `prediction_disabled=0`, governor `qcom-cpu-lpm` y USB físicamente desconectado (UDC `not attached`, carrier 0, `dwc3`/`ssusb` en `suspended`).
- Preflight exige ADSP `running`, UCSI `online=1`, Wi‑Fi asociado y, para C/D, HID conectado.
- Rollback: `sleep_disabled=1`, governor `menu`, restaurar radios/display; reinicio limpio para descargar `qcom_lpm`.

## Perfil persistente y verificación de reinicio

**Artefacto experimental separado (no es v22):** `/mnt/no-tocar/yupei-archive-20261217/phase5.0/phase5.8-qcom-lpm-persist-v1/rootfs-phase5.8-qcom-lpm-persist-v1.tar.gz`

- SHA256: `01e946f9b47925672bab0f5db7131a7f9a0c187e6e4d0fed546db72b08f05556`; tamaño: 581 575 067 bytes. Construido añadiendo archivos al flujo tar de v22 y recomprimiendo; el archivo base y la imagen de boot no se modificaron.
- Integridad preservada: `rootfs-v22.tar.gz` SHA256 `d25ce048fabc5add1683650c9d7e1ef95d765a85f840a448aeb1011f092ccf3a`; `boot-p30-ram4.img` SHA256 `d9c216f28b9affa8f7703627601be2ce14ffa4830b0bedf381d3b863742da4bc`. Verificado con sus `SHA256SUMS`.
- Scripts: `scripts/phase58_build_persist_profile.sh` (construcción reproducible) y `scripts/phase58_verify_persist_state.sh` (verificación remota de solo lectura).
- Archivos añadidos al perfil:
  - `/etc/yupei-profile`: marcador `profile=phase5.8-qcom-lpm-persist-v1` y SHA de v22.
  - `/usr/local/sbin/yupei-qcom-lpm-enable.sh`: ejecuta `/usr/local/sbin/yupei-modload.sh qcom_lpm`, escribe `0` en `sleep_disabled`, asegura `current_governor=qcom-cpu-lpm` y verifica `sleep_disabled=0`, `prediction_disabled=0`.
  - `/etc/systemd/system/yupei-qcom-lpm.service`: `Type=oneshot`, `RemainAfterExit=yes`, ordenado `After`/`Wants=yupei-vendor-modules.service` y habilitado en `multi-user.target.wants`.
- No se persiste `qcom_stats` (solo telemetría RPMh usada en las corridas); `qcom_lpm` sigue sin `module_exit`, así que el rollback limpio requiere reinicio.
- El servidor HTTP del host sirve este perfil como `/tmp/opencode/phase4/http/rootfs.tar.gz` (mismo SHA256 `01e946f9…`); el initramfs lo descarga a RAM en cada arranque.

### Verificación en dos arranques

Secuencia por arranque: `sync; reboot -f` desde la sesión → Android stock → `adb reboot bootloader` → `fastboot boot boot-p30-ram4.img` (no destructivo, slot `b` sin tocar) → initramfs descarga el perfil servido por HTTP → systemd ejecuta `yupei-qcom-lpm.service`.

| Arranque | `boot_id` | Perfil / servicio | `qcom_lpm` | `sleep_disabled` | `prediction_disabled` | Governor CPUIdle | systemd / fallidas |
|---|---|---|---|---|---|---|---|
| 1 | `92748854-23bc-4b89-b253-2c846c3faccf` | `phase5.8-qcom-lpm-persist-v1` / enabled+active | cargado `[permanent]` | **0** | 0 | `qcom-cpu-lpm` (`psci_idle`) | `running` / 0 |
| 2 | `7a3081b2-dc74-4043-a25f-cb7a50f61d2d` | `phase5.8-qcom-lpm-persist-v1` / enabled+active | cargado `[permanent]` | **0** | 0 | `qcom-cpu-lpm` (`psci_idle`) | `running` / 0 |

En ambos arranques: `cluster-pd/D{0,1,2}/disable=0`, pantalla encendida (`bl_power=0`, `drm active=1`), `graphical`/`multi-user` activos, Bluetooth HCI presente y Wi‑Fi en `down/link=0` (estado por defecto del arranque limpio, no se forzó). El segundo arranque parte del mismo artefacto y reconstruye el estado solo: **la carga de `qcom_lpm` y `sleep_disabled=0` sobreviven al reinicio**.

Evidencia cruda y metadatos: `evidence/phase5.8_persist_20261218T234000Z/` (`boot1_state.txt`, `boot2_state.txt`, `PROFILE_METADATA.json`, `ARTIFACT_STAT.txt`, `reboot_verification.txt`, `SHA256SUMS`).

**Límite explícito:** esto valida únicamente persistencia de carga de `qcom_lpm` + `sleep_disabled=0` a través de reinicios. **No valida la suspensión completa** (`freeze`/`mem`/`deep`), ni estabilidad de larga duración, ni reemplaza Fase 5.8.3. Las únicas pruebas de suspensión son sondas preliminares de 5 s de Fase 5.7, con el `WARNING` de `deep` (`mi_power`/timekeeping) aún sin resolver; ver `SUSPEND_RESUME.md`.

## Mediciones válidas (2026-04-13, USB físicamente desconectado)

Condiciones comunes en las cinco corridas de cada escenario: pantalla DPMS Off (`bl_power=4`, `drm active=0`), USB `state=not attached`, `external_power=False` en los 30/30 intervalos por corrida, temperatura/voltaje capturados, governor `performance`, `qcom_lpm` `sleep_disabled=0`, `prediction_disabled=0`. Sin carga de batería.

| Escenario | Condiciones | Potencia media ± DE (mW) | Mediana (mW) | IC 95 % (mW) | APSS RPMh | WPSS RPMh | ADSP RPMh | IRQ/s |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| **A** | Wi‑Fi OFF, BT OFF | **377.8 ± 8.4** | 378.7 | 367.4–388.2 | ~85.8 % | ~100 % | ~100 % | 52.6 |
| **B** | Wi‑Fi asociada, BT OFF | **833.6 ± 40.6** | 845.3 | 783.2–884.1 | ~72.7 % | ~42.3 % | ~100 % | 190.3 |
| **C** | Wi‑Fi OFF, BT ON, HID conectado | **634.8 ± 5.0** | 633.8 | 628.6–641.0 | ~0.8 % | ~100 % | ~100 % | 54.1 |

Corridas individuales (mW):

- A: `384.7, 378.7, 373.7, 365.7, 386.2`
- B: `845.3, 865.5, 806.8, 873.2, 777.4`
- C: `633.8, 641.7, 629.3, 631.2, 637.8`

Evidencia cruda con `SHA256SUMS`:

- A/B: `evidence/phase5.8_lpm_ab_20260413T195022Z/` (5 JSON A, 5 JSON B, condiciones A/B, `run.log`).
- C: `evidence/phase5.8_lpm_cd_20260413T205354Z/` (5 JSON C, condiciones C, `run.log`, `conditions_D_before.txt` del intento D abortado; **sin JSON D**).

## Comparación con Fase 5.6 (sin USB)

| Escenario | v22 5.6 (mW) | 5.8 con qcom_lpm (mW) | Diferencia | Nota |
|---|---:|---:|---:|---|
| A | E_A 603.4 ± 13.8 | 377.8 ± 8.4 | **−225.6 mW (−37.4 %)** | Mejora clara; APSS duerme ~86 % |
| B | E_B 634.1 ± 18.9 | 833.6 ± 40.6 | **+199.5 mW (+31.5 %)** | Anómalo; ver abajo |
| C | E_C 666.6 ± 8.1 | 634.8 ± 5.0 | −31.8 mW (−4.8 %) | Mejora pequeña; APSS RPMh colapsa a ~0.8 % |
| D | E_D 711.5 | — | — | Descartado por el usuario; no medido |

Observaciones:

- **B es válido en condiciones pero anómalo** frente a 5.6: presenta ~190 IRQ/s (frente a ~52–54 en A/C), mucho tráfico `WLAN_CE_7`, intervalos alternantes ~350–1400 mW y WPSS durmiendo solo ~42 %. No debe presentarse como regresión limpia de `qcom_lpm` sin repetir B en una ventana Wi‑Fi más tranquila o analizar el tráfico de red.
- **C:** el enlace Bluetooth/HID con `ttyHS0` activo mantiene despierto el APSS (residencia RPMh ~0.8 %), por lo que la ganancia de `qcom_lpm` es mínima; el consumo se mantiene cerca de 5.6.
- **D descartado:** el mouse Logi M196 se desconecta si no se mueve. Un intento C/D abortó en el settle de D (21:24:49) con `mouse_connected=0`, sin aceptar datos D. Se verificó que un movimiento mínimo mantiene la pantalla en DPMS Off (`bl_power=4`, `drm active=0`), pero el usuario indicó que el consumo de D es irrelevante y se descartó; el runner D-only se detuvo antes del desenchufe y se limpió el estado. No existe medición D válida.
- El runner C/D-only mantiene Bluetooth encendido durante la espera de desenchufe para evitar que el HID tenga que reconectar tras reactivar BT; A/B usan `bt_off` como en el diseño original.

## Pendiente / siguientes pasos

- **Suspensión completa NO validada:** solo hay sondas puntuales de 5 s de Fase 5.7; `deep` tiene dos `WARNING` de `mi_power`/timekeeping sin resolver. No hay pruebas largas, repetidas, de soak ni de ciclos; el perfil persistente 5.8 no añade ni valida suspensión del sistema.
- Decidir si se repite B en una ventana Wi‑Fi tranquila para separar el efecto de red de `qcom_lpm` (la anomalía de B sigue sin explicar).
- Completar Fase 5.8.3 (estabilidad: 10 arranques, idle/carga, Wi‑Fi/BT/USB, batería, temperatura) antes de considerar este perfil como rootfs versionado de producción.
- Mantener v22 y boot image estables intactos; para volver a v22 basta arrancar el `rootfs-v22.tar.gz` archivado, o en runtime escribir `sleep_disabled=1` + governor `menu` y reiniciar (no hay `module_exit`).
