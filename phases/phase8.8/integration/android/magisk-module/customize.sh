# Magisk instala el binario Android ARM64 en /system/bin/yupei-boot.
# No se registra ningún servicio ni tarea en segundo plano.
set_perm "$MODPATH/system/bin/yupei-boot" 0 0 0755
