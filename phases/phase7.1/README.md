# Phase 7.1 — Exposición de batería y carga en Debian (`phase7.1-battery-exposure-v1`)

Perfil independiente derivado de **Phase 7.0 `422950d99211e9fe03799d85c7d92f0c9968b9db1be6e0e8f3efae572d3d393e`**. No se modificaron Phase 7.0, 6.0, 5.8, v22, la imagen de boot, particiones, HyperOS ni `no-tocar`.

## Artefacto final

- `/home/lucas/yupei-phase7-work/phase7.1-battery-exposure-v1/rootfs-phase7.1-battery-exposure-v1.tar.gz`
- SHA256: `8826f0bc156fe7c0242c21362b4dd2494d39ff5e40b59c250e2b747fd16b32ad` (635 802 832 bytes)
- Build reproducible: `phases/phase7.1/scripts/phase71_build_profile.sh` (verifica SHA padre 7.0 `422950…`).

## Qué añade

1. **Interfaz estándar de batería** `/sys/class/power_supply/battery` (`type=Battery`, `status`, `capacity`, `voltage_now`, `current_now`, `temp`, `health`, `technology`, `charge_full`, `cycle_count`) y `usb`/`wireless` power supplies, cargando la pila MCA stock en orden tras el bring-up de ADSP/audio (timer de 90 s):
   - `mca_qcom_battery_gauge`, `mca_strategy_fg_comp`, `mca_business_battery_comp`, `mca_business_charger_comp`, `mca_buckchg_jeita`, `mca_basic_wireless`, `mca_strategy_buckchg`, `mca_soc_limit`, `mca_pd_auth`, `mca_vbat_ovp_monitor`, `mca_ibat_ocp_monitor`.
   - Al completarse `strategy_buckchg` el PMIC queda inicializado y comienza **carga USB stock a 500 mA de entrada** con límites JEITA, OVP/OCP de batería, límite de SoC y autenticación PD; no se fuerza ninguna ganancia/límite fuera de los módulos stock.
2. **UPower Debian 13 arm64** (`upower 1.90.9-1` + `libimobiledevice-1.0-6`, `libimobiledevice-glue-1.0-0`, `libusbmuxd-2.0-7` desde debs fijados en `debs/`):
   - `upower.service` habilitado; drop-in `upower.service.d/yupei.conf` desactiva el sandbox de namespaces (el kernel GKI devuelve `226/NAMESPACE`) y mantiene el orden `dbus.service`/`yupei-battery-guard.service` antes de `yupei-gnome-shell.service`.
   - `upowerd` arranca limpio, publica `org.freedesktop.UPower` y expone `battery_battery`, `line_power_usb`, `line_power_wireless` y `DisplayDevice`.
   - `upower -d`: `percentage: 30%`, `state: charging`, `temperature: 35 °C`, `icon-name: battery-good-charging-symbolic`.
3. **`yupei-battery-guard` portado de archpad** (`/usr/lib/yupei/battery-guard` + servicio):
   - espeja `raw_soc` (0,01 %) a `strategy_fg/fake_soc` para que UPower muestre el porcentaje real (30 %) en vez del UISOC reestimado por voltaje;
   - protección contra sobredescarga: apaga a los 10 ticks por debajo de 3,3 V (`CUTOFF_MV`), con aviso a 3,45 V;
   - archivo `/etc/UPower/UPower.conf` con `CriticalPowerAction=PowerOff`.

## Validación en dispositivo (2026-12-19)

- Arranque limpio del perfil: `systemd running`, **0 unidades fallidas** (`upower.service`, `yupei-battery-guard.service`, `yupei-battery-telemetry.timer/.service`, `yupei-gnome-shell.service` activas con `Result=success`).
- `/sys/class/power_supply/battery`: `status=Charging`, `capacity=30%`, `voltage_now≈3.80 V`, `current_now≈-0.43 A` con pantalla apagada (convención MCA: negativo = carga), `temp=35 °C`, `health=Good`, `charge_full=9 024 000 µAh`, `design=9 200 000 µAh`, `cycle_count=132`.
- `usb`: `present=1`, `online=1`, `voltage_now=4.88 V`, `current_now≈456 mA`; `strategy_buckchg` reporta `ap_icl=500 mA`, `ichg=500 mA`, `pmic_chg_status=3` (charging), límite JEITA activo.
- `fake_soc`: `raw_soc=3023` → `fake_soc=30`; UPower `percentage=30%`, `state=charging`, `icon-name=battery-good-charging-symbolic`.
- **El usuario confirmó que el nivel de batería ya aparece en GNOME Configuración → Energía** y que el panel ya no falla tras corregir el arranque de UPower.
- **Corrección “parece que dejó de cargar”**: UPower leía directamente `battery/current_now` con signo MCA negativo mientras carga y tras el polling pasaba a `state: discharging`/icono sin carga aunque la carga real continuaba (`status=Charging`, `current_now≈-425 mA`, `rm` subiendo). Se restauró el `BindReadOnlyPaths` de `/run/yupei/battery/current_now` corregido por `battery-guard`, y para evitar el fallo de arranque `226/NAMESPACE` (target aún inexistente antes de los 90 s) se añadió `ConditionPathExists=/sys/class/power_supply/battery/current_now` en el drop-in y `ExecStartPost=systemctl start --no-block upower.service` en `yupei-battery-telemetry.service`. Verificado en arranque limpio: `upower.service active/success`, `upower -d: state charging, icon battery-good-charging-symbolic`, `guard_i=248000` vs `sys_i=184000`, 0 unidades fallidas.
- Evidencia: `evidence/phase7.1_battery_exposure_20261219/`.

## Notas / limitaciones

- El perfil 7.1 hereda de 7.0 la política Ultra Deep Idle, instrumentación v1.2, audio dinámico y suspensión `s2idle` guardada por RTC; las mediciones energéticas 3×100 s de 7.0 se hicieron sin esta pila de carga (que añade wakeups/polling al cargar por USB). Con USB desconectado la carga no está activa; falta repetir la validación energética untethered de 7.1 si se quiere certificar el mismo nivel de consumo con estos módulos cargados.
- `upowerd` emite avisos no fatales (`USB power supply ... without usb_type`, `did not recognize type Wireless/Unknown`, una aserción de `object_path` al inicio sin batería); UPower y el panel de Energía funcionan.
- La batería carga a 500 mA de entrada con USB de host; con pantalla encendida el consumo supera la entrada y la batería puede descargarse; para cargar, dejar la pantalla apagada.
- `deep` sigue sin validar por el WARNING de `mi_power`/timekeeping; no se usa.
