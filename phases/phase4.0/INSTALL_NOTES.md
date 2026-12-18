# Yupei Linux Fase 4.0 — notas de instalación y arranque

Estas notas acompañan al rootfs final y a los servicios del overlay. El
arranque sigue siendo **asistido por el host** con `fastboot boot` y rootfs en
RAM; no se escriben particiones Android.

## Rootfs final

Rootfs v22 final: SHA-256
`d25ce048fabc5add1683650c9d7e1ef95d765a85f840a448aeb1011f092ccf3a`,
636 711 832 bytes. Ver `checkpoint-4.5/rootfs-v22.sha256` y `rootfs-v22.stat`.
El kernel/KMI de Fase 3 no cambia.

Servidor HTTP de desarrollo: debe servir `rootfs.tar.gz` (y los módulos/scripts
del initramfs) en el puerto 8000 sobre USB NCM (`172.16.42.2:8000` desde la
tablet); el initramfs descarga el tar, lo extrae en tmpfs y hace `switch_root`.

## Paquetes necesarios en el rootfs

Ya instalados en el rootfs Debian 13 ARM64 final:

- red: `network-manager`, `wpasupplicant`, `iw`, `rfkill`
- Bluetooth/GNOME: `bluez`, `bluez-tools`, `gnome-bluetooth-sendto`,
  `gnome-bluetooth-3-common`, `gir1.2-gnomebluetooth-3.0`,
  `libgnome-bluetooth-3.0-13`, `libgnome-bluetooth-ui-3.0-13`,
  `gnome-control-center`, `gnome-settings-daemon` (provee `gsd-rfkill`),
  `gnome-keyring`
- configuración Wi‑Fi original de Android copiada a `/vendor/etc/wifi`
- firmware de las particiones `modem_b`/`bluetooth_b` montado solo lectura en
  `/vendor/firmware_mnt` y `/vendor/bt_firmware`; `persist` solo lectura en
  `/mnt/vendor/persist`

## Orden de arranque de conectividad (servicios)

1. `yupei-firmware.service`: monta `modem`, `bluetooth` y `persist` en solo
   lectura (slot detectado o fallback `_b`), crea
   `/lib/firmware/wcn7750 -> /vendor/firmware_mnt/image/wcn7750`.
2. `yupei-vendor-modules.service`: carga, en orden, display/touch/GPU y luego
   `pinctrl-spmi-gpio`, `pinctrl-spmi-mpp`, `smp2p`, `smp2p_sleepstate`,
   `rfkill`, `qcom_q6v5_pas`, `qrtr-smd`, `btpower`, `xiaomi_wifi_gpio`,
   `icnss2`. Los cinco módulos Bluetooth propios
   (`bluetooth`, `btbcm`, `btqca`, `hci_uart`, `rfkill`) están firmados con la
   clave del kernel Fase 3 (`CONFIG_MODULE_SIG_PROTECT=y`).
3. `yupei-wifi.service`: escribe `wpss_boot=1`, espera
   `WLAN FW Initialization done`, carga `cfg80211` + `qca_cld3_wcn7750` y
   activa `/dev/wlan`/`wlan0`. `qrtr-smd` es imprescindible para QMI/QRTR con
   WPSS.
4. `yupei-bluetooth.service` (`/usr/lib/yupei/bluetooth-up`):
   - enlaza `/lib/firmware/qca/hmtbtfw10.tlv -> ornbtfw10.tlv` y
     `hmtnv10.bin -> ornnv10.bin`;
   - desbloquea `bt_power` al arrancar (`rfkill unblock bluetooth`), carga los
     módulos firmados y mantiene `ttyHS0` en `power/control=on` durante todo el
     attach (sin eso el autosuspend de 150 ms pierde el último segmento NVM);
   - detecta `QCA setup on UART is completed`, deja el UART en `on`, inicia
     `bluetooth.service` cuando existe `hci0` y vuelve a `auto` al detach.
5. `yupei-gnome-shell.service`:
   - `ExecStartPre` espera a `/sys/class/bluetooth/hci0` y a que
     `bluetooth.service` esté activo antes de lanzar GNOME;
   - el wrapper `/usr/local/bin/yupei-gnome-shell` arranca `gsd-rfkill` dentro
     del bus de sesión de GNOME antes de `gnome-shell`;
   - `ExecStopPost` mata instancias viejas de `gnome-shell` (pam_systemd las
     deja en su propio scope);
   - `/dev/rfkill` debe ser accesible por el usuario de escritorio:
     `yupei-devnode` lo crea `root:input 0660` (el usuario `yupei` pertenece a
     `input`). Sin `gsd-rfkill` + `/dev/rfkill`, `gnome-control-center` muestra
     “No Bluetooth Found — Plug in a dongle to use Bluetooth” aunque BlueZ sí
     tenga `hci0`.
6. `yupei-display-prime.service`: antes de GNOME ejecuta
   `kmsatomic-archpad 2 2` (modeset de dos planos sin backlight) para
   estabilizar el panel y evitar el falso ESD `PANEL_DEAD` del primer unblank.

## Permisos relevantes

- `/dev/rfkill`: `root:input 0660` (usuario `yupei` en `input`)
- `/dev/wlan`: `root:root 0660`
- `/dev/ttyHS0`: `root:dialout 0660`
- nodos KGSL/DMA/render siguen el modelo `render` 0660/uaccess de Arch; no se
  asigna `0666` de forma indiscriminada.

## Firma de módulos Bluetooth

Si se reconstruyen los módulos Bluetooth contra el kernel Fase 3, deben
firmarse antes de copiarlos al rootfs:

```sh
KB=/mnt/no-tocar/yupei-archive-20261217/kbuild/out-baseline
"$KB/scripts/sign-file" sha1 "$KB/certs/signing_key.pem" \
  "$KB/certs/signing_key.x509" module.ko
```

`Module.symvers` debe seguir siendo
`5fb33787e8a144b47344b532f18b3d9e5e885bc4b868630135afdb67bf82808c`.
