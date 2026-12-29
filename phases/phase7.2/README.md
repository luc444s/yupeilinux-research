# Phase 7.2 — Early stock charger/CP/PD/auth closure (`phase7.2-charger-fast-v1`)

Perfil independiente derivado de **Phase 7.1** (`8826f0bc…`). No se modificaron Phase 7.1/7.0/6.0/5.8, v22, particiones, HyperOS ni imagen de boot.

## Artefacto

- `/home/lucas/yupei-phase7-work/phase7.2-charger-fast-v1/rootfs-phase7.2-charger-fast-v1.tar.gz`
- SHA256: `97b6dfbe0e348aa2ed42a58579cd7a1acad202ae20ec50162ec43a1f2a3cf731` (635 804 905 bytes)
- Build reproducible: `phases/phase7.2/scripts/phase72_build_profile.sh` (verifica SHA de 7.1).

## Cambios

1. `yupei-charger-modules.service` (antes del ADSP): carga en orden la pila stock MCA de carga/autenticación/CP/PD/térmica: `mca_qcom_battery_gauge`, `mca_strategy_fg_comp`, `mca_business_*`, `mca_buckchg_jeita`, `mca_strategy_buckchg`, `mca_smart_charge`, `mca_pd_auth`, `mca_bmd`, `mca_path_control`, monitores OVP/OCP, `qcom_adsp_pd_protocol`, `bq25960`/`bq25960h`, `mca_onewire_auth_core` + `maxim_ds28e30`/`acl16_slg2`, y la capa térmica stock (`thermal_config`, `mi_thermal_interface`, etc.).
2. `yupei-charger-quickchg.service` (después de `yupei-dsp.service`, tras el gauge): carga `mca_strategy_quickchg`, `mca_charger_thermal`, `mca_qcom_sysfs`; reintenta el bind stock de `soc:mca_strategy_quick_charge` hasta que el gauge está inicializado, evitando el deferred-probe stall. No escribe votos de energía ni registros MMIO.

## Validación 2026-12-19

- Arranque limpio 7.2: `systemd running`, 0 unidades fallidas, `upower.service` activo, batería en GNOME/UPower (`charging`, `battery-good-charging-symbolic`).
- `authentic=1` y `onewire batt auth pass` desde el arranque (misión one-wire `maxim_ds28e30`).
- `mca_strategy_quickchg` enlazado (`/sys/class/xm_power/charger/quick_charge` presente) y `mca_charger_thermal` inicializado sin errores.
- Con **cargador original** en prueba de ~15 s: `real_type 3 => 6` (HVDCP3/QC3), `POWER_SUPPLY_QUICK_CHARGE_TYPE=1`, VBUS 8.2–10.1 V, corriente de batería ≈ −1.54…−1.62 A, `ichg` solicitado 3600 mA; `strategy_buckchg` redujo el límite de entrada de 1600 a 1000 mA por `hvdcp_9v vbus_ovp` al medir VBUS ~10.12 V. Protecciones JEITA/OVP/OCP stock activas.
- En puerto host USB (SDP) sigue en 500 mA y UPower muestra ~31.9 h; con cargador original el usuario observó ~3 h restantes para 31 % de batería, coherente con ~1.6 A de carga.
- `pd_verifed` sigue en 0: la autenticación de adaptador Xiaomi/PD de más potencia requiere el servicio de usuarios de Android y no se simula.
