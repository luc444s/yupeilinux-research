# Fase 8.8 — Integración nativa Android y Debian

## Debian (instalado y probado en modo lectura)

- Binario: `/usr/local/sbin/yupei-boot` (ARM64 glibc, SHA-256 `8e286e42…`).
- Enlace: `/usr/local/bin/yupei-boot -> ../sbin/yupei-boot`.
- Uso:
  ```bash
  yupei-boot status
  yupei-boot doctor
  yupei-boot android --dry-run
  sudo yupei-boot android          # selecciona B y reinicia (tras aprobación)
  sudo yupei-boot default android  # deja B persistente sin reiniciar
  ```
- Servicio oneshot `/etc/systemd/system/yupei-boot-mark-successful.service`
  (habilitado en `multi-user.target`, sin demonio): ejecuta
  `yupei-boot mark-boot-successful` una vez por arranque; solo actúa si el SO
  Debian está arrancado desde el slot A activo. Si Debian se arranca
  temporalmente vía `fastboot boot` con slot B activo, sale sin escribir.
- Archivos fuente de integración:
  `phases/phase8.7/integration/debian/`.
- **Integración GNOME/Polkit opcional**: no instalada/declarada todavía;
  pendiente para después de validar el backend y el primer cambio de slot real
  (no se afirma implementada).

## Android — Quick Settings nativo en Kotlin (APK compilado e instalado)

- Fuente: `phases/phase8.8/integration/android/` (`AndroidManifest.xml`,
  `YupeiTileService.kt`, `ConfirmActivity.kt`, `build-apk.sh`).
- APK compilado sin Gradle/WebView, con SDK 35/build-tools 35.0.0 y Kotlin
  2.0.21: `yupei-linux-tile.apk` (1,384,869 bytes, SHA-256
  `df099ba0c10246f38eb06314517c73e8f589c628f410fccf7f5183a30af60ed4`; firma
  v2/v3 debug con keystore persistente `debug.keystore`).
- Paquete `org.yupeilinux.boot`: `ConfirmActivity` + `YupeiTileService`
  declarada con permiso `BIND_QUICK_SETTINGS_TILE` y etiqueta **YupeiLinux**.
- Comportamiento:
  - `onClick` abre la actividad de confirmación (no reinicia directamente);
  - la actividad ejecuta primero `su -c '…/yupei-boot linux --dry-run'` y solo
    habilita «Reiniciar en Debian» si la verificación devuelve código 0;
  - al confirmar ejecuta `su -c '…/yupei-boot linux'`; no hay servicios
    propios residentes, polling, red ni WebView;
  - usa `/debug_ramdisk/su` (Magisk) o `su` del sistema solo para ese comando;
    no incluye `su` ni concede root a apps no autorizadas.
- Estado en el dispositivo (Android `OS4.0.2.0.XPZMIXM`, slot B):
  - APK instalado mediante `adb install -r` correctamente
    (`phases/phase8.8/android-apk-install.log`).
  - El mosaico debe añadirse manualmente en la edición de Quick Settings.
  - Magisk 31.1 (`magiskd`) está corriendo, pero `su` desde `adb shell`
    devuelve `Permission denied` (política de superusuario no autorizada); la
    app y Termux deben solicitar/obtener permiso de Magisk para probar el
    mosaico/CLI en Android. Hasta entonces no se declara probado el reinicio
    desde Android.
  - `init_boot_b` está modificado (Magisk) y arranca con vbmeta stock en
    bootloader desbloqueado; no se ha tocado durante Fase 8.8.

## Android — módulo Magisk y Termux (empaquetado, pendiente de instalar con root)

- Módulo: `phases/phase8.8/integration/android/yupei-boot-magisk-v0.1.0.zip`
  (194,724 bytes) con `system/bin/yupei-boot` (binario Android, SHA-256
  `17ac51b8…`), `module.prop`, `customize.sh`. **No incluye `su`, servicio,
  `service.sh`, `post-fs-data.sh` ni tareas en segundo plano.**
- El ZIP y el envoltorio Termux fueron copiados a
  `/sdcard/Download/YupeiLinux/` en la tablet (junto con README).
- Instalación pendiente (requiere Magisk con root autorizado):
  1. Abrir Magisk → Módulos → Instalar desde almacenamiento →
     `Download/YupeiLinux/yupei-boot-magisk-v0.1.0.zip`; reiniciar.
  2. Autorizar en Magisk **solo** a `org.yupeilinux.boot` y a Termux (si se
     usa), nunca a apps no relacionadas.
  3. Termux: copiar `yupei-boot-termux.sh` a `$PREFIX/bin/yupei-boot` y
     `chmod +x`; o ejecutar directamente:
     ```bash
     /debug_ramdisk/su -c '/system/bin/yupei-boot linux --dry-run'
     /debug_ramdisk/su -c '/system/bin/yupei-boot linux'
     ```
- Termux se perdió al formatear `userdata` en Fase 8.5; no estaba presente en
  el Android restaurado. El APK del mosaico no necesita Termux, pero el
  envoltorio Termux requiere que el usuario reinstale Termux y autorice root
  para ese comando.
- `yupei-boot` Android sin root solo pudo validarse con `--version`/`--help`;
  `status` no puede leer GPT sin permisos de root/SELinux (esperado).

## Pendiente tras aprobación (no ejecutado)

1. Flashear exclusivamente las 7 particiones `*_a` del plan aprobado.
2. Instalar módulo Magisk y autorizar root acotado; probar Tile y Termux.
3. Ejecutar primer B→A y A→B controlado, medir tiempos reales y registrar
   evidencias.
4. Validar 30 transiciones por dirección, arranques en frío, persistencia,
   fallback/recuperación, ausencia de procesos residentes y consumo.
5. Opcional: integrar acceso GNOME con política Polkit restringida.
