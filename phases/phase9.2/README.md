# Fase 9.2 — Respetar el tiempo de apagado de pantalla de GNOME (5 min)

## Síntoma

GNOME Settings tenía `org.gnome.desktop.session idle-delay = 300` (5 min), pero
la pantalla no se apagaba automáticamente a los 5 min y por tanto
`yupei-auto-suspend` no llegaba a suspender por inactividad.

## Causa raíz

En esta Debian mínima no está instalado `gnome-session` ni GDM:

- `gnome-shell` solo crea su `ScreenShield` si `LoginManager.canLock()` es
  verdadero; esa función consulta `org.gnome.DisplayManager` en el bus del
  sistema y, al no existir GDM, devuelve `false`.
- Sin `ScreenShield` no se exporta `org.gnome.ScreenSaver` real ni
  `org.gnome.Shell.ScreenShield`; el servicio D-Bus `org.gnome.ScreenSaver` que
  se activa es un segundo `gjs` que falla al buscar ScreenShield.
- `gsd-power` solo apaga la pantalla cuando recibe
  `org.gnome.ScreenSaver.ActiveChanged(true)`; no tiene un temporizador propio
  de `idle-delay` activo si el screensaver nunca se activa.
- El `yupei-session-manager.js` mínimo no exportaba
  `org.gnome.SessionManager.Presence` ni emitía estado IDLE.

Resultado: `idle-delay` se guardaba en GSettings pero nada lo aplicaba.

## Corrección aplicada

Archivo: `/usr/lib/yupei/yupei-session-manager.js` (SHA-256 actual
`4af7061796ab3a99719b276f7567a894786ebdeacd9a37d614fef4f91a565f8c`; backup del
original en `/usr/lib/yupei/yupei-session-manager.js.bak-20261221-idle`).

El session manager ahora:

1. Exporta `org.gnome.SessionManager.Presence` en
   `/org/gnome/SessionManager/Presence` con propiedad `status`, métodos
   `GetStatus`/`SetStatus` y señal `StatusChanged`.
2. Lee `org.gnome.desktop.session idle-delay` en cada tick de 1 s (barato,
   sin procesos externos) y consulta `org.gnome.Mutter.IdleMonitor.GetIdletime`.
3. Al alcanzar `idle-delay` (300 s configurados en GNOME Settings):
   - pasa Presence a IDLE (3);
   - llama `org.gnome.Mutter.DisplayConfig.PowerSaveMode = 3` (apaga el panel;
     `dpms` pasa a `Off`).
4. Mientras el panel está apagado por inactividad **ignora todos los toques,
   lápiz y movimiento del touchscreen**: no llama a `PowerSaveMode=0` ni
   cambia Presence. Un toque en la pantalla apagada NO la enciende.
5. `gsd-power` también tiene su propio monitor de inactividad y, al detectar
   actividad, llama `backlight_enable()` → `PowerSaveMode=0`, lo que
   encendía la pantalla aunque el session manager ignorara el toque. Por eso,
   al apagar por inactividad se congela `gsd-power` con `SIGSTOP`
   (`pkill -STOP -x gsd-power`). Mientras está congelado no puede reaccionar a
   toques ni despertar el panel.
6. Solo un despertar explícito externo (botón de encendido vía
   `yupei-powerkey` → `/usr/lib/yupei/power-short`, o apertura de tapa vía
   `yupei-lid-screen`) pone `dpms=On`; el session manager lo detecta, pasa
   Presence a AVAILABLE, reanuda `gsd-power` con `SIGCONT` y reinicia su
   ventana de vigilancia (`ignoreUntilMs = now + idle-delay`).

El flujo existente sigue funcionando: `yupei-auto-suspend` ve `dpms=Off`,
espera su debounce de 10 s y entra en `s2idle`; `yupei-radio-sleep` y el hook
de `yupei-zramd` gestionan la suspensión. Al despertar, la primera interacción
del usuario despierta el panel.

## Evidencia de prueba

Prueba controlada con `idle-delay=6` temporal y `yupei-auto-suspend` detenido
para no suspender durante la prueba:

- Sesión actual `session-7.scope`; `org.gnome.SettingsDaemon.Power` activo;
  `Presence` responde `status=0` inicialmente.
- `yupei-session-manager: presence status 3`
- `yupei-session-manager: idle 25s >= 6s; blanking panel`
- `dpms=Off` (el panel se apagó)
- Simulación de actividad/toque mientras está apagado: `dpms` permanece
  `Off`, Presence permanece en 3 y no se enciende.
- Despertar externo simulado con `/usr/lib/yupei/power-short off` (la misma
  ruta que usa el botón de encendido):
  - `yupei-session-manager: presence status 0`
  - `yupei-session-manager: panel unblanked externally; idle watch restarted`
  - `dpms=On`, `PowerSaveMode=0`, Presence 0.
- Prueba de toques reales: al tocar la pantalla apagada debe permanecer
  apagada; el botón de encendido la enciende.
- Prueba final con `idle-delay=6`: al apagar, `gsd-power` quedó en estado
  `T` (stopped), `dpms=Off`, Presence 3 durante 5 s sin cambios; al simular el
  botón de encendido con `power-short off`, `gsd-power` volvió a `S` (running),
  `dpms=On`, Presence 0.
- Restaurado `idle-delay=60` (ajuste actual de 1 min del usuario),
  `yupei-auto-suspend.service=active`,
  `yupei-zramd.service=active`, `yupei-gnome-shell.service=active`.
- Se terminó la sesión antigua residual `session-4.scope` (procesos huérfanos
  del reinicio del session manager) con `systemctl stop session-4.scope`;
  `loginctl list-sessions` queda solo con las sesiones manager normales
  (2, 3) y la sesión de escritorio actual (7).

Scripts reproducibles: `phases/phase9.2/yupei-session-manager.js` y
`phases/phase9.2/install-session-manager.sh`.

Nota: aplicar el cambio reinició la sesión GNOME mínima; la sesión antigua
quedó en `closing` con procesos huérfanos y fue terminada explícitamente. No se
modificó `yupei-zramd` ni el brillo final (restaurado a 307).
