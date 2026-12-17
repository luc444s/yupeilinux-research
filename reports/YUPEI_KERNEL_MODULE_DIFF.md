# YUPEI_KERNEL_MODULE_DIFF — Módulos de la ROM vs código público `yupei-w-oss`

**Fuentes:** **[ROM]** `.ko` extraídos de `vendor_boot.img` ramdisk (`~/yupeilinux/rom/ramdisk/lib/modules/`: **455** módulos) y de `vendor_dlkm` (`~/yupeilinux/rom/fs/vendor_dlkm/lib/modules/`: **403**; 304 nombres comunes, 151 solo en ramdisk, 104 solo en vendor_dlkm; `system_dlkm_a.img` 15 MB adicional); `boot.img` (kernel `6.6.118-android15-8-g0908354dac1b-ab16143355-4k`); **[YUPEI-SRC]** `MiCode/Xiaomi_Kernel_OpenSource:yupei-w-oss` (`Makefile` 6.6.57); **[ONYX-SRC]** `xiaomi-onyx-dev/android_kernel_xiaomi_sm8735:seventeen` (6.6.144); **[OBS]** `/proc/modules`, `/sys/module/*`, `/proc/config.gz` de la tablet; **[ELF]** `strings -a`, `readelf -S/-s` (módulos sin secciones DEBUG: `readelf -S | grep DEBUG` = 0 en los módulos clave), `modinfo`-like a partir de `.modinfo`.  
**Limitación:** los `.ko` están compilados sin DWARF y con symbols mayormente estáticos; el diff se basa en `.modinfo`, cadenas de sysctl/trace/printk, parámetros, símbolos exportados (`__ksymtab`/`__kstrtab`) y tamaño. No se desensamblaron función a función todos los módulos; se priorizaron los energéticos.

---

## 1. Discrepancia de versión kernel vs módulos (repetida aquí por relevancia)

- `boot.img` → `Linux version 6.6.118-android15-8-g0908354dac1b-ab16143355-4k`.
- Todos los `.ko` revisados (ramdisk y `vendor_dlkm`) → `vermagic=6.6.57-android15-8-gac38060c57b2-4k SMP preempt mod_unload modversions aarch64`, **verificado en**: `sched-walt.ko`, `sched-penalty.ko`, `perfmgr.ko`, `msm_performance.ko`, `qcom_lpm.ko`, `qcom-cpufreq-hw.ko`, `governor_msm_adreno_tz.ko`, `memlat.ko`, `bwmon.ko`, `qcom-dcvs.ko`, `mi_game.ko`, `perf_helper.ko` y muestras de `vendor_dlkm` (`acl16_slg2.ko`, etc.).
- La base **6.6.57** coincide exactamente con `yupei-w-oss`; el kernel 6.6.118 es posterior a ese árbol público. En el dispositivo, `CONFIG_MODVERSIONS=y`, `CONFIG_MODULE_SIG=y` (no `SIG_FORCE`), `# CONFIG_MODULE_FORCE_LOAD`, y aun así `sched_walt`, `qcom_lpm`, `perfmgr` figuran cargados **[OBS]**. **[?]** Conflicto abierto: o la tablet tiene otros `.ko` en `/vendor_dlkm/lib/modules` (OTA parcial; el fastboot ROM podría no ser byte-a-byte lo que corre), o el kernel Xiaomi relaja la comprobación de vermagic, o hay error de empaquetado. Verificar con root (`strings /vendor_dlkm/lib/modules/sched-walt.ko | grep vermagic`, `dmesg | grep -iE "vermagic|disagrees|module"`). Mientras tanto, el análisis usa los `.ko` de la ROM (6.6.57) como evidencia y `yupei-w-oss` (6.6.57) como fuente de referencia.

---

## 2. Módulos energéticos clave: tabla resumen **[ELF ROM]**

| Módulo | Localización | Tamaño | `.modinfo` description/license | Evidencia de relación con fuente |
|--------|--------------|-------:|-------------------------------|----------------------------------|
| `sched-walt.ko` | ramdisk (no en vendor_dlkm) | 1.188.120 | GPL v2 | **Línea 6.6.57 de `yupei-w-oss`** con parches Xiaomi; ver §3.1 |
| `sched-penalty.ko` | ramdisk | 64.048 | `QTI WALT optimization module`, GPL v2 | Corresponde a `kernel/sched/walt/penalty.c` de `yupei-w-oss` (eliminado en `onyx` 6.6.144); strings `sched_penalty`, `frame_time_ns`, `before_do_sched_yield`, `get_penalty_headroom`, `est_yield_end`, `last_sleep_ns` |
| `perfmgr.ko` | ramdisk + vendor_dlkm | 178.600 | GPL | **Módulo Xiaomi/Qualcomm propietario**, no existe fuente en `yupei-w-oss` ni `onyx` públicos; 69 parámetros (ver §3.2) |
| `msm_performance.ko` | ramdisk + vendor_dlkm | 83.520 | GPL | Expone `cpu_min_freq`, `cpu_max_freq`, `core_ctl_register`, `events`, `msm_perf:events_notify`; encaja con el nodo `/sys/kernel/msm_performance/parameters/*` de `libqti-perfd` y con `drivers/.../msm_performance` no presente en el árbol público descargado |
| `qcom-cpufreq-hw.ko` | ramdisk + vendor_dlkm | 98.952 | `QCOM CPUFREQ HW Driver`, GPL v2 | Drivers de `yupei-w-oss` (`drivers/cpufreq/qcom-cpufreq-hw.c`); `compatible qcom,cpufreq-epss` en DT |
| `qcom_lpm.ko` | ramdisk + vendor_dlkm | 146.920 | `Qualcomm Technologies, Inc. cpuidle LPM governor`, GPL | `drivers/cpuidle/governors/qcom-lpm.c/.h` de `yupei-w-oss`; gobernador `qcom-cpu-lpm` |
| `governor_msm_adreno_tz.ko` | ramdisk + vendor_dlkm | 56.648 | GPL | `drivers/devfreq/governor_msm_adreno_tz.c`; cadenas/ABI TZ (ids `TZ_*_ID_64`, `__secure_tz_update_entry3`, `mod_percent`, `suspend_time`) |
| `memlat.ko` | ramdisk + vendor_dlkm | 121.976 | `QCOM MEMLAT Driver`, GPL | `drivers/soc/qcom/dcvs/memlat.c` |
| `bwmon.ko` | ramdisk + vendor_dlkm | 119.360 | `QCOM BWMON driver`, GPL | `drivers/soc/qcom/dcvs/bwmon.c`; IRQ `bwmon-llcc`/`bwmon-ddr` observadas en `/proc/interrupts` |
| `qcom-dcvs.ko` | ramdisk + vendor_dlkm | 185.032 | `QCOM DCVS Driver`, GPL | `drivers/soc/qcom/dcvs/dcvs.c`; nodos `bus_dcvs/{DDR,L3,LLCC,DDRQOS}` |
| `mi_game.ko` | ramdisk + vendor_dlkm | 524.600 | `migt-driver by David`, `vip-task detected by David`, `Frame Loading Tracking by David`, GPL | Módulo Xiaomi (migt/metis/vip/frame tracking); parámetros `migt_walt_features`, `migt_freq`, `migt_ms`, `glk_freq_limit_walt`, `force_forbidden_walt_lb`; permisos en `init.target.rc`; sin fuente pública en `yupei-w-oss` |
| `perf_helper.ko` | ramdisk + vendor_dlkm | 162.216 | GPL | Módulo Qualcomm/Xiaomi para `sched_assist` (`sched_long_runnable` escrito por el script post-boot); fuente no descargada en el árbol público (`perf_helper` aparece en `/proc/modules` y el script escribe `/sys/module/perf_helper/sched_assi/...`) |
| `plat_common.ko`, `vip_sched.ko`, `rtg.ko`, `sched-penalty.ko`, `thermal_pause.ko`, `qti_cpufreq_cdev.ko`, `qcom_cpuss_sleep_stats_v4.ko`, `bcl_pmic5.ko`, `bcl_soc.ko`, `qcom-cpufreq-thermal.ko`, `qcom-cpufreq-hw-debug.ko`, `c1dcvs_scmi_v2.ko`, `dcvs_fp.ko`, `cpufreq_stats_scmi_v2/v3.ko`, `qcom-pmu-lib.ko`, `qcom_llcc_pmu.ko`, `qti_thermal_vendor_hooks.ko`, `thermal_config.ko`, `mca_charger_thermal.ko`, `mi_thermal_interface.ko` | ramdisk y/o vendor_dlkm | — | — | Nombres coinciden con drivers/módulos presentes o referenciados en `yupei-w-oss`/`onyx` (varios están en `/proc/modules` de la tablet) |

---

## 3. Diferencias específicas frente a `yupei-w-oss` y `onyx`

### 3.1 `sched-walt.ko` (6.6.57, 1.188.120 B) **[ELF vs SRC]**

Cotejo de cadenas del módulo con las fuentes públicas:

| Cadena / símbolo en `sched-walt.ko` | `yupei-w-oss` (6.6.57) | `onyx` (6.6.144) | Interpretación |
|--------------------------------------|:----------------------:|:----------------:|----------------|
| `sys_miui_power_enhance` (3), `miui_power_enhance` (4) | **sí** (`walt.h/sysctl.c/walt_config.c`/`smart_freq.c`) | **no** | El módulo de la ROM incluye el parche Xiaomi `miui_power_enhance`/`Task_Attribute_Sched`; confirma que el dispositivo lo trae aunque el árbol `onyx` lo eliminó. |
| `storage_boost_disable` (2) | **sí** (`walt.h`, `sysctl.c`, `walt_cfs.c`) | **no** | Coincide con la base 6.6.57, no con 6.6.144. |
| `sched_pipeline_cpus`, `sched_sbt_enable`, `sched_em_inflate_pct`, `smart_freq`, `pipeline`, `waltgov_next_freq`, `sched_compute_energy` | sí | sí (con cambios) | Funcionalidades WALT/pipeline/smart_freq/EM presentes. |
| `micam_cpu_cycles` (13 cadenas) | **sí** (`#ifdef CONFIG_MI_CAM_WALT`, hook `register_micam_cpu_cycles_calibration_hook`) | no (eliminado) | El módulo incluye el hook Xiaomi de calibración de ciclos para cámara (`CONFIG_MI_CAM_WALT=y` en el build de la ROM). |
| `FUNC_MI_GAME_FIND_ENERGY_HOOK` (1) | **no aparece** en el código público descargado | no | **Diferencia binario vs fuente pública**: Xiaomi añade un hook/llamada extra para `mi_game`/migt en la selección energética (probablemente `walt_find_energy_efficient_cpu` o `walt_find_best_target`), no presente en `yupei-w-oss`. Confirma que el módulo de la ROM tiene parches propietarios adicionales sobre el árbol público. |
| formato de traza `waltgov_next_freq`: `..., policy_min_freq=%u policy_max_freq=%u ..., rt_util=%u ..., smart_freq=%u ipc_smart_freq=%u final_freq=%u` (cadena de 429 B) | el `trace.h` de `yupei` define el evento; la cadena exacta no se comparó byte a byte | — | El módulo está compilado con instrumentación de trace completa (útil para ftrace con root). |
| `penalty` (0) | la penalización está en `penalty.c` aparte | — | Coherente con `sched-penalty.ko` separado. |

- **Tamaño/estructura:** `.ko` de 1,19 MB con `modversions` (tablas `__crc_*`/`__kstrtab_*`); `__ksymtab` exporta `waltgov_cb_data`, `waltgov_cpu`, etc. No hay `DEBUG` info; el análisis de funciones concretas requiere `objdump -d`/Ghidra sobre `selftests`/addresses de `strings` (pendiente).
- **Conclusión:** el módulo de la ROM **no es simplemente el `sched-walt.ko` de `onyx`**; su conjunto de cadenas coincide con la rama `yupei-w-oss` (6.6.57) **más** al menos un hook propietario `FUNC_MI_GAME_FIND_ENERGY_HOOK` ausente en el código público. Esto refuerza que `yupei-w-oss` es una base útil pero **incompleta** para reproducir exactamente el binario del dispositivo.

### 3.2 `perfmgr.ko` (178.600 B)

- Módulo **propietario** no presente en los árboles públicos Xiaomi/Qualcomm descargados (`yupei-w-oss`/`onyx` no tienen `drivers/.../perfmgr`; el módulo se distribuye solo binario en ramdisk/vendor_dlkm).
- **69 parámetros** en `.modinfo` (lista completa en el volcado `strings`): `perfmgr_enable`, `debug_mask_perfmgr`, `debug_mask_gpu`, `dcvs_timeout_ms`, `gpufreq_timeout_ms`, `set_freq_direct`, `get_df_success`, `target_gpu_freq`, `gpu_req_min_freq`, `gpu_reset_freq`, `gpu_iffm_enable`, `sf_comp_hint_enable`, `release_time_60`, `rescue_time_60`, `unit_release_time_60`, `unit_rescue_time_60`, `timeout_30/49/60/90/120/144`, `t_fps_49/61/91/121`, `timeout_left`, `timeout_r_freq_level`, `fast_down_*`, `scaling_a/b/c/r_thres`, `p_perf/p_step/p_freq_level`, `r_perf/r_step/r_freq_level`, `f_minfreq/f_left_minfreq/f_rescue_minfreq/f_t_fps`, `l3freq_boost`, `l3freq_remap_table`, `l_cpu_start`, `cpu5_offset`, `cpu7_offset`, `load_reset`, `load_scaling_x/y`, `max_freq_limit_level`, `min_freq_limit_level_limit`, `cons_no_j_cnt`, `j_f_k_count`, `fast_down_circle_base`, `single_layer`, `better_perf`, `d_boost/d_table`, `buffer_bypass/buffer_stop/buffer_timeout_us`, `nor_f_keep`, `perf_count`, `timeout`, etc.
- Cadenas de log muestran su función: `perfmgr_policy: ... freq constraint ... boost_adjust`, `perfmgr_boost_gpu_and_timeout ... frameNum ... boost from lev %d to %d, target_freq:%lu`, `perfmgr_notify_gpu_hint ... frame %llu cost %llu ns ...`, `cpufreq target_fps ... frame_usecs64`, `scaling p up/r up`, `cons_no_j_cnt/fast_down_circle/jank_happened`, `FEAS_GPU call perfmgr_notify_gpu_hint`, `perfmgr_notify_gpu_freq_fp`.
- **[INF]** `perfmgr` es el “governor de FPS/jank” Xiaomi: recibe notificaciones de frames/hints (desde `mi_game`/`SurfaceFlinger`/HAL), ajusta límites de frecuencia cpufreq (`freq constraint`/`boost_adjust`), calcula niveles objetivo por FPS (`t_fps_*`, `timeout_*`) y aplica boosts de GPU con rescate/timeout (`perfmgr_boost_gpu_and_timeout`); parametrizado por sus 69 módulos params + nodos sysfs (`/sys/module/perfmgr/*`, denegados a `shell` en runtime **[OBS]**). Su lógica exacta requiere desensamblado/Ghidra y no está en fuente pública.

### 3.3 Resto de módulos con posibles parches Xiaomi

- **`mi_game.ko`** (524.600 B): implementa `migt` (MI Game/migt driver), detección de VIP tasks, frame loading tracking, `glk_*` (game latency keeper?) y `force_forbidden_walt_lb`; parámetros visibles (`migt_walt_features`, `migt_freq`, `migt_ms`, `migt_thresh`, `boost_policy`, `fps_variance_ratio`, `super_task_max_num`, `migt_ceiling_freq`, `stask_candidate_num`, `mi_viptask`, `mi_freq_enable`, `stask_prefer_cluster`, `render_prefer_cluster`, `glk_minfreq/maxfreq`, etc.) y nodos con permisos 0666/0777 en `init.target.rc`. No hay fuente en `yupei-w-oss`/`onyx`; es un módulo Xiaomi propietario (GPL).
- **`perf_helper.ko`** (162.216 B): módulo Qualcomm/Xiaomi de asistencia al scheduler (`sched_assi/sched_long_runnable`); el script post-boot escribe `sched_long_runnable=3000` y `sched_long_running=6000`; no se descargó su fuente.
- **`sched-penalty.ko`** (64.048 B): coincide con `penalty.c` de `yupei-w-oss` (que existe en 6.6.57 y fue eliminado en `onyx` 6.6.144); es un módulo aparte (no dentro de `sched-walt.ko`).
- **Módulos comunes de plataforma** (`qcom-cpufreq-hw.ko`, `qcom_lpm.ko`, `qcom-dcvs.ko`, `memlat.ko`, `bwmon.ko`, `governor_msm_adreno_tz.ko`, `bcl_*`, `qti_*cdev`, `cpufreq_stats_scmi_v*`, `c1dcvs_scmi_v2`, `dcvs_fp`, `qcom-pmu-lib`, `thermal_pause`, `qcom_cpuss_sleep_stats_v4`, `msm_kgsl.ko` 1.3-2 MB aprox., `camera.ko`, etc.): coinciden por nombre, descripción, parámetros y cadenas con drivers de `yupei-w-oss`/`onyx`; no se detectó evidencia de divergencia funcional más allá del parche de versión/SoC. Su análisis fino (diff de símbolos CRC contra compilación propia) no se hizo porque el árbol público no incluye los `.config`/fragmentos exactos de compilación de la ROM (`arch/arm64/configs/vendor/sun_defconfig` no está en el árbol público; `yupei-w-oss` solo trae `gki_defconfig` y fragmentos genéricos).

---

## 4. Inventario de módulos por área (nombres observados en la ROM) **[ROM]**

- **Scheduler/energía:** `sched-walt.ko`, `sched-penalty.ko`, `perfmgr.ko`, `perf_helper.ko`, `mi_game.ko`, `vip_sched.ko`, `rtg.ko`, `plat_common.ko`, `msm_performance.ko`, `cpu_hotplug` (`core_ctl` integrado en walt), `thermal_pause.ko`, `qcom_lpm.ko`, `qcom-cpufreq-hw.ko`, `qcom-cpufreq-hw-debug.ko`, `qcom-cpufreq-thermal.ko`, `qti_cpufreq_cdev.ko`, `qti_thermal_vendor_hooks.ko`, `thermal_config.ko`, `qti_devfreq_cdev.ko`, `qcom_cpuss_sleep_stats.ko`, `qcom_cpuss_sleep_stats_v4.ko`, `mi_thermal_interface.ko`, `mca_charger_thermal.ko`.
- **DCVS/bus:** `qcom-dcvs.ko`, `memlat.ko`, `bwmon.ko`, `dcvs_fp.ko`, `c1dcvs_scmi_v2.ko`, `cpufreq_stats_scmi_v2.ko`, `cpufreq_stats_scmi_v3.ko`, `qcom-pmu-lib.ko`, `qcom_llcc_pmu.ko`, `qcom_scmi_client.ko`/`scmi_cpufreq` (si aplica), `ddr_cdev.ko`.
- **GPU:** `msm_kgsl.ko`, `governor_msm_adreno_tz.ko`, `gpu_mem`/`adreno_dispatch_job` (integrados en kgsl o módulos auxiliares), `gpu_dump_skip_cdev.ko`, `governor_gpubw_mon` (integrado en kgsl/devfreq).
- **Térmica/batería/PMIC:** `bcl_pmic5.ko`, `bcl_soc.ko`, `qcom-spmi-adc5*`, `qcom-spmi-temp-alarm`, `mca_*` (batería/carga Xiaomi: `mca_business_battery`, `mca_business_charger`, `mca_charger_thermal`, `mca_pwm_fan`, etc.), `bq27z561`, `bq25960`, `bq25960h`, `sc8581`, `sc8541`, `sc96231_tx`, `nuvolta_1652`, `hl7603`, `max31760_fan`, `si_core_module`, `qti_qmi_sensor_v2`, `qti_qmi_cdev`, `qti_userspace_cdev`.
- **Otros relevantes:** `msm_drm.ko`/display, `msm_video.ko`, `msm_eva.ko`, `msm_mmrm.ko`, `camera.ko`, `adsp_sleepmon.ko`, `clk-qcom.ko`, `clk-dummy.ko`, `gcc-sun.ko`/`tuna` clocks, `icc-*`/`interconnect` (si módulo), `ufs_qcom.ko`, `arm_smmu.ko`, `pinctrl-*`, `qcom_mpam` (si módulo), `qcom_llcc.ko`.
- **Cobertura completa:** los nombres de los 455 + 403 módulos están en `~/yupeilinux/rom/ramdisk/lib/modules/` y `~/yupeilinux/rom/fs/vendor_dlkm/lib/modules/`; la lista de coincidencias con `yupei-w-oss`/`onyx` se hará automáticamente cuando se descarguen las fuentes de drivers correspondientes (no incluidas en nuestra descarga parcial de solo `kernel/sched/walt`, `cpuidle`, `cpufreq`, `dcvs`, `devfreq`).

---

## 5. Conclusión y verificación pendiente

- **Confirmado:** los módulos de la ROM son de la línea **6.6.57 (`yupei-w-oss`)**; `sched-walt.ko` contiene los parches Xiaomi de 6.6.57 (`miui_power_enhance`, `micam_cpu_cycles`, `storage_boost_disable`) **y una cadena `FUNC_MI_GAME_FIND_ENERGY_HOOK` ausente del código público**, lo que demuestra que el binario de la ROM tiene al menos un parche propietario adicional sobre la fuente publicada. `perfmgr.ko`, `mi_game.ko`, `perf_helper.ko` son módulos propietarios Xiaomi sin fuente pública y concentran la política de boosting por FPS/jank/GPU.
- **Discrepancia a resolver:** kernel `boot.img` 6.6.118 vs módulos 6.6.57; verificar con root qué `.ko` están realmente cargados y si el kernel acepta vermagic distinto.
- **Pendiente con root/Ghidra (PC):** desensamblar `sched-walt.ko` alrededor de las referencias a `FUNC_MI_GAME_FIND_ENERGY_HOOK` y `miui_power_enhance` para reconstruir el parche Xiaomi; desensamblar `perfmgr.ko` (69 params, lógica de frames/FPS) y `mi_game.ko` (migt/metis/VIP); comparar CRC de símbolos (`__crc_*`) de `qcom_lpm.ko`/`qcom-cpufreq-hw.ko`/`memlat.ko` con una compilación propia de `yupei-w-oss` para detectar parches no visibles en cadenas; obtener `dmesg` de carga de módulos.
