# FASE 6.0.2/6.0.3 — Botones físicos (Yupei / Xiaomi Pad 8)

## Estado

- **Auditoría completada** sobre Debian 13 ARM64 nativo (perfil 5.8, kernel `6.6.118-4k #20`).
- **Integración validada físicamente en runtime:** volumen arriba/abajo con OSD nativo de GNOME y PipeWire; pulsación corta del botón de encendido apaga/enciende la pantalla; pulsación larga abre el diálogo de apagado de GNOME.
- **Pendiente:** llevar la integración al perfil persistente `phase6.0-hardware-audio-v1` y repetir la validación física tras los dos reinicios obligatorios. No se declara persistencia hasta verificar el perfil arrancado.

## Evidencia de auditoría

Directorio: `evidence/phase6.0_audit_20261218/` (con `SHA256SUMS`).

| Dispositivo | Nodo | Código | Fuente |
|---|---|---|---|
| Volumen arriba | `/dev/input/event9` (`gpio-keys`) | `KEY_VOLUMEUP` (115) | DT `/soc/gpio_key/vol_up`, `linux,code = 0x73` |
| Volumen abajo | `/dev/input/event14` (`pmic_resin`) | `KEY_VOLUMEDOWN` (114) | DT `/soc/qcom,spmi@c42d000/qcom,pmk8550@0/pon_hlos@1300/resin`, `compatible = qcom,pmk8350-resin`, `linux,code = 0x72` |
| Encendido | `/dev/input/event13` (`pmic_pwrkey`) | `KEY_POWER` (116) | DT `pon_hlos@1300/pwrkey`, `compatible = qcom,pmk8350-pwrkey`, `linux,code = 0x74` |
| Tapa magnética (auditada, fuera de alcance) | `/dev/input/event12` (`xiaomi-hall`) | `SW_LID`, `SW_TABLET_MODE` | DT `/soc/xiaomi_hall` |

Hallazgos clave:

- `gpio-keys` ya estaba operativo desde el arranque (solo `KEY_VOLUMEUP`), con handler `event9`.
- En el baseline **faltaba cargar `qcom-pon.ko`**. Sin él, el nodo `pon_hlos@1300` (`compatible = qcom,pm8998-pon`) no tenía driver y no se creaban los hijos de plataforma `pwrkey`/`resin`.
- `pm8941-pwrkey.ko` ya se carga temprano y soporta `qcom,pmk8350-pwrkey`/`qcom,pmk8350-resin`; al cargar `qcom-pon` en runtime aparecieron `pmic_pwrkey` (`event13`, `KEY_POWER`), `pmic_resin` (`event14`, `KEY_VOLUMEDOWN`) y los nodos `bark` (`event15`/`event16`, no usados).
- `xiaomi_hall.ko` existe y carga limpiamente en runtime, exponiendo `event12` (`SW_LID`/`SW_TABLET_MODE`). La tapa no forma parte de los requisitos de botones de esta fase y no se persiste en el perfil.
- Permisos: `yupei` pertenece a `input`; los nodos de entrada tienen `root:input 0660`. El perfil `yupei-devnode` crea los nodos de entrada y se amplió para los nodos de audio.
- **Evidencia física cruda** (`15_physical_button_raw_events.txt`): una sesión de `evtest` en todos los `event*` registró eventos únicamente en `event9`, `event13` y `event14`; no hubo eventos duplicados desde otro dispositivo. La sesión inicial mostró varias parejas press/release (pulsaciones repetidas del usuario) y una pulsación de encendido de ~2,77 s.
- El baseline tiene `logind` configurado con `HandlePowerKey=ignore`, `HandlePowerKeyLongPress=ignore` y `HandleLidSwitch=ignore` (`/etc/systemd/logind.conf.d/yupei.conf`), y la sesión GNOME standalone no ejecuta `gnome-session`/`gsd-power`. No existe `org.gnome.SessionManager`; GNOME Shell emite warnings al iniciar y `gsd-media-keys` no puede registrar su cliente.

## Integración implementada (runtime validado; perfil pendiente)

### Volumen (nativo)

- `gsd-media-keys` se arranca dentro de la misma sesión D-Bus privada de `gnome-shell` (en `/usr/local/bin/yupei-gnome-shell`), con `PULSE_SERVER=unix:/run/user/$(id -u)/pulse/native` para conectar con PipeWire-Pulse del usuario.
- Un `org.gnome.SessionManager` mínimo (`/usr/lib/yupei/yupei-session-manager.js`) implementa `RegisterClient`/`UnregisterClient`, `CanShutdown`, `CanReboot`, `CanSuspend=0` y el diálogo `EndSessionDialog` de GNOME Shell. También proporciona el menú de apagado que GNOME Shell necesita sin `gnome-session`.
- Las teclas `KEY_VOLUMEUP`/`KEY_VOLUMEDOWN` las procesa `gsd-media-keys` mediante libinput/Mutter y el volumen del sistema lo controla PipeWire; no hay daemon propio de volumen.
- Prueba física: el usuario confirmó que apareció el OSD nativo de GNOME al pulsar volumen arriba y abajo.

### Encendido (daemon mínimo, sin suspensión)

- `yupei-powerkey.c` (estático, `/usr/local/bin/yupei-powerkey`) lee **solo** el dispositivo `pmic_pwrkey`.
- Pulsación corta (< 700 ms): ejecuta `/usr/lib/yupei/power-short on|off`; el argumento es el estado DPMS previo de `card0-DSI-1`. El script usa `org.gnome.Mutter.DisplayConfig.PowerSaveMode` (`3` = apagar, `0` = encender) a través del bus privado de GNOME Shell. **No escribe `/sys/power/state`, no pide suspensión y no toca el PMIC.**
- Pulsación larga (>= 700 ms): ejecuta `/usr/lib/yupei/power-long`, que enciende la pantalla y llama `org.gnome.SessionManager.Shutdown`; el session manager abre el diálogo de apagado de GNOME. El usuario lo cerró con Cancelar/Escape en la prueba runtime.
- `logind` sigue ignorando poder/tapa para evitar apagados o suspensión accidentales.
- Prueba física runtime (`16_runtime_button_functional_test.txt`): el usuario confirmó apagado/encendido con pulsación corta y aparición del diálogo con pulsación larga. El log del daemon registró las acciones cortas `power-short on` y `power-short off`; la validación final del perfil guardará el journal del servicio y repetirá la pulsación larga para dejar evidencia directa de `power-long`.

## Pendiente al cerrar la integración

- Añadir al perfil `phase6.0-hardware-audio-v1`:
  - `yupei-powerkey.service` (carga `qcom-pon` en `ExecStartPre`, arranca el daemon, `Before=yupei-gnome-shell.service`).
  - Assets de `yupei-gnome-shell`, `screen-power`, `power-short`, `power-long`, `yupei-session-manager.js` y binario estático `yupei-powerkey`.
- Verificar en dos reinicios: eventos `event9/13/14` presentes antes de GNOME, OSD de volumen, `PowerSaveMode` y diálogo de apagado; sin unidades fallidas y sin suspensión.
- Mantener `xiaomi-hall`/tapa fuera del perfil salvo petición posterior.
