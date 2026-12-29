# Fase 9.1 — Restaurar control de brillo GNOME (`gsd-power`)

## Síntoma

La tablet no respondía al control de brillo de GNOME (deslizador/teclas). El
backlight de hardware estaba bien (`/sys/class/backlight/panel0-backlight`),
pero el daemon de energía de GNOME no estaba ejecutándose.

## Causa raíz

- `/usr/local/bin/yupei-gnome-shell` lanzaba en la sesión mínima solo:
  `gnome-shell`, `yupei-session-manager.js`, `gsd-media-keys` y `gsd-rfkill`.
- **No lanzaba `/usr/libexec/gsd-power`**, que provee el servicio D-Bus
  `org.gnome.SettingsDaemon.Power` (interfaz
  `org.gnome.SettingsDaemon.Power.Screen`, propiedad `Brightness`) usado por
  GNOME Shell para el brillo de pantalla.
- No existe `.service` D-Bus activable para `gsd-power` en esta imagen; su
  unidad systemd de usuario tiene `RefuseManualStart=true` y depende de
  `gnome-session-initialized.target`, que la sesión mínima no usa.
- Al probar `gsd-power` fuera de la sesión (`session/auto` no resolvía por
  cgroup) fallaba con `No logind found` y recurría a
  `pkexec /usr/libexec/gsd-backlight-helper`; `pkexec` no está instalado.
- Al lanzarlo dentro del cgroup de la sesión (`session-4.scope`), logind sí
  resuelve `session/auto`, no hay errores y `Brightness` controla el hardware
  directamente.

## Corrección aplicada

En la sesión de `/usr/local/bin/yupei-gnome-shell` se añadió un bucle que
mantiene `gsd-power` vivo dentro de la misma sesión/cgroup:

```sh
# Native screen brightness / power daemon (org.gnome.SettingsDaemon.Power).
# Runs inside this session cgroup so logind resolves session/auto.
( while true; do
      pgrep -x gsd-power >/dev/null 2>&1 || /usr/libexec/gsd-power
      sleep 2
  done ) &
```

Archivos:

- Nuevo: `/usr/local/bin/yupei-gnome-shell` (SHA-256
  `57e43df75309d9e996c461be03d2d8f4950d0b1bb7c4bbb18ef061349d5c3205`).
- Backup original: `/usr/local/bin/yupei-gnome-shell.bak-20261221-brightness`.
- Repositorio: `phases/phase9.1/yupei-gnome-shell` y `.orig`.

## Verificación en vivo

- `gsd-power` ejecutándose dentro de `user.slice/user-0.slice/session-4.scope`.
- D-Bus de sesión: `org.gnome.SettingsDaemon.Power` presente;
  `org.gnome.SettingsDaemon.Power.Screen.Brightness` reporta `7` inicialmente.
- Propiedad `Brightness` fijada a `10` → sysfs
  `/sys/class/backlight/panel0-backlight/brightness` cambió de `307` a `446`.
- Restaurado brillo a `307` (valor original).
- `gsd-power` ya no muestra avisos de `No logind found` ni de `pkexec`.
- `actual_brightness=0` es el comportamiento normal de este driver (siempre 0);
  el valor efectivo es `brightness`.

## Notas

- El proceso `gsd-power` de la sesión actual se inició manualmente dentro de
  `session-4.scope` para aplicar la corrección sin reiniciar GNOME. En el
  próximo inicio de sesión/arranque, el script actualizado lo lanzará solo.
- No se tocó `yupei-zramd` (sigue enabled+active) ni ningún regulador/DRM.
