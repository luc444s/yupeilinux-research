# YupeiLinux en Android (sin PC)

## 1) Módulo Magisk (una sola vez)

1. En Magisk: **Módulos → Instalar desde almacenamiento** y elige
   `yupei-boot-magisk-v0.1.0.zip` (en `Download/YupeiLinux/`).
2. Reinicia Android.
3. En Magisk → **Superusuario**, autoriza únicamente:
   - `YupeiLinux` (`org.yupeilinux.boot`) para el mosaico Quick Settings;
   - Termux solo si vas a usar la CLI desde Termux.
   No concedas root a apps no relacionadas.

El módulo solo instala `/system/bin/yupei-boot`; no incluye `su`, no añade
servicios ni tareas en segundo plano, y no concede permisos root globales.

## 2) CLI desde Termux

Copia `yupei-boot-termux.sh` a `$PREFIX/bin/yupei-boot` y dale permisos:

```sh
mkdir -p "$PREFIX/bin"
cp /sdcard/Download/YupeiLinux/yupei-boot-termux.sh "$PREFIX/bin/yupei-boot"
chmod +x "$PREFIX/bin/yupei-boot"
```

Uso:

```sh
yupei-boot status
yupei-boot doctor
yupei-boot linux --dry-run
yupei-boot linux          # pide confirmación/root de Magisk y reinicia en Debian
yupei-boot android --dry-run
yupei-boot android        # desde Debian, vuelve a Android
yupei-boot default linux  # deja Debian como selección persistente sin reiniciar
```

También funciona sin el envoltorio:

```sh
/debug_ramdisk/su -c '/system/bin/yupei-boot linux'
```

## 3) Mosaico Quick Settings

- La app `YupeiLinux` (`org.yupeilinux.boot`) ya está instalada.
- Despliega Quick Settings → **Editar mosaicos** → arrastra **YupeiLinux**.
- Al pulsar el mosaico se abre una pantalla de confirmación; primero ejecuta
  `yupei-boot linux --dry-run` (solo lectura) y solo habilita **Reiniciar en
  Debian** si la verificación pasa. No reinicia sin confirmación.
- La primera vez Magisk pedirá autorizar root para `YupeiLinux`; concédelo solo
  a esa app.
- No usa WebView, no tiene frameworks multiplataforma ni servicios residentes.

## Nota sobre el estado actual

Magisk 31.1 está instalado pero `su` desde `adb shell` está denegado por la
política de superusuario; hay que autorizar la app/Termux desde Magisk antes de
usar el mosaico o la CLI. El módulo Magisk y el APK están listos; la instalación
del módulo y la validación de reinicio se hacen tras aprobar el plan de la
Fase 8.6.
