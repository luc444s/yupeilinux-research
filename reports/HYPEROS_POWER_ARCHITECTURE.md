# Arquitectura de gestión energética — Xiaomi Pad 8 (yupei)

**Dispositivo:** Xiaomi Pad 8 (`yupei`, modelo `25097RP43G`)
**SoC:** Qualcomm Snapdragon 8s Gen 4 (`SM8735P`, platform `sun`, machine `TUNAP`)
**GPU:** Adreno 825 (GLES `Qualcomm, Adreno (TM) 825`, OpenGL ES 3.2 V@0800.75.1)
**Sistema:** HyperOS 4 Global — `yupei:15/OS4.0.1.1.XPZMI:user`, Android 17
**Kernel:** `6.6.118-android15-8-g0908354dac1b-ab16143355-4k` (build `#1 SMP PREEMPT Thu Aug 20 09:40:32 UTC 2026`, clang 18.0.0, LTO/PGO/BOLT)
**Método:** `adb shell` inalámbrico sobre Termux (uid 2000 `shell`, contexto SELinux `u:r:shell:s0`), **sin root, bootloader bloqueado**, solo lectura de `/proc`, `/sys`, `dumpsys`, `getprop` y archivos de configuración legibles de `/vendor`.
**Fecha de captura:** 2026-12-15, ~01:05–01:09 (hora del dispositivo).
**Batería durante la captura:** 70 %, 4012 mV, 36.0 °C, 6116 mAh (charge counter).
**Nota metodológica:** todo valor marcado como *observado* proviene literalmente de una lectura del dispositivo en esa ventana. Lo no accesible se marca como *restringido*; las inferencias se etiquetan como *hipótesis* y nunca se presentan como resultado.

> **Advertencia sobre el estado de captura.** El dispositivo estaba despierto, con pantalla encendida, Termux ejecutando la sesión ADB y Cromite activo. Las cargas (~7.3 de loadavg), temperaturas altas (CPU7 a 76.4 °C en el primer muestreo) y frecuencias actuales reflejan esa carga, no un reposo representativo. Las estadísticas de `time_in_state`/`cpuidle` son acumuladas desde el arranque (uptime ~37 h según `mLastSleepTime`/`dumpsys power`).

---

## 1. Resumen ejecutivo

1. **CPU:** 8 núcleos homogéneos en ISA pero divididos en **4 clústeres DVFS** (políticas `policy0/2/5/7`): 2× Cortex-A720 @ 2.016 GHz (capacidad 569), 3× Cortex-A720 @ 3.0144 GHz (852), 2× Cortex-A720 @ 2.8032 GHz (792) y 1× Cortex-X4 @ 3.2064 GHz (1024). MIDR `0x410fd811` (A720) y `0x410fd821` (X4). No hay núcleos Cortex-A520.
2. **DVFS:** driver `qcom-cpufreq-hw` (EPSS/OSM por hardware). Gobernador activo **`walt`** en las 4 políticas, pese a que `cmdline` incluye `cpufreq.default_governor=performance`. El espacio de OPPs se lee de sysfs, pero **los voltajes no están expuestos** al usuario `shell`.
3. **Límites dinámicos:** `scaling_max_freq` observado era menor que `cpuinfo_max_freq` en policy2 (2438.4 vs 3014.4 MHz), policy5 (2438.4 vs 2803.2 MHz) y policy7 (2400 vs 3206.4 MHz), y `scaling_min_freq` elevado en policy0/2/7. Eso indica **caps activos de userspace/perfmgr** (módulo `perfmgr`, HAL `power`/`perf2`) en el momento de la captura.
4. **WALT:** `sched_walt` está cargado y existen ~90 parámetros en `/proc/sys/walt` (up/down-migrate, ventana ravg, `sched_pipeline`, `sched_em_inflate_pct`, `sched_util_busy_hyst`, etc.), pero **SELinux deniega su lectura a `shell`** (aunque el directorio muestre `r-xr-xr-x`). Solo se pueden leer listados de nombres y eventos de trazado.
5. **EAS / Energy Model / UCLAMP:** `cpu_capacity` por núcleo disponible (569/852/792/1024). `sched_energy_aware`, `sched_util_clamp_*` y tablas EM **no son legibles** por `shell`. Los cgroups `cpuctl` sí exponen `cpu.uclamp.min/max/latency_sensitive`; solo `nnapi-hal` tenía `uclamp.min=1.00` (resto 0.00, `uclamp.max=max`).
6. **Idle/PSCI:** driver `psci_idle`, gobernador `qcom-cpu-lpm`. Estados por CPU: `WFI` (lat 1 µs) + 2 estados de clúster `pc`/`rail-pc` (lat 1500/1600 µs) para A720, y `gold-plus-c3`/`gold-plus-clust` (lat 1650/1850 µs) para X4. El estado de suspensión (`/sys/power/*`) y `suspend_stats` están **restringidos**.
7. **Cgroups/afinidad:** cpuset v1 con `top-app`, `foreground`, `background` (0-1,5-6), `system-background` (0-1,5-6), `l-background` (0-1), `misf` (4-7), `restricted`, `audio-app`, `camera-daemon`; `cpuctl` con `cpu.shares`, `cpu.uclamp.*` y `cpu.idle`. Procesos clave (`system_server`, `surfaceflinger`) con afinidad 0-7; el composer de pantalla estaba en 0-1,5-6.
8. **Usuariospace energético:** HAL AIDL `android.hardware.power.IPower/default` (servicio `vendor.power`, usuario `system`), HAL Qualcomm `perf2` (root), Xiaomi `miperf2`, `uniperf`, `poweropt-service`, `mi_thermald`, `SchedBoostService`, `ProcessManager`, `greezer`, `game`. Configs legibles: `powerhint.xml` (154 `Config`, targets `sun`, `tuna`, `kera`; no aparece `yupei` como target explícito), `perf/*.xml`, `pwr/*PowerOptFeature.xml`, `thermald-devices.conf`, `thermallevel_to_fps.xml`.
9. **GPU/memoria:** KGSL en `3d00000.qcom,kgsl-3d0` con devfreq propio, `governor_msm_adreno_tz`, `governor_gpubw_mon`; `/sys/class/kgsl`, `/sys/kernel/gpu/*` y el devfreq de KGSL están **restringidos**. DVFS de bus sí parcialmente legible: DDR (hasta 4761.6 MB/s... MHz), L3 364.8–1804.8 MHz, LLCC 350–1211.2 MHz (actual 806 MHz).
10. **Thermal:** 45+ zonas térmicas y 44 cooling devices (`cpufreq-cpu*`, `cpu-cluster*`, `kgsl`, `gpu`, `display-fps`, `panel0-backlight`, `battery`, `cdsp`, `icnss`). `thermal-engine.conf` vacío; control efectivo vía `mi_thermald` (root) + HAL térmica Qualcomm; `thermal-map.conf` es binario/ofuscado. `thermal_limits`→FPS mapea niveles 1-2→144, 3-4→120, 5-7→90, 8-10→60.
11. **IRQ/wakelocks:** `arch_timer` (27.0M), IPIs de rescheduling (23.0M) e IRQ work (18.5M), `apps_rsc-drv-2` (4.5M), `ipcc_0` (1.77M), WLAN, bwmon LLCC/DDR, `msm_drm`, `xiaomi_tp`. Wakelock de `com.termux` mantenido por la propia sesión; `wakeup_sources` kernel y `suspend_stats` no accesibles.
12. **Pantalla:** 2136×3200 (override 2880×4320), modos 120/144/90/60/50/48/30 Hz; modo activo 60 Hz con política render 0–60 Hz; brillo 0.458; `panel0-backlight` como cooling device; `display-fps` como cooling device.

---

## 2. Identidad de plataforma y línea de comandos del kernel

- `uname -a`: `Linux localhost 6.6.118-android15-8-g0908354dac1b-ab16143355-4k #1 SMP PREEMPT ... aarch64 Toybox`.
- `ro.board.platform=sun`, `ro.soc.model=SM8735P`, `ro.soc.manufacturer=QTI`, `ro.hardware.egl=adreno`, `ro.hardware.vulkan=adreno`, `/sys/devices/soc0/machine=TUNAP`.
- `ro.product.model=25097RP43G`, Android 17 (`ro.build.version.release`), fingerprint de arranque `yupei:15/OS4.0.1.1.XPZMI:user`.
- `/proc/cmdline` (extracto relevante):
  - `cpufreq.default_governor=performance` (presente dos veces) — no es el gobernador efectivo.
  - `sysctl.kernel.sched_pelt_multiplier=4`, `rcu_nocbs=0-7`, `irqaffinity=0-1`.
  - `cgroup_disable=pressure` (coherente con PSI no accesible/deshabilitado), `cgroup.memory=nokmem,nosocket`, `no-steal-acc`, `kpti=0`.
  - `android_arch_task_struct_size=512`, `fw_devlink.strict=1`.
  - `msm_drm.dsi_display0=qcom,mdss_dsi_p82_42_02_0a_dualdsi_dsc_vid`, `msm_drm.panel_build_id=Pff`, `msm_drm.oled_wp=777e7d`.
  - `mtdoops`, `bootmonitor`, `bootinfo.*`, `hwid.*`, `swinfo.fingerprint=...`.
- `bootconfig` indica kernel Android GKI-style con parches Qualcomm/Xiaomi; no hay `debugfs` montado visible (`/sys/kernel/debug` vacío) y `tracefs` en `/sys/kernel/tracing` es legible en listados pero `current_tracer`/`available_tracers` deniegan lectura a `shell`.

---

## 3. Topología de CPU y capacidades relativas

### 3.1 Núcleos y clústeres (observado)

| CPU | MIDR | Implementer/Part | Clúster (`cluster_id`) | `core_id` | `cpu_capacity` | freq mín–máx (kHz) | Política |
|-----|------|------------------|------------------------|-----------|----------------|--------------------|----------|
| cpu0 | 0x410fd811 | ARM 0xd81 (Cortex-A720) | 0 | 0 | 569 | 364800–2016000 | policy0 (0-1) |
| cpu1 | 0x410fd811 | ARM 0xd81 (Cortex-A720) | 0 | 1 | 569 | 364800–2016000 | policy0 (0-1) |
| cpu2 | 0x410fd811 | ARM 0xd81 (Cortex-A720) | 1 | 0 | 852 | 480000–3014400 | policy2 (2-4) |
| cpu3 | 0x410fd811 | ARM 0xd81 (Cortex-A720) | 1 | 1 | 852 | 480000–3014400 | policy2 (2-4) |
| cpu4 | 0x410fd811 | ARM 0xd81 (Cortex-A720) | 1 | 2 | 852 | 480000–3014400 | policy2 (2-4) |
| cpu5 | 0x410fd811 | ARM 0xd81 (Cortex-A720) | 2 | 0 | 792 | 480000–2803200 | policy5 (5-6) |
| cpu6 | 0x410fd811 | ARM 0xd81 (Cortex-A720) | 2 | 1 | 792 | 480000–2803200 | policy5 (5-6) |
| cpu7 | 0x410fd821 | ARM 0xd82 (Cortex-X4) | 3 | 0 | 1024 | 480000–3206400 | policy7 (7) |

- `online/possible/present = 0-7`; no hay `isolated`; no hubo CPUs offline durante la captura. `hotplug/states` existe (0 offline … 12 slub:dead … 14 mm/writeback:dead).
- `Features` comunes: `fp asimd evtstrm aes pmull sha1 sha2 crc32 atomics fphp asimdhp cpuid asimdrdm jscvt fcma lrcpc dcpop sha3 sm3 sm4 asimddp sha512 asimdfhm dit uscat ilrcpc flagm sb paca pacdg... bti ecv afp` (sin SVE; con i8mm, bf16, SHA-512, SM3/SM4, PAC, BTI; `afp` = fingerprinted pointer).
- **Interpretación:** Snapdragon 8s Gen 4 usa una configuración "all-big" 1+3+2+2: X4 prime, tres A720 de alta frecuencia (3.01 GHz), dos A720 de 2.80 GHz y dos A720 de 2.016 GHz. La capacidad normalizada (569/852/792/1024 ≈ 0.56/0.83/0.77/1.00) es la relación usada por EAS/WALT para decidir migraciones.

### 3.2 Consecuencias para Saildroid

- No existe el clásico "little" de bajo consumo: el clúster 0 (A720 a 2 GHz) hace de eficiencia, con capacidad ~56 % del prime. Cualquier política de ahorro debe **concentrar tareas de fondo en cpu0-1** y permitir escalado a los demás solo por utilización.
- Las 4 políticas son **independientes en frecuencia**, pero cpu2-4 comparten clúster físico y los estados de idle profundos son **por clúster** (ver §5): apagar un clúster solo es rentable si todos sus hermanos están idle.

---

## 4. Frecuencias, voltajes y políticas DVFS

### 4.1 Políticas observadas

| Política | CPUs | Driver | Gobernador activo | Gobernadores disponibles | `cpuinfo_min..max` (kHz) | `scaling_min..max` observados | Nº OPPs base |
|----------|------|--------|-------------------|--------------------------|--------------------------|-------------------------------|--------------|
| policy0 | 0-1 | `qcom-cpufreq-hw` | `walt` | `walt conservative powersave performance schedutil` | 364800–2016000 | 441600–2016000 | 15 |
| policy2 | 2-4 | `qcom-cpufreq-hw` | `walt` | ídem | 480000–3014400 | 633600–2438400 | 23 |
| policy5 | 5-6 | `qcom-cpufreq-hw` | `walt` | ídem | 480000–2803200 | 480000–2438400 | 21 |
| policy7 | 7 | `qcom-cpufreq-hw` | `walt` | ídem | 480000–3206400 | 633600–2400000 | 18 (hasta 2956800) + 3 boost |

- `/sys/devices/system/cpu/cpufreq/boost = 1`.
- Frecuencias OPP de policy0 (kHz): `364800 441600 614400 748800 883200 979200 1075200 1190400 1286400 1401600 1516800 1632000 1785600 1900800 2016000`.
- policy2: `480000 633600 787200 940800 1056000 1190400 1286400 1401600 1516800 1632000 1728000 1824000 1920000 2073600 2208000 2323200 2438400 2515200 2611200 2707200 2803200 2918400 3014400`.
- policy5: `480000 633600 787200 940800 1056000 1190400 1286400 1401600 1516800 1632000 1728000 1824000 1920000 2073600 2208000 2323200 2438400 2515200 2611200 2707200 2803200`.
- policy7: `480000 633600 787200 960000 1094400 1228800 1363200 1478400 1670400 1785600 1920000 2054400 2169600 2284800 2400000 2515200 2630400 2745600 2841600 2956800`; `scaling_boost_frequencies = 3014400 3168000 3206400`. `time_in_state` confirma uso de 3014400 (0 ticks), 3168000 (1 tick) y 3206400 (642 ticks) desde el arranque.
- `stats/total_trans`: policy0 1.005.928; policy2 201.685; policy5 559.744; policy7 35.829. La `trans_table` de policy0 es legible; en las demás salió vacía en esta lectura (posible restricción/implementación).
- Muestra instantánea de `scaling_cur_freq` (bajo carga): cpu0/1 2016000; cpu2 2438400; cpu3 1824000; cpu4 940800; cpu5 2438400; cpu6 2323200; cpu7 633600. (En otra lectura previa cpu7 estaba a 633600 y cpu2 a 1824000; no usar como perfil de reposo.)
- `time_in_state` (ticks acumulados, resumen): policy0 pasó la mayor parte en 441600 (12.878.729); policy2 en 480000 (9.522.058) y 633600 (3.588.071); policy5 en 480000 (13.203.373) con picos en 2803200 (11.176) y 2707200 (21.684); policy7 en 633600 (13.317.058) y 2400000 (32.378), con 2745600 (32.283) y 2956800 (12.209).

### 4.2 Voltajes y mecanismo hardware

- **No hay nodos de voltaje legibles** para `shell`: el driver es `qcom-cpufreq-hw`, que delega el escalado real en el **EPSS/OSM** (hardware del SoC, tablas OPP en firmware/TZ). No se observa `cpuinfo_cur_freq`, `voltage_tolerance`, ni archivos `opp`/regulador expuestos.
- La única configuración de voltaje relacionada visible es el módulo `msm_kgsl` (`gpu_speed_bin_override`, `gpu_sku_override`, `preempt_enable`), no de CPU.
- **Hipótesis (a confirmar con root):** los voltajes por OPP están en las tablas del firmware EPSS/CPR y/o en debugfs (`/sys/kernel/debug/qcom_cpufreq_hw*`), no en sysfs estándar. El binning de CPU (SPEED_BIN/CPR) podría leerse vía `nvmem`/`qfprom` o `dmesg` con root.

### 4.3 Caps dinámicos y gobernador por defecto

- Aunque `cmdline` pide `performance`, el init/vendor cambia a **`walt`** en las 4 políticas. No se observan cambios de gobernador durante la captura.
- `scaling_max_freq` < `cpuinfo_max_freq` en los clústeres 1, 2 y 3, y `scaling_min_freq` > `cpuinfo_min_freq` en 0, 2 y 7. Esto es firma de **peticiones de userspace** (HAL de poder / perfmgr / thermal) mediante `cpufreq` limits o `msm_performance`. Los nodos `/sys/kernel/msm_performance/parameters/*` (`cpu_max_freq`, `cpu_min_freq`, `core_ctl_register`) existen pero están **Permission denied** para `shell`; `/sys/devices/system/cpu/perfmgr_policy` está vacío para `shell` y el módulo `perfmgr` deniega parámetros.
- `/sys/devices/system/cpu/cpu*/core_ctl`: `enable=0`, `max_cpus=2` (cpu0), `min_cpus=1`, `active_cpus=2`, `need_cpus=2`, `offline_delay_ms=100`, `task_thres=4294967295`, `busy_up_thres=0 0`, `busy_down_thres=0 0`. Con `enable=0` core_ctl **no está hotplug-eando** núcleos en la práctica; los parámetros parecen valores por defecto del driver Qualcomm.
- `dcvsh_freq_limit = 4294967295` (sin límite de DCVS hardware) en cpu0.

---

## 5. Scheduler WALT y gobernador WALT

### 5.1 Evidencia observada

- Módulo `sched_walt` cargado (`/sys/module/sched_walt`), con holders (`mist`, `xr_qs`, `socinfo`, `xr_qi`, `rtg`, `vip_sched`, `plat_common`). Parámetro visible: `debug_test_lst_delay` (lectura denegada).
- Drivers platform: `walt-cpufreq-cycle-cntr` y `walt-gclk-cycle-counter` (registrados).
- Directorio `/proc/sys/walt` con ~90 parámetros. **Todos los archivos de valor devolvieron `Permission denied`** a `shell`, pese a que el listado del directorio es legible (`dr-xr-xr-x`). Nombres observados (agrupados):
  - Migración/colocación: `sched_upmigrate`, `sched_downmigrate`, `sched_group_upmigrate`, `sched_group_downmigrate`, `sched_early_upmigrate`, `sched_early_downmigrate`, `sched_min_task_util_for_boost`, `sched_min_task_util_for_colocation`, `sched_min_task_util_for_uclamp`, `sched_coloc_downmigrate_ns`, `sched_hyst_min_coloc_ns`, `sched_sibling_cluster`, `sched_heavy_nr`, `sched_many_wakeup_threshold`.
  - Ventana/ravg: `sched_ravg_window_nr_ticks`, `sched_window_stats_policy`, `sched_init_task_load`, `sched_conservative_pl`, `sched_walt_rotate_big_tasks`, `sched_walt_core_util`, `sched_task_unfilter_period`, `sched_wake_up_idle`, `sched_busy_hyst_ns`, `sched_util_busy_hyst_cpu_ns`, `sched_util_busy_hyst_cpu_util`, `sched_coloc_busy_hyst_*`, `sched_busy_hysteresis_enable_cpus`, `sched_util_busy_hysteresis_enable_cpus`, `sched_coloc_busy_hysteresis_enable_cpus`.
  - Boost/hints: `sched_boost`, `sched_per_task_boost`, `sched_per_task_boost_period_ms`, `sched_asymcap_boost`, `sched_ed_boost`, `sched_low_latency`, `sched_user_hint`, `sched_force_lb_enable`, `sched_sync_hint_enable`, `sched_storage_boost_disable`, `sched_task_read_pid`, `sched_lib_name/sched_lib_mask_force/sched_lib_task`, `walt_low_latency_task_threshold`, `walt_rtg_cfs_boost_prio`, `sys_miui_power_enhance`, `task_load_boost`, `task_reduce_affinity`, `input_boost/*`.
  - Pipeline/energía: `sched_pipeline`, `sched_pipeline_cpus`, `sched_pipeline_special`, `sched_pipeline_special_task_util_thres`, `sched_pipeline_util_thres`, `sched_pipeline_busy_boost_pct`, `sched_pipeline_swap_util_th`, `sched_pipeline_pin_thres_low/high_pct`, `sched_pipeline_rearrange_delay_ms`, `sched_single_thread_pipeline`, `sched_em_inflate_pct`, `sched_em_inflate_thres`, `sched_cluster_util_thres_pct`, `sched_cluster_util_thres_pct_clust`, `sched_high_perf_cluster_freq_cap`, `sched_idle_enough`, `sched_idle_enough_clust`, `sched_suppress_region2`, `sched_max_freq_partial_halt`, `sched_disable_minfreq_pause`, `sched_disable_mvp_thres`, `sched_sbt_*`, `sched_force_frequent_yielder`, `sched_long_running_rt_task_ms`, `sched_skip_sp_newly_idle_lb`.
  - Input boost: `input_boost/input_boost_freq`, `input_boost_ms`, `powerkey_input_boost_freq/ms`, `powerkey_sched_boost_on_input`, `sched_boost_on_input`, `volkey_input_boost_freq/ms`, `volkey_sched_boost_on_input`.
  - Clusters: `/proc/sys/walt/cluster0..3` (subdirectorios con parámetros por clúster) y `cluster0/smart_freq`.
  - Otros: `mpam_part_id`, `panic_on_walt_bug`, `sched_enable_tp`, `sched_cluster_*`, `sched_auto_penalty`, `sched_sbt_enable`, `sched_sbt_delay_windows`, `sched_sbt_pause_cpus`, `sched_lrpb_active_ms`, `sched_wake_up_idle`, `sched_min_task_util_for_*`.
- **Trazado:** tracefs expone el grupo `schedwalt` con eventos: `waltgov_next_freq`, `waltgov_util_update`, `sched_compute_energy`, `sched_update_task_ravg`, `sched_update_task_ravg_mini`, `sched_update_history`, `sched_update_pred_demand`, `sched_task_util`, `sched_cpu_util`, `sched_ravg_window_change`, `sched_find_best_target`, `sched_enq_deq_task`, `sched_set_boost`, `sched_set_preferred_cluster`, `sched_task_handler`, `update_cpu_capacity`, `update_task_capacity`, `walt_window_rollover`, `walt_lb_cpu_util`, `walt_find_busiest_queue`, `walt_newidle_balance`, `walt_oscillate`, `sched_overutilized`, `sched_freq_uncap`, `sched_load_to_gov`, `core_ctl_*`, `halt_cpus`, `ipc_freq`, `metis_choose_cpu`, `sched_boost_bus_dcvs`, `sched_busy_hyst_time`, `sched_cgroup_attach`, `sched_migration_update_sum`, `sched_get_nr_running_avg`, `sched_get_task_cpu_cycles`, `sched_load_sync_settings`, `sched_rt_find_lowest_rq`, `sched_select_task_rt`, `sched_yielder`, `sched_pipeline_*`, `walt_cfs_*`, `walt_active_load_balance`, `walt_nohz_balance_kick`.
- `sched_compute_energy` y `sched_update_pred_demand` en el grupo WALT sugieren que WALT integra su propio cálculo de energía/predicción de demanda (coherente con EAS asistido por WALT). No se pudo leer su contenido por falta de permisos de trazado (`trace` es escribible por `shell` pero `current_tracer` no; no se intentó modificar nada).
- Otros módulos relacionados cargados: `sched_penalty`, `vip_sched`, `rtg`, `mist`, `qos_sched`, `perf_helper`, `perf_actuator`.

### 5.2 Qué se puede afirmar y qué no

- **Observado:** WALT es el scheduler/gobernador activo; existe una superficie amplia de tuning (valores no visibles); hay eventos de trazado WALT y un gobernador WALT (`waltgov_next_freq`, `waltgov_util_update`).
- **No observado:** valores concretos de `sched_upmigrate`/`downmigrate`, ventana ravg, thresholds de boost, política de ventana, etc. No se debe asumir que los defaults de Qualcomm estén activos: Xiaomi (`sys_miui_power_enhance`, `sched_pipeline*`) y perfmgr pueden cambiarlos en runtime.
- **Hipótesis de diseño (a validar con root):** WALT usa una ventana deslizante de demanda por tarea (suma de running time con pesos por frecuencia), decide migración up/down entre clústeres y alimenta al gobernador `walt` con la utilización agregada por clúster; los boosts de input/powerkey suben frecuencia y/o `sched_boost` temporalmente.

---

## 6. Energy Model, EAS y UCLAMP

### 6.1 Evidencia observada

- `sched_energy_aware`, `sched_util_clamp_min`, `sched_util_clamp_max`, `sched_util_clamp_min_rt_default`, `sched_pelt_multiplier` existen en `/proc/sys/kernel/`, pero **los 5 devolvieron Permission denied** a `shell`. El cmdline fija `sysctl.kernel.sched_pelt_multiplier=4`.
- No se encontró ninguna ruta de Energy Model legible en sysfs (`find /sys -iname "*energy*"` solo devolvió `tracing/events/schedwalt/sched_compute_energy` y rutas de devlink). En kernels GKI el EM se registra vía `em_dev_register_perf_domain()` desde `qcom-cpufreq-hw` y se publica en debugfs (`/sys/kernel/debug/energy_model`), que aquí está vacío/no montado para `shell`.
- `cpu_capacity`: 569 (cpu0-1), 852 (cpu2-4), 792 (cpu5-6), 1024 (cpu7). Es la única información de EM/capacidad legible directamente. `update_cpu_capacity` es evento WALT, lo que indica que WALT actualiza capacidades por clúster/CPU.
- **UCLAMP en cgroups CPU (`/dev/cpuctl/*`)** — observado:

| cgroup | `cpu.shares` | `cpu.uclamp.min` | `cpu.uclamp.max` | `cpu.idle` |
|--------|--------------|------------------|------------------|------------|
| top-app | 5120 | 0.00 | max | 0 |
| foreground | 4096 | 0.00 | max | 0 |
| camera-daemon | 4096 | 0.00 | max | 0 |
| nnapi-hal | 1024 | **1.00** | max | 0 |
| audio, background, dex2oat, display, foreground_window, scroff-bghighload, system, system-background, touch, rt, camera-inhibit | 1024 | 0.00 | max | 0 |

- Además cada cgroup expone `cpu.uclamp.latency_sensitive`. No se observan valores movidos de `uclamp.min`/`max` en el momento de la captura salvo `nnapi-hal` con `min=1.00` (probablemente política de HAL NPU para latencia).
- No hay acceso a `uclamp` por tarea de `shell` (no se inspeccionaron `/proc/<pid>/sched` por restricciones de SELinux/permisos; no se intentó escalar privilegios).

### 6.2 Lectura de diseño

- La presencia de `sched_em_inflate_pct`/`sched_em_inflate_thres` en `/proc/sys/walt` indica que Xiaomi/Qualcomm **modifican el Energy Model en runtime** (inflado de costos energéticos para sesgar migraciones hacia clústeres más eficientes o evitar over-utilización de los grandes).
- El EM real (pares frecuencia↔potencia por OPP y estado idle) **no es visible sin root**; los valores de capacidad 569/852/792/1024 sí permiten aproximar el rendimiento relativo, pero no el consumo.
- Para Saildroid: EAS en mainline necesita un EM en device-tree (`operating-points-v2` con `dynamic-power-coefficient` o tabla `energy-costs`). Android/Qualcomm lo aporta por firmware/registro dinámico del driver; habrá que **definir un EM propio calibrado** con mediciones reales (INA/power supply), no copiar el de Android.

---

## 7. CPU idle, PSCI y estados de suspensión

### 7.1 Driver y gobernador

- `current_driver = psci_idle`; `current_governor = qcom-cpu-lpm`; disponibles: `menu teo qcom-cpu-lpm`. No se cambió el gobernador.
- Módulos cargados relacionados: `qcom_lpm`, `cpuidle`, `qcom_cpuss_sleep_stats`, `qcom_cpuss_sleep_stats_v4`, `cpu_hotplug`. Directorio `/sys/devices/system/cpu/qcom_lpm/{cluster-pd,parameters}` existe (vacío para `shell`).
- Eventos tracefs disponibles: `cluster_lpm`, `qcom_lpm`, `power`, `cpu_idle`/`cpuhp` (grupos listados), `thermal`/`thermal_pressure`, `schedwalt/halt_cpus`, etc.

### 7.2 Estados observados por CPU (latencia/residencia en µs; uso/tiempo acumulados)

| CPU | Estado | Nombre | latency | residency | usage | time (µs) | disable |
|-----|--------|--------|---------|-----------|-------|-----------|---------|
| cpu0 | state0 | WFI | 1 | 1 | 17.218.705 | 45.022.438.600 | 0 |
| cpu0 | state1 | gold-cluster0-c | 1500 | 4011 | 291.730 | 1.670.093.509 | 0 |
| cpu0 | state2 | gold-cluster0-c | 1600 | 7951 | 2.085.242 | 74.712.944.644 | 0 |
| cpu2 | state0 | WFI | 1 | 1 | 2.148.907 | 4.410.886.205 | 0 |
| cpu2 | state1 | gold-cluster1-c | 1500 | 4011 | 16.372 | 79.722.784 | 0 |
| cpu2 | state2 | gold-cluster1-c | 1600 | 7951 | 324.341 | 128.805.315.926 | 0 |
| cpu5 | state0 | WFI | 1 | 1 | 4.390.893 | 7.387.683.782 | 0 |
| cpu5 | state1 | gold-cluster2-c | 1500 | 4011 | 25.371 | 117.808.895 | 0 |
| cpu5 | state2 | gold-cluster2-c | 1600 | 7951 | 653.918 | 123.890.196.734 | 0 |
| cpu7 | state0 | WFI | 1 | 1 | 1.469.670 | 1.555.257.655 | 0 |
| cpu7 | state1 | gold-plus-c3 | 1650 | 6230 | 700 | 2.973.579 | 0 |
| cpu7 | state2 | gold-plus-clust | 1850 | 7480 | 86.529 | 132.412.489.285 | 0 |

- **Observaciones:** el estado más profundo por clúster (`state2`, power-collapse/rail-pc) acumula mucho más tiempo que `state1` (que parece "clúster clock-gated/pc" de menor residencia). En cpu7 (X4) el estado profundo se llama `gold-plus-clust` y tiene latencias algo mayores (1850/7480 µs). La nomenclatura "gold-clusterN-c" sugiere idle controlado por el firmware/CPC de Qualcomm (cluster power collapse) con jerarquía WFI → pc → rail-pc.
- La relación residencia/latencia: solo merece la pena entrar en `state2` si el idle previsto supera ~8 ms; `state1` ~4 ms; WFI siempre. `qcom-cpu-lpm` es el que decide usando el tiempo hasta el siguiente timer (y probablemente `qcom_lpm/parameters`, no legible).

### 7.3 Suspensión del sistema

- `/sys/power/state`, `mem_sleep`, `wakeup_count`, `wake_lock`, `wake_unlock`, `suspend_stats/*`, `pm_qos_params`, `wakeup_sources` (vía debugfs) están **Permission denied** para `shell`.
- `/sys/power/` muestra la estructura completa (incluye `mem_sleep`, `suspend_stats`, `wakeup_count`, `pm_wakeup_irq`, etc.) pero todos los nodos tienen modo `-?????????` para `shell`.
- `dumpsys power` sí aporta evidencia de suspensión a nivel Android:
  - `mWakefulness=Awake`, `mUseAutoSuspend=true`, `mHalAutoSuspendModeEnabled=false`, `mHalInteractiveModeEnabled=true`.
  - `mLastSleepTime=119256307 (15429769 ms atrás)` con `mLastSleepReason=timeout` (la pantalla se apagó por timeout hace ~4.3 h); despertó hace ~26.9 min (`mLastWakeTime=133073634`, 1612442 ms antes de la lectura).
  - `mLastSleepReason`/`mWakefulness` indican que el dispositivo sí entra en Doze/suspensión de pantalla; no hay evidencia directa de tiempo en `mem` (deep) sin `suspend_stats`/`dmesg`.
- **Recomendación de investigación con root:** leer `/sys/power/state`, `mem_sleep`, `suspend_stats` (success/fail counts y last_failed_dev), `/sys/kernel/debug/wakeup_sources` (tiempos activos/max por wakelock), `dmesg | grep -iE "suspend|resume|psci|cpuidle"`, y `/sys/kernel/debug/qcom_lpm*` si existe.

---

## 8. Afinidad de procesos, cpusets y cgroups

### 8.1 Jerarquías montadas

- `cgroup_disable=pressure` en cmdline; `memory_recursiveprot` en cgroup2.
- Montajes observados:
  - `cgroup2` en `/sys/fs/cgroup` (`rw,nosuid,nodev,noexec,relatime,memory_recursiveprot`).
  - `cpuset` v1 en `/dev/cpuset` (`noprefix,cpuset_v2_mode`).
  - `cpu` (cpuctl) en `/dev/cpuctl`.
  - `blkio` en `/dev/blkio`, `memory` en `/dev/memcg`.
- `/proc/cgroups`: `cpuset` (hier 3, 19 cgroups), `cpu` (hier 2, 24), `cpuacct` (0, 358), `blkio` (1, 6), `memory` (4, 100), `freezer`, `net_prio`; `enabled=1` en todos menos los que no listan.

### 8.2 Cpusets (`/dev/cpuset/*/cpus`)

| Cpuset | CPUs |
|--------|------|
| `audio-app` | 0-7 |
| `background` | 0-1,5-6 |
| `camera-daemon` | 0-7 |
| `foreground` | 0-7 |
| `foreground_window` | 0-7 |
| `l-background` | 0-1 |
| `misf` | 4-7 |
| `restricted` | 0-7 |
| `system-background` | 0-1,5-6 |
| `top-app` | 0-7 |
| raíz | 0-7 |

- **Lectura:** las tareas de fondo se confinan a **cpu0-1 + cpu5-6** (A720 de 2.0 y 2.8 GHz) y `l-background` (low background) solo a cpu0-1; el prime cpu7 y el clúster 3.01 GHz (cpu2-4) quedan disponibles para `top-app`/`foreground`/cámara/audio. `misf` usa cpu4-7 (probablemente para tareas "misfit" o de render). Esto es una política de ahorro **ortogonal** al scheduler: reduce el conjunto de CPUs donde EAS/WALT puede colocar tareas de fondo.
- No se leyó `effective_cpus` ni `cpuset.mems` (no crítico); `cpus` es la configuración solicitada.

### 8.3 cpuctl y pesos

- Además de la tabla de `shares`/`uclamp` de §6.1: `top-app=5120`, `foreground=4096`, `camera-daemon=4096`, resto `1024`. La presencia de `cpu.uclamp.*` en `/dev/cpuctl` confirma que **Android/userspace usa uclamp por cgroup** para señalizar preferencias de rendimiento (top-app recibe más CPU por shares, no por uclamp en esta captura).
- `rt` cgroup presente (tareas RT).

### 8.4 Afinidad observada y transiciones de cgroup de vendor

- `system_server` (pid 1803) y `surfaceflinger` pid 2168: `Cpus_allowed_list: 0-7`.
- `vendor.qti.hardware.display.composer-service` (pid 1948): `Cpus_allowed_list: 0-1,5-6` (mismo conjunto que `background`/`system-background`; sugiere que heredó/está en un cpuset restringido, o bien `taskset`/cpuset de display).
- El `.rc` de `perf2-hal` define transiciones por propiedades:
  - `vendor.change.cgroup=fg`: escribe pid en `/dev/cpuset/foreground/tasks`, `/dev/cpuctl/foreground/tasks` y fija `/proc/<pid>/timerslack_ns = 50000` (50 µs).
  - `vendor.change.cgroup=bg`: `/dev/blkio/background/tasks`, `/dev/cpuctl/background/tasks`, `timerslack_ns=40000000` (40 ms).
  - `vendor.change.cgroup=def`: tareas raíz y `timerslack_ns=50000`.
- **Implicación:** además de afinidad y peso, el HAL `perf2` ajusta **timer slack** según primer plano/fondo (40 ms en background reduce despertares por timers; 50 µs en foreground mejora latencia). Es una técnica barata y replicable en Saildroid (systemd/daemon que ajuste `PR_SET_TIMERSLACK` o `/proc/pid/timerslack_ns`).

---

## 9. Power HAL, PowerHint y servicios energéticos Qualcomm/Xiaomi

### 9.1 Servicios y procesos observados

- HAL Android: `android.hardware.power.IPower/default` (servicio 64); `android.hardware.thermal.IThermal/default` (71); `android.hardware.health.IHealth/default` (55); `android.hardware.sensors.ISensors/default` (69). `dumpsys android.hardware.power.IPower/default` falló con `FAILED_TRANSACTION`; `lshal` no devolvió salida utilizable desde `shell` en esta ventana.
- Procesos nativos:
  - `vendor.power` = `/vendor/bin/hw/android.hardware.power-service` (usuario `system`, grupo `system`, rc `class hal`).
  - `poweropt-service` = `/vendor/bin/poweropt-service` (usuario `system`, `class hal`).
  - `vendor.qti.hardware.perf2-hal-service` (usuario **root**, grupo root/system/readproc/oem_2907, AIDL `vendor.qti.hardware.perf2`).
  - `vendor.xiaomi.hardware.miperf2-service` (root), `vendor.xiaomi.hardware.uniperf-service` (root, `SYS_NICE`), `vendor.xiaomi.hardware.mimd2-service`.
  - `android.hardware.thermal-service.qti` (root), `mi_thermald` (`/system/vendor/bin/mi_thermald`, root, se lanza en `on charger` y `on boot`).
- Servicios Android/Xiaomi en `service list`: `SchedBoostService`, `ProcessManager [miui.IProcessManager]`, `greezer [miui.greeze.IGreezeManager]`, `game [android.app.IGameManagerService]`, `batterystats`, `battery`, `batteryproperties`, `displayfeature [miui.hardware.display.IDisplayFeatureManager]`, `display.smomoservice`, `dpmservice [com.qti.dpm.IDpmServiceApi]`, `MimotionModeService`, `aipolicy`, `mi.radio.extphone`, etc.

### 9.2 Configuración legible

- `/vendor/etc/powerhint.xml` (196.885 bytes): **154 `<Config>`**; targets declarados: `sun` (51), `tuna` (60), `sun,tuna` (16), `sun, tuna` (1), `kera` (22). **No aparece `yupei`** como target; el dispositivo es platform `sun`, por lo que presumiblemente se aplica el conjunto `sun`. IDs de ejemplo comentados: `0x1203` (video encode 30 fps), `0x1206` (sustained performance), `0x1207` (VR), `0x1301` (VR sustained), `0x130A` (QVR level cpu1 gpu1: describe límites de frecuencia CPU/GPU y "Min Big CPUs 3 / Min Prime CPUs 1 / Indefinite Duration"). Los `Resources` son pares opcode/valor (p. ej. `0x40800000, 0x386, ...`).
- `/vendor/etc/perf/`: `perfboostsconfig.xml` (153 KB, `BoostConfigs` con `PerfBoost`: app launch, SCHEDBOOST, `CPUBOOST_MAX_FREQ`, `CPUBOOST_MIN_FREQ`, `CPU_LLCC`, etc.), `perfboostselection.xml` (14 KB), `perfconfigstore.xml`, `commonresourceconfigs.xml`, `targetresourceconfigs.xml`, `targetconfig.xml`, `thermal-boost.conf` (4.9 KB), `thermalbreakboostconfig.xml` (6.2 KB), `qape*`, `factorsconfig.xml`, `*sysnodesconfigs.xml`.
- `/vendor/etc/pwr/`: `PowerFeatureConfig.xml`, `GamePowerOptFeature.xml`, `OffScreenPowerOptFeature.xml`, `PSMPowerOptFeature.xml`, `VideoPowerOptFeature.xml`, `CameraPowerOptFeature.xml` (configuración de `poweropt-service`).
- `/vendor/etc/display/thermallevel_to_fps.xml`: niveles térmicos → FPS: nivel 1-2→144, 3-4→120, 5-7→90, 8-10→60 (dispositivo "version 1"); otro perfil "version 2" 60/40/30.
- `/vendor/etc/thermald-devices.conf` (4.188 bytes, legible): define dispositivos de `mi_thermald` con `cooling_name`/`path`/`def_target`/`select_higher`, por ejemplo `gpu`, `battery`, `backlight-clone` (path `brightness0-clone`), `temp_state` (`/sys/class/thermal/thermal_message/temp_state`), `wireless_charge` (`/sys/class/xm_power/charger/charger_thermal/wireless_ctrl_limit`), `mag_wireless_charge`, `thermal_fcc_override` (`wired_chg_curr` def 22000000), `thermal_fcc_override2`, `modem_limit`.
- `/vendor/etc/thermal-engine.conf`: comentario "# File empty by default" (no se usa thermal-engine v2; `init_thermal-engine-v2.rc` está todo comentado).
- `/vendor/etc/thermal-map.conf`: **contenido binario/ofuscado** (no texto legible; no se interpreta).
- `/sys/class/xm_power/`: interfaz Xiaomi de power/charging accesible en listado (`battery`, `charge_log`, `charger`, `cp_master`, `fg_master`, `fuelgauge`, `hw_monitor`, `mca_event`, `typec`, `wireless_master`, …); los valores no se leyeron sistemáticamente (algunos pueden ser root-only); `xm_power` confirma que Xiaomi añade su propia capa de gestión de carga/batería sobre Qualcomm (`mca_*`, `bq27z561`, `sc8581`, etc. en `/proc/modules`).
- Módulos de plataforma observados en `/proc/modules` (623 módulos): `perfmgr`, `msm_performance`, `sched_walt`, `sched_penalty`, `perf_helper`, `perf_actuator`, `qcom_lpm`, `qcom_cpufreq_hw`, `qcom_cpufreq_hw_debug`, `qcom_cpufreq_thermal`, `qcom_cpuss_sleep_stats_v4`, `governor_msm_adreno_tz`, `governor_gpubw_mon`, `msm_kgsl`, `bcl_pmic5`, `bcl_soc`, `ddr_cdev`, `qti_devfreq_cdev`, `qti_cpufreq_cdev`, `qti_thermal_vendor_hooks`, `mi_thermal_interface`, `mca_*` (batería/carga), `max31760_fan`, `mi_reclaim`, `mi_mempool`, `migt`, `vip_sched`, `rtg`, `qos_sched`, `qnoc_qos`, `gh_rm_booster`, etc.
- `/sys/kernel/msm_performance/parameters/{cpu_max_freq,cpu_min_freq,core_ctl_register,inst,evnt_gplaf_pid}` existen; lectura denegada.

### 9.3 Modelo funcional (hipótesis basada en nombres/configuración)

1. Apps/framework → `PowerManagerService` → `android.hardware.power.IPower` (`vendor.power`, usuario system) → Qualcomm `powerhint.xml`/HAL + Xiaomi `poweropt-service`/`miperf2`/`uniperf` (root) → nodos `msm_performance`, `perfmgr` (sysfs de límites de frecuencia/uclamp), `core_ctl`, `input_boost` y `sched_boost` de WALT.
2. `perf2-hal` (root) aplica boosts de arranque de app y transiciones de cgroup/timer slack (fg/bg/def). `poweropt-service` aplica features por escenario (juego, vídeo, cámara, offscreen, PSM).
3. `mi_thermald` (root) lee zonas térmicas y actúa sobre cooling devices y nodos `xm_power` (carga, backlight, GPU, modem, FPS vía `display-fps`).
4. `SchedBoostService` y `ProcessManager`/`greezer` (Xiaomi) parecen complementar el control de primer plano y congelación/prioridad de procesos.

No se pudo verificar en runtime qué PowerHints concretos estaban activos (la HAL devolvió error de transacción y `powerhint` no se puede leer desde `shell` sin root), ni los valores actuales de `msm_performance`/`perfmgr`. Queda como trabajo con root.

---

## 10. GPU Adreno, devfreq y runtime power management

### 10.1 Observado

- Modelo: **Adreno 825** (GLES `Qualcomm, Adreno (TM) 825`, `OpenGL ES 3.2 V@0800.75.1`, Vulkan listado como `adreno`). 6 zonas térmicas GPU (`gpu-0`…`gpu-5`) y nodos de thermal cooling `kgsl` (max 10), `gpu` (max 10).
- Plataforma KGSL en `/sys/devices/platform/soc/3d00000.qcom,kgsl-3d0` con `devfreq/3d00000.qcom,kgsl-3d0/`; módulos `msm_kgsl`, `governor_msm_adreno_tz` (gobernador térmico Adreno), `governor_gpubw_mon` (monitor de ancho de banda GPU), `gpu_mem`, `adreno_dispatch_job`.
- **Restringido para `shell`:** `/sys/class/kgsl` y `/sys/class/kgsl/kgsl-3d0` → Permission denied; `/sys/kernel/gpu/{gpu_busy,gpu_clock,gpu_freq_table,gpu_max_clock,gpu_min_clock,gpu_model,gpu_tmu}` → Permission denied (los 7 existen); el directorio devfreq de KGSL → Permission denied.
- `dumpsys SurfaceFlinger` mostró `GPU missed frame count: 6493`, `Skia's GPU caches (context, 195.56 MiB limit)`, y GLES de Adreno.
- IRQ: `kgsl`/`gpu` no aparecen entre las IRQ principales; sí `msm_drm` (551.985), `qcom_mcq-esi` (ITS-MSI, ~1.44M/1.13M/0.98M…), `hfi`, `msm-vidc`.
- Devfreq general (`/sys/class/devfreq`) es Permission denied para `shell`; el único devfreq localizado en `/sys/devices` fue el de KGSL (también denegado).

### 10.2 Runtime PM y gobernador

- No se puede leer `control`/`runtime_status`/`runtime_usage` de KGSL sin root. Por los módulos presentes (`governor_msm_adreno_tz`, `gpubw_mon`, `kgsl_hwsched`/`kgsl-events` threads en `ps`), el esquema esperado es: GPU con **scheduler por hardware** (`kgsl_hwsched`), DVFS por `devfreq` con gobernador que combina carga y temperatura (`msm_adreno_tz`) y acoplamiento con ancho de banda (DDR/bus) vía `gpubw_mon` / interconnect `3d00000.qcom,kgsl-3d0` → `24100000.interconnect`. Esto es **hipótesis de diseño estándar Qualcomm**; los valores concretos de frecuencias GPU y niveles de potencia no son accesibles sin root.
- Para Saildroid: el driver mainline `msm`/`adreno` (freedreno) expone `devfreq` y `gpu` sysfs con gobernadores `simple_ondemand`/`msm-adreno-tz`; será necesario portar DTS de `3d00000.qcom,kgsl-3d0`, OPPs GPU y el nodo interconnect. Los OPPs GPU reales habrá que extraerlos con root o del firmware/DTS downstream.

---

## 11. DVFS de memoria/bus (DDR, L3, LLCC) y QoS

- Ruta legible: `/sys/devices/system/cpu/bus_dcvs/{DDR,DDRQOS,L3,LLCC,memlat_settings}`. Observado:

| Recurso | `cur_freq` (kHz/MHz) | `hw_min` | `hw_max` | `boost_freq` | Frecuencias disponibles |
|---------|----------------------|----------|----------|--------------|--------------------------|
| DDR | **Permission denied** | 547000 | 4761600 | 547000 | 547000 1353600 1555200 1708000 2092800 2736000 3187200 3686400 4224000 4761600 |
| DDRQOS | 0 | 0 | 1 | 0 | 0 1 |
| L3 | 1804800 | 364800 | 1804800 | 364800 | 364800 518400 614400 806400 902400 998400 1094400 1209600 1344000 1497600 1593600 1804800 |
| LLCC | 806000 | 350000 | 1211200 | 350000 | 350000 533000 600000 806000 933000 1066000 1211200 |

- `DDR/memlat` y subdirectorios `soc:qcom,memlat:ddr:{silver,prime,prime-latfloor,gold-compute}` existen (monitorización de latencia de memoria por clúster; típico de Qualcomm para subir DDR cuando aumenta la latencia medida). `memlat_settings`: `cpucp_sample_ms`, `sample_ms`, `hlos_cpucp_offset`, `cpucp_log_level`, `flush_cpucp_log`.
- IRQ `240b7400.qcom,bwmon-llcc` (1.33M) y `24091000.qcom,bwmon-ddr` (0.424M) confirman monitores de ancho de banda activos.
- **Hipótesis:** el escalado de DDR lo gobierna el firmware CPUCp/`qcom,memlat` + `bus_dcvs` (votación desde CPU/GPU/NPU); L3/LLCC/DDRQOS se ajustan por votos de consumidores vía interconnect (`qnoc_qos`, `24100000.interconnect`). No se observó `cur_freq` de DDR por restricción.

---

## 12. Gestión térmica

- `/sys/class/thermal`: 45+ zonas. Ejemplos observados (m°C salvo indicación): `aoss-0` 42400, `cpu-2-0-0` 52000, `cpu-2-0-1` 62000, `cpu-2-0-2` 58800, `cpu-1-0-0` 52000, `cpu-1-2-0` 46900, `cpu-1-2-1` 48100, `cpu-1-3-0` 47300, `cpu-1-3-1` 47700, `cpu-1-4-0` 48100, `cpu-1-4-1` 47700, `cpu-0-0-0` 49700, `cpu-0-1-0` 50100, `aoss-2` 45700, `camera-0/1` 46500/44200, `video` 44600, `ddr-0` 45000, `gpu-0..5` 43000–45000, `nsphvx-0/1` 49300/50100, `nsphmx-0/1` 46100/46500, `aoss-3` 48000, `mdmss-0..3` 43600–44400, `pmxr2230-bcl-lvl0..2` 0, `vbat` 3986 (mV), `pm7550ba-ibat-lvl0/1` 2343/2250 (mA), más zonas `ambient_sensor*`, `board_sensor*`, `boost`, etc. en `/sys/class/thermal/thermal_message` (listado visto).
- `dumpsys thermalservice`: `Thermal Status: 0` (normal); temperaturas HAL: battery 36.0 °C, CPU0-7 43–51.7 °C (CPU7 47.6, CPU5 48.5, CPU0 51.7), GPU0-5 42.2–43.8 °C, skin 40.9 °C, socd 30.0 °C, vbat 3986 mV, ibat 1.968 A, nsp0-4 ~43–45 °C. (En el primer muestreo previo, con más carga, CPU7 llegó a 76.4 °C; los sensores `cpu-2-*` y `cpu-1-*` corresponden a los clústeres grandes.)
- Cooling devices (44): `cpu-hotplug0..5`, `thermal-pause-*`/`pause-cpuN` (pause de cpu0-7), `cpufreq-cpu{0,2,5,7}` (max 14/22/20/22), `cpu-cluster{0..3}` (max 14/22/20/22), `ufs` (max 2), `battery` (max 16, cur 6), `display-fps` (max 16), `kgsl` (max 10), `panel0-backlight` (max 255, cur 255), `gpu` (max 10, cur 1), `cdsp_hw` (max 1), `cdsp` (max 8, cur 3), `icnss_cdev1/2`.
- Trip points legibles al menos en `thermal_zone1` (`trip_point_0_temp=135000`); cada zona tiene `policy`, `mode`, `k_po/k_pu/k_i/k_d`, `cdev*`, `trip_point_*`, `sustainable_power`, `emul_temp`, etc. La política configurada (step_wise/power_allocator) no se leyó para todas; puede variar por zona.
- Gobernanza real: **`mi_thermald`** (root, `/system/vendor/bin/mi_thermald`) + HAL térmica Qualcomm (`android.hardware.thermal-service.qti`, root). `thermal-engine.conf` vacío y su rc comentado ⇒ thermal-engine v2 no se usa. `thermald-devices.conf` asocia dispositivos virtuales (GPU, battery, backlight-clone→`brightness0-clone`, charger, modem_limit, temp_state) al daemon Xiaomi. `thermal-map.conf` binario (probable tabla de niveles/mitigación propietaria).
- **No se modificó nada térmico** (ni `emul_temp`, ni cooling states, ni trip points).

---

## 13. Wakelocks, interrupciones y despertares de CPU

### 13.1 Wakelocks y suspend blockers (Android)

- `dumpsys power` → **Wake Locks: size=1**: `PARTIAL_WAKE_LOCK 'termux:service-wakelock'` adquirido hace ~1 d 12 h con `LONG` por `com.termux` (uid 10309, pid 8219). **Es la propia sesión de Termux/ADB la que mantiene el dispositivo despierto**; no es representativo del uso normal.
- **Suspend Blockers (5):** `PowerManagerService.WakeLocks` ref=1 (desde 12-13 12:41:58), `PowerManagerService.Display` ref=1 (holding display desde 12-15 00:41:14), `Booting` 0, `Broadcasts` 0, `WirelessChargerDetector` 0.
- `mWakeLockSummary=0x1`, `mHoldingWakeLockSuspendBlocker=true`, `mHoldingDisplaySuspendBlocker=true`.
- **No accesibles:** `/sys/power/wake_lock`, `wake_unlock`, `/sys/class/wakeup`, `wakeup_sources` (debugfs) y `dumpsys batterystats` no mostró la sección "Kernel Wakelocks" (salida vacía con el filtro usado; probablemente requiere otra invocación o está restringida). Con root: `cat /sys/kernel/debug/wakeup_sources` y `dumpsys batterystats` completos.

### 13.2 Interrupciones (instantánea acumulada; suma por IRQ en todas las CPU)

| Total | IRQ | Controlador/tipo | Nombre |
|-------|-----|------------------|--------|
| 27.034.436 | 11 | GICv3 27 Level | `arch_timer` |
| 22.985.532 | IPI0 | — | Rescheduling interrupts |
| 18.461.284 | IPI5 | — | IRQ work interrupts |
| 5.150.394 | IPI1 | — | Function call interrupts |
| 4.524.321 | 48 | GICv3 37 Level | `apps_rsc-drv-2` |
| 1.770.063 | 19 | GICv3 261 Level | `ipcc_0` |
| 1.696.379 | 369 | ipcc Edge | `glink-native-2` |
| 1.442.278 | 204 | ITS-pMSI Edge | `qcom_mcq-esi` |
| 1.334.881 | 299 | GICv3 Edge | `WLAN_CE_7` |
| 1.331.378 | 218 | GICv3 Level | `240b7400.qcom,bwmon-llcc` |
| 1.128.118 / 979.754 / 752.707 / 725.977 / 674.075 / 596.392 / 572.294 | 197/198/200/278/199/201/326 | ITS-pMSI / pmic_arb / GICv3 | `qcom_mcq-esi` (0-4), `adc-sdam0`, `hfi` |
| 551.985 | 362 | GICv3 Level | `msm_drm` |
| 423.890 | 219 | GICv3 Level | `24091000.qcom,bwmon-ddr` |
| 345.776 | 291 | GICv3 Level | `msm-vidc` |
| 342.406 | 207 | GICv3 Level | `gpi_dmaa00000_gpii0` |
| 177.044 | 247 | GICv3 Level | `msm_serial_geni0` |
| 156.433 | 365 | msmgpio Edge | `xiaomi_tp` |

- **Reparto por CPU de `arch_timer`:** CPU0 15.773.067; CPU1 3.938.931; CPU2 1.007.026; CPU3 867.758; CPU4 679.293; CPU5 2.144.938; CPU6 2.282.110; CPU7 327.350. El clúster 0 (cpu0-1) concentra la mayoría de timers, coherente con `irqaffinity=0-1` en cmdline y con ser el clúster "eficiente"/de fondo.
- **IPI0 (rescheduling):** CPU0 7.142.713; CPU1 6.062.611; CPU2 1.438.136; CPU3 1.260.145; CPU4 1.182.816; CPU5 2.721.725; CPU6 2.811.159; CPU7 348.065. Son despertares inducidos por el propio scheduler/IPIs entre CPU; útiles para evaluar el coste de despertar clústeres grandes.
- Otras IRQ relevantes presentes en `/proc/interrupts`: `bcl-lvl0/1/2` y alarmas de temperatura PMIC (`qcom,temp-alarm`, `pm8550*`, `pmxr2230-temp-alarm`), `adc-sdam0/1`, `pm8xxx_rtc_alarm`, `flash_*`, `arm-pmu` (0), `gunyah_rm_tx/rx`, `llcc_ecc`, `ipcc_*`, `qcom_cpucp` (33), `arm_mem_timer`, etc. `irqaffinity=0-1` en cmdline afecta a la afinidad por defecto de IRQs; no se leyeron `/proc/irq/*/smp_affinity` individuales (accesibles probablemente; pendiente de ampliar).
- **Otras fuentes de despertar:** `/proc/stat` muestra `ctxt=117.844.389` y tiempos por CPU (user/nice/sys/idle/iowait/irq/softirq/steal); `intr=94.400.203` total. `loadavg=7.29 5.74 4.67` bajo la carga de la captura.

---

## 14. Pantalla, brillo y frecuencia de refresco

- **Resolución:** física 2136×3200; override 2880×4320 (`wm size`); panel `p82_42_02_0a_dualdsi_dsc_vid` dual-DSI con DSC, `oled_wp=777e7d`, build `Pff`.
- **Modos de pantalla (SurfaceFlinger):** 120 Hz (id 0), 144 Hz (id 1), 90 Hz (id 2), 60 Hz (id 3), 50 Hz (id 4), 48 Hz (id 5), 30 Hz (id 6); todos 3200×2136, dpi ~340×332.
- **Modo activo:** id 3 = **60 Hz** (`activeModeId=3`, `vsyncRate=60.00 Hz`), con `displayManagerPolicy` `defaultModeId=3`, `render=[0,60]`, `appRequest render=[0,60]`; `isModeChangePending=false`. `dumpsys display` confirma `mActiveSfDisplayMode` id 3 / `mActiveModeId=4` (numeración DisplayManager), rango render 0–60. Los modos 90/120/144 existen como `supportedRefreshRates` y modos alternativos (cambio por app/ajustes).
- `Display Brightness=0.4581`, `SdrBrightness=0.4581`, `mBrightnessState=0.4581` (`brightnessMinimum 0.001709819`, `brightnessMaximum 1.0`, `brightnessDefault 0.074743524`). Escala típica Android (no linealidad real del panel no accesible; `panel0-backlight` es cooling device con cur=max=255).
- **FPS y temperatura:** `/vendor/etc/display/thermallevel_to_fps.xml` reduce la tasa ante niveles térmicos altos (144→120→90→60 según nivel). `display-fps` es un cooling device (max 16) controlado por `mi_thermald`/thermal HAL. `debug.sf.*` hay propiedades de depuración; no se tocaron.
- **Backlight/panel:** `/sys/class/backlight/panel0-backlight` existe pero el glob de lectura no encontró `brightness`/`max_brightness` legibles (posiblemente denegados o ruta distinta); brillo efectivo se leyó por `dumpsys display`. `/sys/class/drm/card0*` y `card0-DSI-1` enumeran conectores/CRTCs; `sde-conn-2-DSI-1`.
- **Refresh dinámico:** `vrrConfig=N/A` en todos los modos ⇒ no hay VRR LTPO clásico expuesto en esta versión; el ahorro por frame rate se hace seleccionando modo 60/48/30/50 Hz (y `render` acotado a 60 en la política activa). El cambio 120/144 Hz sería manual/por app.
- **Doze/AOD:** `mDozeAfterScreenOff=true`, `mAlwaysOnEnabled=false`, `mIsFullAod=false`, `mDozeScreenStateOverrideFromDreamManager=0`; `mIsPowerSaveModeEnabled=false`, `mIsPowerSuperSaveModeEnabled=false`, `mLightDeviceIdleMode=false`, `mDeviceIdleMode=false`. `dumpsys power` "Battery saving stats" (desde arranque): pantalla no interactiva/no-doze 24 min ~17 mAh (41.5 mAh/h); interactivo 184 min ~1946 mAh (632.7 mAh/h); deep no-interactivo 581 min ~178 mAh (18.4 mAh/h); deep interactivo 0; light 0.
- **DeviceIdle/Doze:** `dumpsys deviceidle` muestra parámetros estándar AOSP (`light_after_inactive_to=4m`, `light_idle_to=5m`, `inactive_to=15s`, `idle_after_inactive_to=15s`, etc.) más flags `remove_idle_location=true`. No se modificó.

---

## 15. Matriz de accesibilidad (sin root, uid 2000)

### 15.1 Legible y verificado

- `/proc/cpuinfo`, `/proc/cmdline`, `/proc/version`, `/proc/stat`, `/proc/loadavg`, `/proc/interrupts`, `/proc/modules`, `/proc/cgroups`.
- `/sys/devices/system/cpu/cpu*/{topology,regs,cpufreq,cpuidle,cpu_capacity,core_ctl,dcvsh_freq_limit}`; `cpufreq/policy*/{*}` (OPPs, gobernador, cur/min/max, stats, time_in_state policy0); `cpuidle/{current_driver,current_governor,available_governors}`.
- `/sys/devices/system/cpu/bus_dcvs/{DDR,DDRQOS,L3,LLCC,memlat_settings}` (DDR `cur_freq` no).
- `/dev/cpuset/*/cpus`; `/dev/cpuctl/*/{cpu.shares,cpu.uclamp.*,cpu.idle}`.
- `/sys/class/thermal/thermal_zone*` (type/temp) y `cooling_device*`; `dumpsys thermalservice`.
- `dumpsys power` (estado, wake locks, suspend blockers, battery saving stats, doze), `dumpsys battery`, `dumpsys deviceidle`, `dumpsys display`, `dumpsys SurfaceFlinger`, `dumpsys cpuinfo`.
- `getprop`, `service list`, `ps -A`, `lshal` (sin salida útil), `wm size`.
- Archivos de configuración: `/vendor/etc/powerhint.xml`, `/vendor/etc/perf/*`, `/vendor/etc/pwr/*`, `/vendor/etc/display/thermallevel_to_fps.xml`, `/vendor/etc/thermald-devices.conf`, `/vendor/etc/thermal-engine.conf`, `/vendor/etc/init/*.rc` relevantes.
- Listados de `/sys/kernel/tracing/events/*` y `/sys/kernel/tracing/events/schedwalt/*` (solo nombres; valores/`current_tracer` denegados).

### 15.2 Restringido (Permission denied para `shell`, sin root)

| Área | Rutas / interfaces | Motivo observado |
|------|--------------------|------------------|
| Parámetros WALT | `/proc/sys/walt/*` (valores), `cluster0..3`, `input_boost/*`, `/sys/module/sched_walt/parameters/*` | Permission denied aunque el directorio se liste |
| Scheduler global | `/proc/sys/kernel/sched_energy_aware`, `sched_util_clamp_*`, `sched_pelt_multiplier` | Permission denied |
| Suspensión/wakelocks kernel | `/sys/power/{state,mem_sleep,wakeup_count,wake_lock,wake_unlock,suspend_stats}`, `/sys/class/wakeup`, `/sys/kernel/debug/wakeup_sources` | Permission denied / debugfs no montado para shell |
| PSI | `/proc/pressure/*` | Permission denied (+ `cgroup_disable=pressure`) |
| Energía/EM | `debugfs/energy_model`, tablas EM, `sched_compute_energy` (solo nombre) | debugfs vacío / tracefs restringido |
| CPU freq/voltajes | `msm_performance/parameters/*`, `perfmgr*`, `/sys/module/perfmgr/*`, `qcom_cpufreq_hw` debug, voltajes OPP | Permission denied / no expuestos |
| GPU | `/sys/class/kgsl*`, `/sys/kernel/gpu/*`, devfreq KGSL, `governor_msm_adreno_tz` datos | Permission denied |
| Devfreq general | `/sys/class/devfreq/*` | Permission denied |
| Batería/carga Xiaomi | gran parte de `/sys/class/power_supply/*` (battery/usb/wireless sin nodos legibles), valores de `/sys/class/xm_power/*` no verificados | Restricciones de permisos/owner |
| Trazado | `current_tracer`, `available_tracers`, `trace` no verificable para lectura | Permission denied |
| Thermal | `emul_temp`, trip points/estados internos no todos legibles; `thermal-map.conf` binario | Permisos / formato ofuscado |
| Dmesg/logcat kernel | `dmesg` (no probado con éxito), `logcat -b kernel` | Restringido típico Android |
| HAL Power | `dumpsys android.hardware.power.IPower/default` | `FAILED_TRANSACTION` |

### 15.3 No intentado / fuera de alcance

- No se intentó root, `su`, desbloqueo de bootloader, montaje de debugfs, escritura en ningún nodo, cambios de gobernador, parada/arranque de servicios, ni modificación de propiedades. No se ejecutaron pruebas de estrés ni de suspensión forzada.

---

## 16. Qué investigar cuando tengamos root

1. **WALT y scheduler**
   - Volcar todos los valores de `/proc/sys/walt/*` y por clúster (`cluster0..3`, `smart_freq`, `input_boost`), antes y después de interactuar con la pantalla.
   - `cat /proc/sys/kernel/sched_energy_aware sched_util_clamp_* sched_pelt_multiplier`; `/proc/sched_debug` si existe con root.
   - Trazas con `tracefs`: activar `schedwalt/*` (`waltgov_next_freq`, `sched_compute_energy`, `sched_update_task_ravg`, `sched_find_best_target`, `update_cpu_capacity`, `walt_overutilized`) y `sched/*`, `power/*`, `cpu_idle`, `devfreq`, `kgsl`, `thermal`. Medir transiciones de frecuencia y migraciones con cargas sintéticas (1 hilo, N hilos, vídeo, juego).
2. **Energy Model y EAS**
   - `/sys/kernel/debug/energy_model` (tabla por CPU/OPP: frecuencia, coste, potencia estática/dinámica); confirmar si es estático o inflado dinámicamente (`sched_em_inflate_pct`, `sched_em_inflate_thres`).
   - `dmesg | grep -iE "energy|em_|cpufreq|OSM|EPSS|CPR|speed_bin|fuse"` para binning y voltajes.
3. **DVFS y hardware**
   - `debugfs` de `qcom_cpufreq_hw`: OSM/EPSS, voltajes por OPP, `perf_state`, throttling térmico/BCL; `msm_performance` (`cpu_max_freq`, `cpu_min_freq`, `inst`, eventos).
   - `perfmgr` y nodos de `powerhint`/`perf2`: qué límites aplica Xiaomi en cada escenario (juego, vídeo, cámara, pantalla apagada).
   - Leer `/sys/devices/system/cpu/cpufreq/policy*/stats/trans_table` completas y `time_in_state` en reposo real (pantalla apagada, ADB desconectado o con wakelock controlado).
4. **Idle y suspensión**
   - `/sys/power/state`, `mem_sleep`, `suspend_stats`, `wakeup_count`; `/sys/kernel/debug/wakeup_sources` (ordenar por `active_count`/`active_time_ms`); `dmesg` de suspend/resume; `qcom_lpm` parámetros; latencias/residencias reales por estado y coste energético.
   - `qcom_cpuss_sleep_stats_v4` (debugfs/sysfs) para tiempo por estado de clúster/CPU.
5. **Memoria/bus/interconnect**
   - `DDR/cur_freq`, gobernadores de `bus_dcvs`, `memlat` thresholds y votos; `interconnect` summaries (`/sys/kernel/debug/interconnect` o `qcom, interconnect`), `qnoc_qos`; ancho de banda DDR real bajo carga y su coste.
6. **GPU**
   - `/sys/class/kgsl/kgsl-3d0/*` (`devfreq/cur_freq`, `governor`, `gpuclk`, `gpubusy`, `thermal_pwrlevel`, `pwrlevels`, `force_clk_on`, `idle_timer`, `min_pwrlevel`, `max_pwrlevel`), `gpu_freq_table`, `gpu_tmu`, `gpu_busy`; correlacionar con `gpu-*` y `kgsl` cooling y con FPS/pantalla.
7. **Pantalla**
   - Brillo real del panel (nodos `panel0-backlight` y driver DRM, curvas de atenuación PWM/DC), `display-fps` cooling states y transiciones a 120/144/90/60/30 Hz; coste de cada modo y política de `displayManagerPolicy`.
8. **Thermal y carga Xiaomi**
   - `thermal-map.conf` (descifrar/leer con root o extraer de partición/vendor), trips y políticas por zona, `thermal_message/*`, `xm_power/*` (límites de carga, temperatura, corriente, `mca_*`), curvas de carga y efecto en TDP.
   - `batterystats` completo (`dumpsys batterystats`) y `wakeup_sources` en reposo.
9. **HALs y daemons**
   - `strace`/`ftrace` de `vendor.power`, `perf2-hal`, `poweropt-service`, `miperf2`, `uniperf`, `mi_thermald`; abrir sus sockets/Binder y capturar PowerHints reales; inspeccionar `/system/vendor/bin/mi_thermald` y configs de `/data/vendor/miperf2`.
10. **Metodología de medida**
    - Medir consumo con `battery`/`charge_counter`/`voltage_now` o instrumentación externa (INA/medidor USB) por escenario; correlacionar con contadores de idle/tiempo en frecuencia. Sin medidas de potencia, todo modelo de EM queda sin calibrar.

---

## 17. Implicaciones y propuesta para Saildroid (Arch Linux ARM)

> Las siguientes son recomendaciones de ingeniería derivadas de lo observado; no son instrucciones ejecutadas en el dispositivo ni garantizan que el hardware downstream funcione en mainline sin parches/DTS.

1. **Topología y scheduler**
   - Modelar los 4 clústeres como dominios de frecuencia independientes (policy0/2/5/7) con capacidades 569/852/792/1024 y sin A520. En mainline, EEVDF + Energy-Aware Scheduling puede aproximar el reparto, pero el equivalente funcional a WALT (ventana móvil de demanda, migración entre clústeres, boosts de input y pipeline) habría que construirlo o adaptar (p. ej. sched_ext / parches WALT no upstream; en 6.6 no hay WALT).
   - Replicar la idea de **cpuset por perfil** (§8.2) y **timer slack** (§8.4) es baratísimo y de alto impacto: tareas de fondo en cpu0-1, foreground en 0-7, `PR_SET_TIMERSLACK`/`/proc/pid/timerslack_ns` 40 ms en segundo plano y 50 µs en primer plano.
   - UCLAMP por cgroup (`cpu.uclamp.min/max`): usar `min` para latencia (como `nnapi-hal`) y `max` para limitar tareas de fondo; requiere `CONFIG_UCLAMP_TASK_GROUP` y scheduler con soporte (EEVDF/SCHED_CLASS_EXT).
2. **DVFS/EPSS**
   - `qcom-cpufreq-hw` no está en mainline para SM8735; habría que usar/puertar el driver EPSS/OSM o un `cpufreq-dt` con OPPs y reguladores (CPR/PMIC). Los OPPs de frecuencia ya son conocidos (§4.1); **los voltajes/tablas CPR son el dato pendiente crítico** (root/firmware).
   - Gestionar los caps dinámicos (equivalente a `perfmgr`/`msm_performance`) con un daemon ligero que escriba `scaling_max_freq`/`scaling_min_freq` según perfil y temperatura; sin hardware SCM/vendor, olvidarse de `msm_performance` y user-space limits.
3. **Energy Model**
   - Mainline necesita EM en DT (`dynamic-power-coefficient` por OPP u `energy-costs`) y una tabla de potencias estáticas por estado idle. Android lo inyecta dinámicamente; en Saildroid hay que **calibrar con mediciones** (vbat/ibat o medidor externo) por clúster y por estado de idle/suspensión. Sin esto EAS no puede optimizar de verdad.
   - Incluir histéresis de subida/bajada (equivalente a `sched_util_busy_hyst`/`sched_upmigrate`/`downmigrate`) para evitar oscilación de frecuencia y de clúster.
4. **Idle/suspensión**
   - Portar `psci_idle`/CPUIDLE con los estados CPC/rail-pc del clúster (lat 1500/1600 µs y 1650/1850 µs para X4) y un gobernador tipo `menu`/`teo` o adaptar `qcom-cpu-lpm`; validar latencias reales y que los estados profundos se entren por clúster.
   - Gestionar suspensión con `systemd`/`suspend` + `wakeup_sources`; el ahorro de pantalla apagada (~18.4 mAh/h en deep no-interactivo observado) depende tanto de no tener wakelocks como de permitir suspend.
5. **GPU y bus**
   - Freedreno/msm con devfreq (`simple_ondemand`/`msm-adreno-tz`) y OPPs GPU; interconnects (`qnoc`/DDR/L3/LLCC) y `bwmon`/`memlat` son piezas críticas para reproducir el ahorro de memoria. Los valores DDR/L3/LLCC observados sirven de referencia del rango.
   - Runtime PM de GPU y `idle_timer` son claves para pantalla apagada; medir antes/después.
6. **Usuarios/HAL**
   - Diseñar un daemon "power" propio (equivalente mínimo a `vendor.power` + `perfmgr` + `poweropt`) que reciba hints de apps/WM (interactivo, vídeo, juego, cámara, offscreen), aplique perfiles de cpuset/timer slack/uclamp/frecuencia y exponga estado a `systemd` y herramientas de monitorización.
   - Replicar el mapeo térmico→FPS y la reducción de refresco (30/48/50/60/90/120/144) desde el compositor (Wayland/gamescope) cuando la temperatura suba, y usar brillo/backlight como cooling de última instancia solo si es seguro.
7. **Lo que no conviene copiar**
   - Configs propietarias de Qualcomm/Xiaomi (`powerhint.xml`, `perfboostsconfig.xml`, `thermal-map.conf`, daemons `miperf2`/`mi_thermald`) están ligadas a blobs y firmware; úsalas como **especificación de comportamiento** y referencia de parámetros, no como código a portar. La mayoría de sus valores solo se podrán leer/entender con root.

---

## 18. Conclusión

La eficiencia energética de este Xiaomi Pad 8 no descansa en un único mecanismo, sino en una pila coordinada:

- **Hardware/DVFS:** EPSS/OSM con 4 políticas y OPPs finos; clústeres A720-2.0 GHz como "eficiencia", A720 2.8/3.0 GHz como "rendimiento" y X4 como prime; DVFS de DDR/L3/LLCC acoplado a monitores de latencia/ancho de banda.
- **Scheduler:** WALT con ventana de demanda, migración por utilización/capacidad, pipeline/boost de input y gobernador WALT, con umbrales/histéresis ajustados por Qualcomm/Xiaomi y un EM que puede inflarse en runtime. Sus valores concretos están ocultos a `shell`.
- **Idle:** WFI + estados de clúster (`pc`/`rail-pc`) por clúster vía `psci_idle` y `qcom-cpu-lpm`, con latencias de ~1.5–1.85 ms y residencias ~4–7.5 ms.
- **Usuarios:** cpusets/cpuctl, timer slack, uclamp por cgroup; una compleja capa de PowerHints (Qualcomm `power`, `perf2`, `poweropt`, Xiaomi `miperf2`/`uniperf`/`mi_thermald`/`SchedBoostService`) que traduce escenarios a límites de frecuencia, boosts, cgroup y mitigación térmica; gestión de pantalla con múltiples modos de refresco y mapeo térmico→FPS.
- **Lo que falta para Saildroid:** sin root no se pueden leer los parámetros WALT, EM, voltajes/CPR, contadores de suspensión, wakelocks kernel ni sysfs de GPU. Con root, el plan de §16 permite extraer los datos que faltan; y para replicar el comportamiento en Arch Linux ARM habrá que portar drivers/DTS (EPSS, idle, GPU, interconnect), construir un daemon de perfiles/hints equivalente y **calibrar un Energy Model propio con medidas reales**.

---

## Apéndice A — Comandos representativos usados (solo lectura)

```sh
adb connect 192.168.18.55:42429
A="adb -s 192.168.18.55:42429 shell"
$A 'uname -a; cat /proc/cmdline; cat /proc/cpuinfo'
$A 'for c in /sys/devices/system/cpu/cpu[0-7]; do cat $c/regs/identification/midr_el1 $c/topology/core_id $c/topology/cluster_id $c/cpu_capacity; done'
$A 'for p in /sys/devices/system/cpu/cpufreq/policy*; do cat $p/scaling_available_frequencies $p/scaling_governor $p/stats/time_in_state; done'
$A 'ls /proc/sys/walt; for d in /sys/devices/system/cpu/cpu0/core_ctl; do cat $d/*; done'
$A 'cat /sys/devices/system/cpu/cpuidle/current_driver /sys/devices/system/cpu/cpuidle/current_governor'
$A 'for d in /sys/devices/system/cpu/cpu{0,2,5,7}/cpuidle/state*; do cat $d/name $d/latency $d/residency $d/usage $d/time; done'
$A 'cat /proc/cgroups; cat /dev/cpuset/*/cpus; for d in /dev/cpuctl/*/; do echo $d $(cat $d/cpu.shares $d/cpu.uclamp.min $d/cpu.uclamp.max 2>/dev/null); done'
$A 'ls /sys/devices/system/cpu/bus_dcvs/*; cat /sys/devices/system/cpu/bus_dcvs/{L3,LLCC}/*'
$A 'ls /sys/class/thermal; for z in /sys/class/thermal/thermal_zone*; do cat $z/type $z/temp; done'
$A 'for c in /sys/class/thermal/cooling_device*; do cat $c/type $c/cur_state $c/max_state; done'
$A 'service list | grep -Ei "power|perf|thermal|sched|miui|xiaomi|qti|game|boost"'
$A 'dumpsys power; dumpsys thermalservice; dumpsys battery; dumpsys display; dumpsys SurfaceFlinger'
$A 'cat /sys/kernel/tracing/events/schedwalt/* 2>/dev/null | head; ls /sys/kernel/tracing/events/schedwalt'
$A 'head -c 1500 /vendor/etc/powerhint.xml; cat /vendor/etc/display/thermallevel_to_fps.xml; cat /vendor/etc/init/vendor.qti.hardware.perf2-hal-service.rc'
$A 'awk "NR>1 && NF>=10 {n=\$1; sub(\":\",\"\",n); s=0; for(i=2;i<=9;i++) s+=\$i; if(s>0) print s,n,\$10,\$11,\$12,\$13}" /proc/interrupts | sort -rn | head -25'
```

## Apéndice B — Limitaciones y honestidad de los datos

- Las cifras de `time_in_state`, `total_trans`, `cpuidle` y `/proc/interrupts` son **acumuladas desde el arranque** y se tomaron con el dispositivo bajo carga de la propia auditoría (Termux + ADB + Cromite + pantalla encendida). No representan un perfil de reposo.
- Los valores de frecuencia actual, temperaturas y estado de pantalla son una **instantánea** de la ventana de captura (2026-12-15 ~01:05–01:09); pueden variar entre lecturas.
- No se accedió a `dmesg`, `debugfs`, `energy_model`, parámetros WALT, `perfmgr`, `msm_performance`, KGSL sysfs ni `/sys/power/*` por restricciones de permisos sin root. Cualquier descripción de su funcionamiento interno está marcada como hipótesis basada en módulos, eventos de trazado, nombres de nodos y configuración legible; **no se inventaron valores**.
- `thermal-map.conf` se observó como binario/ofuscado y no se interpretó. `ro.product.model`/`ro.board.platform`/`ro.soc.model`/GLES se usaron para identificar plataforma y GPU; el número comercial "Snapdragon 8s Gen 4" se corresponde con `SM8735P` y la topología 1+3+2+2 observada.
- No se modificó ningún archivo del sistema, servicio, gobernador, propiedad ni estado del dispositivo.
