# PHASE 8 — YUPEILINUX PERSISTENCE & NATIVE DUAL BOOT

## OBJETIVO GENERAL

Convertir la Xiaomi Pad 8 (yupei) en un dispositivo dual boot autónomo, con Debian 13 ARM64 como sistema operativo principal y HyperOS como sistema secundario.

Distribución objetivo:

- HyperOS: 40 GiB de userdata.
- YupeiLinux: todo el espacio restante disponible para rootfs ext4 persistente.
- Conservar las particiones originales necesarias para el funcionamiento de ambos sistemas.
- Cambio de sistema operativo sin PC ni conexión USB.
- Gestor de arranque escrito en Rust.
- Priorizar rendimiento nativo, estabilidad, eficiencia energética y reversibilidad.

Los 40 GiB corresponden a userdata de Android, excluyendo sus particiones de sistema.

## PHASE 8.0 — AUDITORÍA DE ALMACENAMIENTO Y BOOT CHAIN

Auditar exhaustivamente:

- Geometría GPT de todos los LUN de UFS.
- Tamaños, sectores, offsets, alineación, PARTUUID y PARTLABEL.
- Identificación de userdata mediante by-name, sin asumir que siempre será sda34.
- F2FS, ext4, FBE y metadata encryption.
- Dynamic partitions, super, Virtual A/B y snapshots.
- Slots A/B y sus estados de arranque.
- boot, init_boot, vendor_boot, dtbo y vbmeta.
- AVB, rollback indexes y mecanismos de recuperación.
- Boot Control HAL y metadata de selección de slots.
- Cadena XBL → Gunyah → ABL → Linux.

Investigar documentación de AOSP, Qualcomm, Xiaomi y proyectos comunitarios relacionados con dual boot en dispositivos Snapdragon.

No asumir compatibilidad basándose únicamente en otros dispositivos.

## PHASE 8.1 — BACKUP & DISASTER RECOVERY

Antes de realizar modificaciones:

- Respaldar GPT primaria y secundaria de los LUN relevantes.
- Respaldar las imágenes de arranque de ambos slots.
- Respaldar metadata y datos necesarios para restaurar Android.
- Preservar información crítica de calibración y configuración del dispositivo.
- Verificar disponibilidad de la ROM fastboot exacta.
- Generar checksums SHA-256.
- Guardar los backups fuera del almacenamiento que será modificado.
- Validar acceso a fastboot y fastbootd.
- Documentar procedimiento de recuperación completo.

No escribir en XBL, ABL, Gunyah, hyp, EFS, persist ni particiones críticas de firmware.

No considerar EDL como mecanismo de recuperación garantizado.

## PHASE 8.2 — PERSISTENCIA DE DEBIAN

Validar primero el rootfs persistente utilizando almacenamiento externo o una alternativa reversible.

Reutilizar los avances existentes de YupeiLinux:

- Kernel GKI 6.6.118 personalizado.
- Compatibilidad KMI con módulos vendor.
- Debian 13 ARM64.
- systemd como PID 1.
- GNOME Wayland.
- Vulkan Turnip y OpenGL Zink.
- Qualcomm LPM y RPMh.
- Drivers de pantalla, touch y conectividad.
- Telemetría de batería.
- Mecanismos de suspensión previamente validados.

Implementar:

- Descubrimiento de rootfs mediante PARTUUID.
- Montaje ext4 persistente.
- switch_root.
- Gestión de errores de montaje.
- Shell de recuperación desde initramfs.
- Registro persistente de arranque.
- Protección frente a corrupción del filesystem.
- Recuperación ante apagado inesperado.

Validar múltiples reinicios antes de modificar el almacenamiento interno.

## PHASE 8.3 — DISTRIBUCIÓN INTERNA DE UFS

Diseñar la distribución definitiva:

1. Mantener todas las particiones originales necesarias.
2. Reservar exactamente 40 GiB para userdata de HyperOS.
3. Asignar el espacio restante disponible a una partición Linux ext4.
4. Mantener alineación adecuada y coherencia entre GPT primaria y secundaria.

Investigar si userdata puede reducirse de forma segura conservando sus datos.

Si F2FS, FBE o metadata encryption impiden una reducción fiable, evaluar recrear userdata con el tamaño objetivo y restaurar Android mediante procedimientos compatibles.

No ejecutar resize destructivo sobre un filesystem montado.

No asumir que reducir la partición física reduce automáticamente el filesystem.

Generar primero:

- Tabla GPT actual.
- Tabla GPT propuesta.
- Diferencias exactas por sector.
- Espacio final disponible para Debian.
- Procedimiento de modificación.
- Procedimiento de rollback.
- Evaluación de riesgos.

ESTABLECER UN CHECKPOINT OBLIGATORIO DE APROBACIÓN HUMANA ANTES DE MODIFICAR GPT, FORMATEAR USERDATA O ESCRIBIR IMÁGENES DE ARRANQUE.

## PHASE 8.4 — DUAL BOOT ASISTIDO

Validar inicialmente:

- HyperOS arranca normalmente.
- YupeiLinux arranca mediante fastboot boot.
- Debian monta su rootfs persistente desde UFS.
- Ambos sistemas conservan sus datos después de reiniciar.
- Ninguno modifica accidentalmente las particiones del otro.

Ejecutar al menos diez arranques alternados entre Android y Debian.

Verificar integridad de ambos sistemas.

## PHASE 8.5 — DUAL BOOT AUTÓNOMO

Investigar y comparar:

A. Selección mediante slots A/B.

B. Initramfs con selector de arranque.

C. Mecanismo de reboot target soportado por la plataforma.

D. Gestor de arranque invocado directamente desde Android y Debian.

Priorizar la opción D como experiencia final, utilizando internamente el mecanismo de arranque más seguro que haya sido validado.

No depender de PC, cables ni intervención manual en fastboot para cambiar de sistema durante el uso cotidiano.

No modificar el bootloader propietario.

No utilizar offsets de metadata inferidos o no documentados.

Si se utilizan slots A/B, validar:

- bootable.
- successful.
- retry count.
- active slot.
- fallback.
- AVB.
- Comportamiento ante arranque fallido.
- Compatibilidad con OTA.

No asumir que boot_a y boot_b son independientes de las demás particiones de arranque.

## PHASE 8.6 — YUPEI BOOT MANAGER EN RUST

Crear un proyecto independiente llamado yupei-boot.

Implementar una CLI nativa, pequeña, rápida y sin dependencias innecesarias.

Comandos objetivo:

```bash
yupei-boot status
yupei-boot linux
yupei-boot android
yupei-boot recovery
yupei-boot doctor
yupei-boot default linux
yupei-boot default android
yupei-boot --dry-run linux
```

Compilar para:

- aarch64-linux-android.
- aarch64-unknown-linux-gnu.

Arquitectura:

- Core común en Rust.
- Backend Android.
- Backend Debian.
- Backend de selección de arranque.
- Validación de particiones.
- Gestión de errores.
- Logging.
- Dry-run.
- Confirmación de operaciones sensibles.
- Mecanismo de recuperación.

Antes de reiniciar:

1. Identificar sistema actual.
2. Verificar el sistema de destino.
3. Validar metadata y estado de arranque.
4. Comprobar disponibilidad del rootfs correspondiente.
5. Sincronizar datos.
6. Aplicar el mecanismo de selección previamente validado.
7. Verificar el resultado.
8. Reiniciar.

No implementar un daemon residente si no es estrictamente necesario.

El consumo adicional en reposo debe ser prácticamente nulo.

No utilizar Electron, Chromium, WebView ni runtimes pesados.

## PHASE 8.7 — INTEGRACIÓN CON ANDROID

Permitir desde Termux:

```bash
su -c 'yupei-boot linux'
```

Integrar con Magisk cuando sea necesario.

Crear una integración ligera con Android Quick Settings:

- Tile: Reiniciar a YupeiLinux.
- Mostrar confirmación.
- Ejecutar mediante un mecanismo privilegiado restringido.
- Mostrar errores antes de reiniciar.

Utilizar Kotlin únicamente como puente hacia las APIs nativas de Android cuando sea necesario.

Mantener la lógica principal en Rust.

No conceder acceso root indiscriminado a aplicaciones externas.

## PHASE 8.8 — INTEGRACIÓN CON DEBIAN

Permitir:

```bash
sudo yupei-boot android
```

Integrar con:

- systemd.
- Polkit.
- GNOME Quick Settings.

Añadir una opción llamada Reiniciar a HyperOS.

La interfaz gráfica debe invocar el mismo backend Rust utilizado por la CLI.

No duplicar lógica.

No mantener procesos adicionales residentes únicamente para mostrar el botón.

## PHASE 8.9 — ESTABILIDAD Y RECUPERACIÓN

Realizar:

- 30 cambios consecutivos Android → Debian.
- 30 cambios consecutivos Debian → Android.
- Arranques en frío.
- Reinicios normales.
- Pruebas de persistencia de datos.
- Verificación de filesystem.
- Validación de arranque tras apagado inesperado.
- Validación de fallback ante destino no arrancable.
- Pruebas controladas de recuperación.

Verificar después de cada fase:

- Pantalla.
- Touch.
- GPU.
- Vulkan.
- Wayland.
- Wi-Fi.
- Bluetooth.
- Audio.
- USB.
- Batería.
- Carga.
- Suspensión.
- Temperaturas.
- Estado de systemd.

Mantener deep suspend como experimental hasta resolver o justificar adecuadamente las advertencias de mi_power y timekeeping.

No ocultar warnings para declarar una prueba exitosa.

## PHASE 8.10 — PROTECCIÓN FRENTE A OTA

Investigar el impacto de las actualizaciones HyperOS sobre:

- Slots A/B.
- boot y vendor_boot.
- AVB.
- Dynamic partitions.
- GPT.
- Metadata de arranque.
- Rootfs Linux.

Si no puede garantizarse la convivencia con OTA, bloquear su ejecución automática mediante mecanismos reversibles y documentar el procedimiento de actualización manual.

No ejecutar una OTA real sin backup y aprobación.

## PHASE 8.11 — OPTIMIZACIÓN Y DOCUMENTACIÓN

Medir:

- Tiempo de arranque de ambos sistemas.
- Tiempo total de cambio entre sistemas.
- Consumo de RAM.
- Consumo energético.
- Rendimiento UFS.
- Rendimiento ext4.
- Tamaño del binario yupei-boot.
- Sobrecarga del gestor en reposo.

Generar:

- STORAGE_LAYOUT.md
- GPT_AUDIT.md
- BOOT_CHAIN.md
- DUAL_BOOT.md
- RECOVERY.md
- OTA_COMPATIBILITY.md
- YUPEI_BOOT_ARCHITECTURE.md
- TEST_RESULTS.md
- README.md
- CHANGELOG.md
- Scripts de backup y recuperación.
- Código fuente Rust.
- Evidencia y logs completos.
- Checksums de imágenes y backups.

Realizar commits independientes por fase.

## RESTRICCIONES ABSOLUTAS

- No modificar XBL, ABL, Gunyah ni firmware crítico.
- No romper KMI.
- No desactivar protecciones térmicas o eléctricas.
- No modificar particiones críticas por ensayo y error.
- No sobrescribir backups.
- No continuar ante corrupción GPT, errores UFS o inconsistencias de arranque.
- No ejecutar operaciones destructivas sin aprobación explícita.
- No declarar funcionalidades como validadas sin evidencia reproducible.

Continuar automáticamente entre tareas no destructivas y checkpoints exitosos.

Detenerse únicamente cuando exista un bloqueo técnico real, un riesgo significativo o una operación irreversible que requiera aprobación.

## RESULTADO FINAL ESPERADO

Xiaomi Pad 8 con Debian 13 ARM64 como sistema principal, HyperOS como sistema secundario con 40 GiB de userdata, almacenamiento UFS nativo, rootfs persistente y dual boot autónomo.

Cambiar de sistema desde Termux, terminal Debian o el área de ajustes rápidos, sin computadora ni cables.

Gestor escrito en Rust, mínimo consumo de recursos y recuperación documentada.

YUPEILINUX NATIVE DUAL BOOT — RUSTMAXX EDITION.
