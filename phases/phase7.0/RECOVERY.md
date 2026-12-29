# Phase 7.0 — Recuperación, rollback y reproducibilidad

## Recuperación

- El perfil se sirve como `rootfs.tar.gz` en `/tmp/opencode/phase4/http/` y se carga en RAM por el initramfs de `boot-p30-ram4.img`; cada arranque reconstruye el rootfs. No hay escrituras a particiones, HyperOS, boot, dtbo, vbmeta ni slot.
- `yupei-recovery.service` (USB-NCM + telnetd 172.16.42.1:23) y `yupei-watchdog` siguen activos. Si un arranque o prueba falla, el watchdog/reset devuelve a Android; se puede volver a `fastboot boot` (no `flash`) la imagen estable.
- `yupei-suspend-guard` **refuse** entrar sin `/sys/class/rtc/rtc0/wakealarm` escribible y con duración <5 s; arma siempre `+duration` antes de escribir `/sys/power/state` y limpia la alarma al salir (trap).
- Para salir de la política: `yupei-idle-policy awake-leave` (descongela `user.slice`, reanuda audio y enciende pantalla) o `yupei-idle-policy unfreeze-users`; `systemctl disable --now yupei-battery-telemetry.timer` si no se desea telemetría automática; el perfil de audio/pantalla queda igual que 6.0.
- Rollback de perfil: servir de nuevo el artefacto 6.0 (`/home/lucas/yupei-phase6-work/phase6.0-hardware-audio-v1/rootfs-phase6.0-hardware-audio-v1.tar.gz`, SHA `e97a3da0…`), el 5.8 (`/home/lucas/yupei-phase6-work/baseline/rootfs-phase5.8-qcom-lpm-persist-v1.tar.gz`, SHA `01e946f9…`) o v22 (`rootfs-v22.tar.gz`, SHA `d25ce048…`) y `fastboot boot` la misma imagen; no se modificó ninguno.

## Reproducir el perfil

```bash
cd /home/lucas/yupeilinux_research
phases/phase7.0/scripts/phase70_build_profile.sh
# salida: /home/lucas/yupei-phase7-work/phase7.0-ultra-deep-idle-v1/rootfs-phase7.0-ultra-deep-idle-v1.tar.gz
# SHA esperado: 422950d99211e9fe03799d85c7d92f0c9968b9db1be6e0e8f3efae572d3d393e
cp /home/lucas/yupei-phase7-work/phase7.0-ultra-deep-idle-v1/rootfs-phase7.0-ultra-deep-idle-v1.tar.gz \
   /tmp/opencode/phase4/http/rootfs.tar.gz
# servir el host en 8000 (yupei_http.py ya activo), Android -> adb reboot bootloader ->
# fastboot -s 33449f2c boot /home/lucas/yupei-phase6-work/baseline/boot-p30-ram4.img
```

El script de build verifica SHA256 del padre 6.0, v22 y la imagen de boot y falla si cambian; no modifica el archivo `no-tocar`.

## Reproducir la validación energética

1. Arrancar el perfil y esperar `systemd running`, `yupei-battery-telemetry.timer` activo (a los 90 s carga `mca_qcom_battery_gauge`; el retardo evita la carrera con el bring-up ADSP/audio que colgó un boot en desarrollo).
2. Cargar `qcom_stats` (`yupei-modload.sh qcom_stats`), apagar pantalla (`panel_power off` vía `/usr/lib/yupei/screen-power`), Wi-Fi/BT off, audio `yupei-audio-idle auto`.
3. **Desenchufar el cable USB físicamente** (no sirve unbind del UDC: `dwc3` queda activo y devuelve -EBUSY en prepare). Verificar `udc=not attached`, `carrier=0`, `dwc3/ssusb=suspended`.
4. Ejecutar el script de sesión usado en Fase 7 (`/tmp/opencode/p70_validate.sh` en el host; copia de lógica en `evidence/.../run.log`): 3×100 s `yupei-power-report` awake, 3×100 s `yupei-suspend-guard s2idle 100` (RTC, sin telemetría durante la suspensión), 20 ciclos de 5 s, recuperación. Conectar USB al terminar y recoger `/var/tmp/p70_session`.
5. Para despertar por botón: `p70_button_test2.sh`: desenchufar, esperar 3 s, pulsar power una vez, verificar `pmic_pwrkey` IRQ Δ=1 y RTC Δ=0.

## Limitaciones conocidas

Ver `VALIDATION.md` §Bloqueadores: `deep` con WARNING de `mi_power`/timekeeping sin resolver; resolución de 1 mAh del gauge; SoC bajo (5 %); telemetría/carga completa no incluidas en ramboot; hung task preexistente `adci_thread`.
