# YUPEI_POWER_OPCODE_MAP — Mapa de opcodes de `powerhint.xml` y `perfboostsconfig.xml`

**Fuentes [ROM]/[XML]/[ELF]:** `/vendor/etc/powerhint.xml`, `/vendor/etc/perf/{commonresourceconfigs.xml,targetresourceconfigs.xml,commonsysnodesconfigs.xml,targetsysnodesconfigs.xml,perfboostsconfig.xml,perfboostselection.xml,qapeboostsconfig.xml,perfconfigstore.xml,targetconfig.xml}`, `/vendor/etc/lm/QGPEActionMap.xml`, `/vendor/etc/lm/QGPE.xml`, `/odm/etc/UniperfHintMapsConfig.xml`; binarios `libqti-perfd.so`, `vendor.qti.hardware.perf2-hal-service`, `libperfconfig.so`. Todo extraído de la ROM oficial `OS4.0.2.0.XPZMIXM` (`~/yupeilinux/rom/fs/vendor_a/etc/...`).  
**Etiquetas:** **[XML]** confirmado en configuración; **[ELF]** confirmado en binario; **[INF]** inferencia; **[?]** pendiente.

---

## 1. Dos esquemas de opcodes coexistentes

En el firmware conviven dos representaciones:

1. **Opcodes “legacy”/perflock de 32 bits** usados en `powerhint.xml` y `perfboostsconfig.xml`: cada recurso es un par `(opcode, valor)` escrito como enteros hexadecimales (p. ej. `0x40800000, 0x386`). `libqti-perfd.so` los interpreta y los mapea a recursos internos (**[ELF]** strings: `Mapping old resource to new, indexing with 0x%x`, `opcode 0x%x size is gretaer than valid old opcode`, `multi value opcode=%u argscount:%u`, `Resource with major=%u, minor=%u not supported`, `populate_resource_info: opcde 0x%x`).
2. **Recursos nuevos `Major/Minor`** definidos en `commonresourceconfigs.xml` y sobrescritos por `targetresourceconfigs.xml`: cada `<Major OpcodeValue="0xM">` agrupa `<Minor OpcodeValue="0xm" Node="..."/>`; `libqti-perfd` abre el nodo sysfs/procfs y escribe el valor (con `DispMode` para formateo, flags `Supported="no"`, `SPECIAL_NODE` para lógica C++).
3. **Hints de alto nivel** (`HintConfigs`/`Powerhint`/`BoostConfigs`): `<Config Id="0x00001081" Type="…" Timeout="…" Target="…" Resources="…"/>`; el `Id` es el “hint ID” que llama el framework (p. ej. `0x1081` launch boost, `0x1080`, `0x1087`, `0x1094`, `0x1203` vídeo, etc.) y `Type` selecciona variante dentro del XML (en `powerhint.xml` no hay Type, el Id identifica el hint). `perfboostselection.xml` decide qué Id/Type aplicar según paquete/actividad.

---

## 2. Codificación de opcodes legacy (lo que se puede afirmar)

- **Familia CPU frequency (prefijo `0x4080xxxx`) [XML/ELF]:** `0x40800000` = `MIN_FREQ_CLUSTER_BIG_CORE_0`; `0x40800200` = `MIN_FREQ_CLUSTER_PRIME_CORE_0`; `0x40800100` = `MIN_FREQ_CLUSTER_LITTLE_CORE_0` (nombres exactos en `lm/QGPEActionMap.xml`). En SoCs de 4 clústeres (tuna/tunap/kera) aparecen además `0x40800300` (4.º clúster), `0x40804000`, `0x40804100`, `0x40804200`, `0x40804300` (familia MAX_FREQ por clúster según los comentarios de `perfboostsconfig.xml`: `CPUBOOST_MAX_FREQ BIG/LITTLE/PRIME/TITANIUM`), `0x40808000/8100/8200/8300` y `0x4080C000/C100/C200` (familias WALT `adaptive_*` / `hispeed*` / `rtg_boost` por clúster, ver comentarios y `targetresourceconfigs.xml`).
- **Otras familias observadas (nombre confirmado en `QGPEActionMap.xml` o comentarios de `perfboostsconfig.xml`) [XML]:**
  - `0x40C00000` = `SCHEDBOOST` (→ `/proc/sys/walt/sched_boost`, override `Major 0x3 Minor 0x0`).
  - `0x40C74000` = `SCHED_BUSY_HYSTERSIS_CPU_MASK`; `0x40C78000` = `SCHED_MIN_TASK_UTIL_FOR_COLOCATION`; `0x40C7C000` = `SCHED_MIN_TASK_UTIL_FOR_BOOST`; `0x40CF4000` = `SCHED_GROUP_UP_DOWN_MIGRATE`; `0x40C84000` = `SCHED_USER_HINT`; `0x40C68000/68100/68200` = `SLB_BIG/LITTLE`; `0x40C9C000` = `SCHED_MANY_WAKE_UP`.
  - `0x41444000` = `PL_BIG`; `0x41444200` = `PL_BIGP`; `0x4144C100` = `RTG_BOOST_FREQ`; `0x41448000/48100` = `SCHEDUTIL_DOWN_RATE_LIMIT_CLUSTER_BIG/LITTLE`; `0x41450000/41450200` etc. asociados a `WALT_ADAPTIVE_LEVEL_1/LOW/HIGH_FREQ` por clúster.
  - `0x40400000` = `MPCTLV3_SCHED_MIGT_EXCLUSIVE_ENABLE` (comentario en `perfboostsconfig.xml`; `0x1` activa migración exclusiva, `0x0` desactiva).
  - `0x40408000` = `LPM_BIAS_HYST` (QGPE) / en target actual se usa como `sched_busy_hyst_ns`/LPM bias (`0x63`=99 en QGPE).
  - `0x40414000` = `LPM_IPI`.
  - `0x4183C000/41834000/41838000` y `0x4185C000/41854000/41858000`: recursos de tipo **wakeup/boost de CPU** usados en hints de cámara/vídeo (pares `0x21, 0x64, 0` repetidos); **`[?]`** nombre exacto: no aparece en `QGPEActionMap.xml`; probablemente `sched_lib_*`/task placement o wake-up boost (verificar en `libqti-perfd` con Ghidra).
  - `0x41844000` = `CPU_LLCC_BW_MIN_FREQ_V2`; `0x41848000` = `CPU_LLCC_BW_MAX_FREQ_V2`; `0x4303C000` = `LLCC_DDR_BW_MIN_FREQ_V2`; `0x43400000` = `L3_MEMLAT_MIN_FREQ`; `0x43488000` = `DDR_LAT_MIN_FREQ_GOLD`; `0x43458000`/`0x43468000` = DDR/L3 memlat/min freq relacionado.
  - `0x42804000` = `GPU_PWR_LVL`; `0x42808000`/`0x4280C000`/`0x42810000`/`0x42834000` = `GPU_PWR_LVL`/`GPU_MIN/MAX`/`GPU_TOUCH_WAKEUP`/`GPU_IDLE_TIMER` (comentarios y `targetresourceconfigs.xml` mapean Major 0xA = kgsl y Major 0xB = misc; `0x42804000` está confirmado como `GPU_PWR_LVL` en QGPE).
  - `0x41008000/41008200/41000200/41000000` = recursos de tipo `SCHED_GROUP_*`/`sched_group_up/down_migrate` o `cpuset` (en `perfboostsconfig.xml` aparecen junto a `SCHEDBOOST`); nombre exacto **[?]** por opcode concreto, aunque `targetresourceconfigs` confirma el nodo para `Major 0x3`.
  - `0x5FC00000/5FC04000/5FC98000/5FCC0000` = recursos de tipo “**core control / task placement / pipeline?**” de Qualcomm usados en hints (`0x3F`=63, `0x7F`=127); **[?]** nombre exacto (no están en `QGPEActionMap`; en `perfboostsconfig` aparecen con `SCHEDBOOST`).
  - `0x40CE0000/0x40CE0200/0x40CE0300` = recursos de **L3/LLCC/DDR? / bus DCVS** (valores empaquetados de 32 bits como `0x00500046`, `0x0019000A`, `0x003C0028` = dos campos de 16 bits); **[?]** nombre exacto.
  - `0x40C44000`/`0x40CA4000`/`0x40CC8000`/`0x40C20000`/`0x40C1C000`/`0x43C0C000`/`0x43C1C000/100/300`/`0x41C0C000` = familias de memoria/L3/GPU usadas en `perfboostsconfig` de `sun`/`tuna`; **[?]** nombres exactos (probables `kgsl`/`bwmon`/`walt adaptive`).

> **Importante:** el valor de un opcode legacy no siempre es una frecuencia en kHz: algunos usan kHz (p. ej. `2745` = 2.745 GHz en hints), índices de pwrlevel (GPU `0..10`), máscaras/porcentajes, o bits empaquetados. `libqti-perfd` aplica “value mapping”/escalado antes de escribir el nodo (strings `Value could not be mapped for the resource 0x%x`, `mapped value`). Por eso el **mapa definitivo opcode→nodo→transformación** está en `libqti-perfd.so` + XML; las tablas de abajo fijan la parte confirmada.

---

## 3. Recursos `Major/Minor` (tabla completa generada desde XML)

Columnas: Major, Minor, nodo (con override de `targetresourceconfigs.xml` y `[target]` si aplica), `Supported`, `DispMode`/comentario. Es la traducción directa de `commonresourceconfigs.xml` + `targetresourceconfigs.xml` de esta ROM. `SPECIAL_NODE - xxx` indica que no es un archivo sino lógica C++ en `libqti-perfd` (`OptsHandler::xxx`). `Supported=no` = recurso deshabilitado en este target (el driver lo ignora).

| Major | Minor | Nodo / lógica | Supported | DispMode / comentario |
|-------|-------|---------------|-----------|-------------------------|
| 0x0 | 0x0 | SPECIAL_NODE - display_off | yes |  |
| 0x1 | 0x0 | /dev/cpu_dma_latency | yes | 6 |
| 0x1 | 0x1 | /sys/module/lpm_levels/system/perf/perf-l2-pc/idle_enabled | no |  — toggle_l2_pc_perf |
| 0x1 | 0x2 | /proc/sys/walt/sched_busy_hyst_ns | yes |  |
| 0x1 | 0x3 | /sys/module/lpm_levels/parameters/ref_stddev | no |  — lpm_ref_stddev |
| 0x1 | 0x4 | /sys/module/lpm_levels/parameters/tmr_add | no |  — lpm_tmr_add |
| 0x1 | 0x5 | /sys/module/lpm_levels/parameters/lpm_ipi_prediction | no |  |
| 0x1 | 0x6 | /sys/devices/system/cpu/cpu%d/power/pm_qos_resume_latency_us | yes | 6 |
| 0x2 | 0x0 | /sys/kernel/msm_performance/parameters/cpu_min_freq | yes | 6 — cpu_min_freq |
| 0x2 | 0x1 | /sys/kernel/msm_performance/parameters/cpu_max_freq | yes |  — cpu_max_freq |
| 0x2 | 0x2 | /sys/devices/system/cpu/cpufreq/policy0/walt/adaptive_low_freq | yes |  |
| 0x2 | 0x3 | /sys/devices/system/cpu/cpufreq/policy0/walt/adaptive_high_freq | yes |  |
| 0x2 | 0x4 | /sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq | yes | 6 |
| 0x2 | 0x5 | /sys/devices/system/cpu/cpufreq/policy0/walt/adaptive_level_1 | yes |  |
| 0x2 | 0x6 | /sys/devices/system/cpu/cpufreq/policy0/walt/hispeed_cond_freq | yes |  |
| 0x2 | 0x7 | /sys/devices/system/cpu/cpufreq/policy%d/walt/zone_max_util_pct [tuna] | no |  |
| 0x3 | 0x0 | /proc/sys/walt/sched_boost | yes |  |
| 0x3 | 0x1 | /proc/sys/kernel/sched_prefer_idle | no |  |
| 0x3 | 0x2 | /proc/sys/kernel/sched_migration_cost_ns | no |  — sched_migration_cost_ns |
| 0x3 | 0x3 | /proc/sys/kernel/sched_small_task | no |  — sched_small_task |
| 0x3 | 0x4 | /proc/sys/kernel/sched_mostly_idle_load | no |  |
| 0x3 | 0x5 | /proc/sys/kernel/sched_mostly_idle_nr_run | no |  |
| 0x3 | 0x6 | /proc/sys/kernel/sched_init_task_load | no |  — sched_init_task_load |
| 0x3 | 0x7 | /proc/sys/kernel/sched_upmigrate | no |  — sched_upmigrate |
| 0x3 | 0x8 | /proc/sys/kernel/sched_downmigrate | no |  — sched_downmigrate |
| 0x3 | 0x9 | /proc/sys/kernel/sched_mostly_idle_freq | no |  |
| 0x3 | 0xA | SPECIAL_NODE - sched_add_group | no |  |
| 0x3 | 0xB | /proc/sys/kernel/sched_spill_nr_run | yes |  |
| 0x3 | 0xC | /sys/devices/system/cpu/cpu0/sched_static_cpu_pwr_cost | yes |  |
| 0x3 | 0xD | /proc/sys/kernel/sched_restrict_cluster_spill | yes |  |
| 0x3 | 0xE | SPECIAL_NODE - sched_freq_add_group | no |  |
| 0x3 | 0xF | /dev/cpuset/top-app/cpus | yes |  |
| 0x3 | 0x10 | /dev/cpuset/foreground/cpus | yes |  |
| 0x3 | 0x11 | /dev/cpuset/system-background/cpus | yes |  |
| 0x3 | 0x12 | /dev/cpuset/background/cpus | yes |  |
| 0x3 | 0x13 | /proc/sys/kernel/sched_freq_aggregate | no |  — sched_set_freq_aggr |
| 0x3 | 0x14 | /proc/sys/kernel/sched_enable_thread_grouping | no |  — sched_enable_thread_grouping |
| 0x3 | 0x15 | /proc/sys/kernel/sched_group_upmigrate | no |  — sched_group_upmigrate |
| 0x3 | 0x16 | /proc/sys/kernel/sched_group_downmigrate | no |  — sched_group_downmigrate |
| 0x3 | 0x17 | /proc/sys/kernel/sched_freq_aggregate_threshold | no |  — sched_freq_aggr_threshold |
| 0x3 | 0x18 | /dev/stune/top-app/schedtune.prefer_idle | no |  |
| 0x3 | 0x19 | /proc/sys/kernel/sched_initial_task_util | no |  |
| 0x3 | 0x1A | /sys/devices/system/cpu/cpu0/sched_load_boost | yes |  |
| 0x3 | 0x1B | /proc/sys/kernel/sched_little_cluster_coloc_fmin_khz | yes |  |
| 0x3 | 0x1C | /dev/stune/top-app/schedtune.boost | yes |  |
| 0x3 | 0x1D | /proc/sys/kernel/sched_busy_hysteresis_enable_cpus | yes |  |
| 0x3 | 0x1E | /proc/sys/kernel/sched_min_task_util_for_colocation | yes |  |
| 0x3 | 0x1F | /proc/sys/kernel/sched_min_task_util_for_boost | yes |  |
| 0x3 | 0x20 | /proc/sys/walt/sched_per_task_boost | yes |  |
| 0x3 | 0x21 | /proc/sys/walt/sched_user_hint | yes |  |
| 0x3 | 0x22 | /proc/sys/kernel/sched_task_unfilter_nr_windows | no |  — sched_task_unfilter_nr_windows |
| 0x3 | 0x23 | /proc/sys/walt/sched_coloc_downmigrate_ns | yes |  |
| 0x3 | 0x24 | /proc/sys/walt/sched_coloc_busy_hysteresis_enable_cpus | yes |  |
| 0x3 | 0x25 | /proc/sys/kernel/sched_coloc_busy_hyst_ns | no |  |
| 0x3 | 0x26 | /proc/sys/walt/sched_window_stats_policy | yes |  |
| 0x3 | 0x27 | /proc/sys/walt/sched_many_wakeup_threshold | yes |  |
| 0x3 | 0x28 | /proc/sys/walt/sched_sync_hint_enable | yes |  |
| 0x3 | 0x29 | /proc/sys/walt/sched_ravg_window_nr_ticks | yes |  |
| 0x3 | 0x2A | /proc/sys/kernel/sched_prefer_spread | yes |  |
| 0x3 | 0x2B | /dev/cpuctl/top-app/cpu.uclamp.min | yes |  |
| 0x3 | 0x2C | /proc/%d/sched_boost | yes |  |
| 0x3 | 0x2D | /proc/%d/sched_boost | yes |  |
| 0x3 | 0x2E | /proc/sys/walt/sched_task_unfilter_period | yes |  |
| 0x3 | 0x2F | /proc/sys/walt/sched_conservative_pl | yes |  |
| 0x3 | 0x30 | /proc/sys/walt/sched_coloc_busy_hyst_cpu_busy_pct | yes |  |
| 0x3 | 0x31 | /proc/sys/walt/sched_coloc_busy_hyst_cpu_ns | yes |  |
| 0x3 | 0x32 | /proc/sys/walt/walt_rtg_cfs_boost_prio | yes |  |
| 0x3 | 0x33 | /proc/sys/walt/sched_force_lb_enable | yes |  |
| 0x3 | 0x34 | /proc/sys/walt/sched_low_latency | yes |  |
| 0x3 | 0x35 | /proc/sys/kernel/sched_min_granularity_ns | no |  |
| 0x3 | 0x36 | /proc/sys/walt/walt_low_latency_task_threshold | yes |  |
| 0x3 | 0x37 | /dev/stune/foreground/schedtune.prefer_idle | no |  — Enabled till Kernel 4.19 |
| 0x3 | 0x38 | /proc/sys/walt/%s | yes |  |
| 0x3 | 0x39 | /dev/stune/top-app/schedtune.colocate | no |  — Enabled till Kernel 4.19 |
| 0x3 | 0x3A | /dev/cpuctl/top-app/cpu.uclamp.latency_sensitive | yes |  |
| 0x3 | 0x3B | /dev/cpuctl/foreground/cpu.uclamp.latency_sensitive | yes |  |
| 0x3 | 0x3C | /proc/%d/sched_wake_up_idle | yes |  |
| 0x3 | 0x3D | /proc/sys/kernel/%s | no |  |
| 0x3 | 0x3E | /proc/sys/walt/sched_util_busy_hyst_cpu_ns | yes |  |
| 0x3 | 0x3F | /proc/sys/walt/sched_min_task_util_for_uclamp | yes |  |
| 0x4 | 0x0 | SPECIAL_NODE - lock_min_cores | yes | 6 |
| 0x4 | 0x1 | SPECIAL_NODE - lock_max_cores | yes |  |
| 0x4 | 0x2 | /sys/devices/system/cpu/cpu0/core_ctl/enable | yes |  |
| 0x4 | 0x3 | /sys/devices/system/cpu/cpu0/core_ctl/not_preferred | yes | 6 |
| 0x4 | 0x4 | /sys/devices/system/cpu/cpu0/core_ctl/min_partial_cpus | yes |  |
| 0x4 | 0x5 | /sys/devices/system/cpu/cpu0/core_ctl/offline_delay_ms | yes | 6 |
| 0x4 | 0x6 | /sys/devices/system/cpu/cpu0/online | yes |  |
| 0x5 | 0x0 | /sys/devices/system/cpu/cpu0/cpufreq/interactive/above_hispeed_delay | no |  |
| 0x5 | 0x1 | /sys/devices/system/cpu/cpu0/cpufreq/interactive/boost | no |  |
| 0x5 | 0x2 | /sys/devices/system/cpu/cpu0/cpufreq/interactive/boostpulse | no |  |
| 0x5 | 0x3 | /sys/devices/system/cpu/cpu0/cpufreq/interactive/boostpulse_duration | no |  |
| 0x5 | 0x4 | /sys/devices/system/cpu/cpu0/cpufreq/interactive/go_hispeed_load | no |  |
| 0x5 | 0x5 | /sys/devices/system/cpu/cpu0/cpufreq/interactive/hispeed_freq | no |  |
| 0x5 | 0x6 | /sys/devices/system/cpu/cpu0/cpufreq/interactive/io_is_busy | no |  |
| 0x5 | 0x7 | /sys/devices/system/cpu/cpu0/cpufreq/interactive/min_sample_time | no |  |
| 0x5 | 0x8 | /sys/devices/system/cpu/cpu0/cpufreq/interactive/target_loads | no |  |
| 0x5 | 0x9 | /sys/devices/system/cpu/cpu0/cpufreq/interactive/timer_rate | no |  |
| 0x5 | 0xA | /sys/devices/system/cpu/cpu0/cpufreq/interactive/timer_slack | no |  |
| 0x5 | 0xB | /sys/devices/system/cpu/cpu0/cpufreq/interactive/max_freq_hysteresis | no |  |
| 0x5 | 0xC | /sys/devices/system/cpu/cpu0/cpufreq/interactive/use_sched_load | no |  |
| 0x5 | 0xD | /sys/devices/system/cpu/cpu0/cpufreq/interactive/use_migration_notif | no |  |
| 0x5 | 0xE | /sys/devices/system/cpu/cpu0/cpufreq/interactive/ignore_hispeed_on_notif | no |  |
| 0x5 | 0xF | /sys/devices/system/cpu/cpu0/cpufreq/schedutil/hispeed_freq | yes |  |
| 0x5 | 0x10 | /sys/devices/system/cpu/cpu0/cpufreq/walt/hispeed_load | yes |  |
| 0x5 | 0x11 | /sys/devices/system/cpu/cpu0/cpufreq/walt/pl | yes | 6 |
| 0x5 | 0x12 | /sys/devices/system/cpu/cpu0/cpufreq/walt/down_rate_limit_us | yes |  |
| 0x5 | 0x13 | /sys/devices/system/cpu/cpu0/cpufreq/walt/rtg_boost_freq | yes |  — CPU_LLCC_BW major old opcodes unsupported |
| 0x5 | 0x14 | /sys/devices/system/cpu/cpu0/cpufreq/walt/target_load_thresh | yes |  |
| 0x5 | 0x15 | /sys/devices/system/cpu/cpu0/cpufreq/walt/target_load_shift | yes |  |
| 0x5 | 0x16 | /sys/devices/system/cpu/cpu0/cpufreq/walt/up_rate_limit_us | yes |  |
| 0x6 | 0x0 | /sys/class/devfreq/soc:qcom,cpubw/min_freq | no |  |
| 0x6 | 0x1 | /sys/class/devfreq/soc:qcom,cpubw/bw_hwmon/decay_rate | no |  |
| 0x6 | 0x2 | /sys/class/devfreq/soc:qcom,cpubw/bw_hwmon/io_percent | no |  |
| 0x6 | 0x3 | SPECIAL_NODE - cpubw_hwmon_hyst_opt | no |  |
| 0x6 | 0x4 | /sys/class/devfreq/soc:qcom,cpubw/bw_hwmon/low_power_ceil_mbps | no |  |
| 0x6 | 0x5 | /sys/class/devfreq/soc:qcom,cpubw/bw_hwmon/low_power_io_percent | no |  |
| 0x6 | 0x6 | /sys/class/devfreq/soc:qcom,cpubw/max_freq | no |  |
| 0x6 | 0x7 | /sys/class/devfreq/soc:qcom,cpubw/polling_interval | no |  |
| 0x6 | 0x8 | /sys/class/devfreq/soc:qcom,cpubw/bw_hwmon/sample_ms | no |  |
| 0x6 | 0x9 | /sys/class/devfreq/soc:qcom,cpubw/bw_hwmon/idle_mbps | no |  — CPU_LLCC_BW major new opcodes |
| 0x6 | 0xA | /sys/class/devfreq/soc:qcom,cpu-cpu-llcc-bw/min_freq | yes |  |
| 0x6 | 0xB | /sys/class/devfreq/soc:qcom,cpu-cpu-llcc-bw/bw_hwmon/up_scale | yes |  |
| 0x6 | 0xC | /sys/class/devfreq/soc:qcom,cpu-cpu-llcc-bw/bw_hwmon/use_ab | yes |  |
| 0x6 | 0xD | /sys/class/devfreq/soc:qcom,cpu-cpu-llcc-bw/bw_hwmon/io_percent | yes |  |
| 0x6 | 0xE | SPECIAL_NODE - llcbw_hwmon_hyst_opt | yes |  |
| 0x6 | 0xF | /sys/class/devfreq/soc:qcom,cpu-cpu-llcc-bw/bw_hwmon/sample_ms | yes |  |
| 0x6 | 0x10 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc/window_ms [tuna,kera] | yes |  |
| 0x6 | 0x11 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc/min_freq [tuna,kera] | yes |  |
| 0x6 | 0x12 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc/max_freq [tuna,kera] | yes |  |
| 0x6 | 0x13 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/up_scale [tuna,kera] | no |  |
| 0x6 | 0x14 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/use_ab [tuna,kera] | no |  |
| 0x6 | 0x15 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/io_percent [tuna,kera] | no |  |
| 0x6 | 0x16 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold [tuna,kera] | no |  |
| 0x6 | 0x17 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/sample_ms [tuna,kera] | no |  |
| 0x6 | 0x18 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/window_ms [tuna,kera] | no |  |
| 0x6 | 0x19 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/min_freq [tuna,kera] | no |  |
| 0x6 | 0x1A | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/max_freq | yes |  |
| 0x6 | 0x1B | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/second_ab_scale | yes |  |
| 0x6 | 0x1C | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc-prime/second_ab_scale | yes |  |
| 0x6 | 0x1D | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/ab_scale | yes |  |
| 0x6 | 0x1E | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc-prime/ab_scale | yes |  |
| 0x7 | 0x0 | SPECIAL_NODE - handle_vid_encplay_hint | yes |  |
| 0x7 | 0x1 | SPECIAL_NODE - handle_vid_decplay_hint | yes |  |
| 0x7 | 0x2 | SPECIAL_NODE - handle_disp_hint | yes |  |
| 0x8 | 0x0 | SPECIAL_NODE - disable_ksm | yes |  |
| 0x8 | 0x1 | SPECIAL_NODE - set_ksm_param | yes |  |
| 0x9 | 0x0 | /sys/devices/system/cpu/cpufreq/ondemand/sampling_rate | no |  |
| 0x9 | 0x1 | /sys/devices/system/cpu/cpufreq/ondemand/io_is_busy | no |  |
| 0x9 | 0x2 | /sys/devices/system/cpu/cpufreq/ondemand/sampling_down_factor | no |  |
| 0x9 | 0x3 | /sys/devices/system/cpu/cpufreq/ondemand/sync_freq | no |  |
| 0x9 | 0x4 | /sys/devices/system/cpu/cpufreq/ondemand/optimal_freq | no |  |
| 0x9 | 0x5 | /sys/devices/system/cpu/cpufreq/ondemand/enable_stepup | no |  |
| 0x9 | 0x6 | /sys/devices/system/cpu/cpufreq/ondemand/max_intermediate_steps | no |  |
| 0x9 | 0x7 | /dev/cpuctl/cpu.notify_on_migrate | no |  |
| 0xA | 0x0 | /sys/class/kgsl/kgsl-3d0/default_pwrlevel | yes |  |
| 0xA | 0x1 | /sys/class/kgsl/kgsl-3d0/min_pwrlevel | yes |  |
| 0xA | 0x2 | /sys/class/kgsl/kgsl-3d0/max_pwrlevel | yes |  |
| 0xA | 0x3 | /sys/class/kgsl/kgsl-3d0/devfreq/min_freq | yes |  |
| 0xA | 0x4 | /sys/class/kgsl/kgsl-3d0/devfreq/max_freq | yes |  |
| 0xA | 0x5 | /sys/class/devfreq/soc:qcom,gpubw/min_freq | yes |  |
| 0xA | 0x6 | /sys/class/devfreq/soc:qcom,gpubw/max_freq | yes |  |
| 0xA | 0x7 | SPECIAL_NODE - gpu_disable_gpu_nap | no |  |
| 0xA | 0x8 | /sys/class/kgsl/kgsl/proc/%d/state | yes |  |
| 0xA | 0x9 | /sys/class/kgsl/kgsl/proc/%d/state | yes |  |
| 0xA | 0xA | SPECIAL_NODE - apply_value | yes |  |
| 0xA | 0xB | /sys/class/kgsl/kgsl-3d0/idle_timer | yes |  |
| 0xA | 0xC | /sys/class/kgsl/kgsl-3d0/min_clock_mhz | yes |  |
| 0xA | 0xD | /sys/class/kgsl/kgsl-3d0/touch_wake | yes |  |
| 0xA | 0xE | /sys/class/kgsl/kgsl-3d0/dcvs_tuning_mingap | yes |  |
| 0xA | 0xF | /sys/class/kgsl/kgsl-3d0/dcvs_tuning_numbusy | yes |  |
| 0xA | 0x10 | /sys/class/kgsl/kgsl-3d0/dcvs_tuning_penalty | yes |  |
| 0xB | 0x0 | SPECIAL_NODE - unsupported | yes |  |
| 0xB | 0x1 | SPECIAL_NODE - irq_balancer | yes |  |
| 0xB | 0x2 | /sys/module/cpu_boost/parameters/input_boost_freq | yes |  |
| 0xB | 0x3 | /proc/sys/vm/swap_ratio | yes |  |
| 0xB | 0x4 | StorageNode_path_is_figured_out_based_on_the_target_device | yes |  |
| 0xB | 0x5 | SPECIAL_NODE - dummy_or_keep_alive | yes |  |
| 0xB | 0x6 | /sys/module/process_reclaim/parameters/enable_process_reclaim | yes |  |
| 0xB | 0x7 | SPECIAL_NODE - disable_pasr | yes |  |
| 0xB | 0xB | SPECIAL_NODE - apply_value | yes |  |
| 0xB | 0xC | /proc/sys/walt/sched_pipeline | yes |  |
| 0xB | 0xF | SPECIAL_NODE - content_fps | yes |  |
| 0xB | 0x10 | /sys/devices/system/cpu/dynpf/enable_dynpf | yes |  |
| 0xB | 0x11 | /proc/sys/walt/input_boost/input_boost_ms | yes |  |
| 0xB | 0x12 | /proc/sys/walt/input_boost/input_boost_freq | no |  |
| 0xB | 0x13 | /sys/devices/platform/soc/1d84000.ufshc/qcom/boost_monitor_timer_ms | yes |  |
| 0xB | 0x14 | /sys/devices/platform/soc/1d84000.ufshc/qcom/boost_min_threshold | yes |  |
| 0xB | 0x15 | /sys/devices/platform/soc/1d84000.ufshc/qcom/boost_max_threshold | yes |  |
| 0xC | 0x0 | /sys/class/devfreq/soc:qcom,llccbw/min_freq | yes |  |
| 0xC | 0x1 | /sys/class/devfreq/soc:qcom,llccbw/bw_hwmon/io_percent | yes |  |
| 0xC | 0x2 | SPECIAL_NODE - llcbw_hwmon_hyst_opt | yes |  |
| 0xC | 0x3 | /sys/class/devfreq/soc:qcom,llccbw/bw_hwmon/sample_ms | yes |  |
| 0xC | 0x4 | /sys/class/devfreq/soc:qcom,cpu-llcc-ddr-bw/min_freq | yes |  |
| 0xC | 0x5 | /sys/class/devfreq/soc:qcom,cpu-llcc-ddr-bw/bw_hwmon/up_scale | yes |  |
| 0xC | 0x6 | /sys/class/devfreq/soc:qcom,cpu-llcc-ddr-bw/max_freq | yes |  |
| 0xC | 0x7 | /sys/class/devfreq/soc:qcom,cpu-llcc-ddr-bw/bw_hwmon/decay_rate | yes |  |
| 0xC | 0x8 | /sys/class/devfreq/soc:qcom,cpu-llcc-ddr-bw/bw_hwmon/io_percent | yes |  |
| 0xC | 0x9 | SPECIAL_NODE - cpubw_hwmon_hyst_opt | yes |  |
| 0xC | 0xA | /sys/class/devfreq/soc:qcom,cpu-llcc-ddr-bw/bw_hwmon/low_power_ceil_mbps | yes |  |
| 0xC | 0xB | /sys/class/devfreq/soc:qcom,cpu-llcc-ddr-bw/bw_hwmon/low_power_io_percent | yes |  |
| 0xC | 0xC | /sys/class/devfreq/soc:qcom,cpu-llcc-ddr-bw/polling_interval | yes |  |
| 0xC | 0xD | /sys/class/devfreq/soc:qcom,cpu-llcc-ddr-bw/bw_hwmon/sample_ms | yes |  |
| 0xC | 0xE | /sys/class/devfreq/soc:qcom,cpu-llcc-ddr-bw/bw_hwmon/idle_mbps | yes |  |
| 0xC | 0xF | /sys/devices/system/cpu/bus_dcvs/DDR/19091000.qcom,bwmon-ddr/min_freq | yes |  |
| 0xC | 0x10 | /sys/devices/system/cpu/bus_dcvs/DDR/19091000.qcom,bwmon-ddr/max_freq | yes |  |
| 0xC | 0x11 | /sys/class/devfreq/soc:qcom,cpu-llcc-ddr-bw/bw_hwmon/use_ab | yes |  |
| 0xC | 0x12 | /sys/devices/system/cpu/bus_dcvs/DDR/19091000.qcom,bwmon-ddr/ab_scale | yes |  |
| 0xC | 0x13 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/max_low_power_cluster_freqs | yes |  |
| 0xC | 0x14 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc-prime/max_low_power_cluster_freqs | yes |  |
| 0xC | 0x15 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/low_power_io_percent | yes |  |
| 0xC | 0x16 | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc-prime/low_power_io_percent | yes |  |
| 0xD | 0x0 | /sys/class/devfreq/soc:qcom,l3-cpu%d/min_freq | yes |  |
| 0xD | 0x1 | /sys/class/devfreq/soc:qcom,memlat-cpu0/mem_latency/ratio_ceil | yes |  |
| 0xD | 0x2 | /sys/class/devfreq/soc:qcom,memlat-cpu4/mem_latency/ratio_ceil | yes |  |
| 0xD | 0x3 | /sys/class/devfreq/soc:qcom,memlat-cpu0/mem_latency/stall_floor | yes |  |
| 0xD | 0x4 | /sys/class/devfreq/soc:qcom,memlat-cpu4/mem_latency/stall_floor | yes |  |
| 0xD | 0x5 | /sys/class/devfreq/soc:qcom,memlat-cpu0/min_freq | yes |  |
| 0xD | 0x6 | /sys/class/devfreq/soc:qcom,memlat-cpu4/min_freq | yes |  |
| 0xD | 0x7 | /sys/class/devfreq/soc:qcom,cpu0-cpu-llcc-lat/min_freq | yes |  |
| 0xD | 0x8 | /sys/class/devfreq/soc:qcom,cpu0-cpu-llcc-lat/mem_latency/ratio_ceil | yes |  |
| 0xD | 0x9 | /sys/class/devfreq/soc:qcom,cpu4-cpu-llcc-lat/mem_latency/ratio_ceil | yes |  |
| 0xD | 0xA | /sys/class/devfreq/soc:qcom,cpu0-cpu-llcc-lat/mem_latency/stall_floor | yes |  |
| 0xD | 0xB | /sys/class/devfreq/soc:qcom,cpu4-cpu-llcc-lat/mem_latency/stall_floor | yes |  |
| 0xD | 0xC | /sys/class/devfreq/soc:qcom,cpu0-llcc-ddr-lat/min_freq | yes |  |
| 0xD | 0xD | /sys/class/devfreq/soc:qcom,cpu0-llcc-ddr-lat/mem_latency/ratio_ceil | yes |  |
| 0xD | 0xE | /sys/class/devfreq/soc:qcom,cpu4-llcc-ddr-lat/mem_latency/ratio_ceil | yes |  |
| 0xD | 0xF | /sys/class/devfreq/soc:qcom,cpu0-llcc-ddr-lat/mem_latency/stall_floor | yes |  |
| 0xD | 0x10 | /sys/class/devfreq/soc:qcom,cpu4-llcc-ddr-lat/mem_latency/stall_floor | yes |  |
| 0xD | 0x11 | /sys/class/devfreq/18321000.qcom,devfreq-l3:qcom,cpu%d-cpu-l3-lat/max_freq | yes |  |
| 0xD | 0x12 | /sys/class/devfreq/soc:qcom,cpu0-cpu-ddr-latfloor/min_freq | yes |  |
| 0xD | 0x13 | /sys/class/devfreq/soc:qcom,cpu0-cpu-ddr-latfloor/max_freq | yes |  |
| 0xD | 0x14 | /sys/class/devfreq/soc:qcom,cpu0-cpu-llcc-lat/max_freq | yes |  |
| 0xD | 0x15 | /sys/class/devfreq/soc:qcom,cpu0-llcc-ddr-lat/max_freq | yes |  |
| 0xD | 0x16 | /sys/devices/system/cpu/bus_dcvs/L3/soc:qcom,memlat:l3:prime/min_freq | yes |  |
| 0xD | 0x17 | /sys/devices/system/cpu/bus_dcvs/LLCC/soc:qcom,memlat:llcc:silver/min_freq | yes |  |
| 0xD | 0x18 | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:silver/min_freq | yes |  |
| 0xD | 0x19 | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:gold/freq_scale_pct | yes |  |
| 0xD | 0x1A | /sys/devices/system/cpu/bus_dcvs/memlat_settings/sample_ms | yes |  |
| 0xD | 0x1B | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:gold-compute/max_freq | yes |  |
| 0xD | 0x1C | /sys/devices/system/cpu/bus_dcvs/LLCC/soc:qcom,memlat:llcc:gold-compute/max_freq | yes |  |
| 0xD | 0x1D | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:prime-latfloor/ipm_ceil | yes |  |
| 0xD | 0x1E | /sys/devices/system/cpu/bus_dcvs/DDR/memlat/adaptive_high_freq | yes |  |
| 0xD | 0x1F | /sys/devices/system/cpu/bus_dcvs/DDR/memlat/adaptive_low_freq | yes |  |
| 0xD | 0x20 | /sys/devices/system/cpu/bus_dcvs/L3/soc:qcom,memlat:l3:gold/min_freq | yes |  |
| 0xD | 0x21 | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:prime/min_freq | yes |  |
| 0xD | 0x22 | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:gold/min_freq | yes |  |
| 0xD | 0x23 | /sys/devices/system/cpu/bus_dcvs/LLCC/soc:qcom,memlat:llcc:gold/min_freq | yes |  |
| 0xD | 0x24 | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:gold/spm_thres | yes |  |
| 0xD | 0x25 | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:prime/spm_thres | yes |  |
| 0xD | 0x26 | /sys/devices/system/cpu/bus_dcvs/DDR/boost_freq | yes |  |
| 0xD | 0x27 | /sys/devices/system/cpu/bus_dcvs/L3/boost_freq | yes |  |
| 0xD | 0x28 | /sys/devices/system/cpu/bus_dcvs/LLCC/boost_freq | yes |  |
| 0xD | 0x29 | /sys/devices/system/cpu/bus_dcvs/DDRQOS/boost_freq | yes |  |
| 0xD | 0x2A | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:gold/max_freq | yes |  |
| 0xD | 0x2B | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:prime/max_freq | yes |  |
| 0xD | 0x2C | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:prime-latfloor/max_freq | yes |  |
| 0xD | 0x2D | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:silver/max_freq | yes |  |
| 0xD | 0x2E | /sys/devices/system/cpu/bus_dcvs/LLCC/soc:qcom,memlat:llcc:gold/max_freq | yes |  |
| 0xD | 0x2F | /sys/devices/system/cpu/bus_dcvs/LLCC/soc:qcom,memlat:llcc:silver/max_freq | yes |  |
| 0xE | 0x0 | /sys/class/devfreq/soc:qcom,npu-npu-llcc-bw/bw_hwmon/sample_ms | yes |  |
| 0xE | 0x1 | /sys/class/devfreq/soc:qcom,npu-npu-llcc-bw/bw_hwmon/io_percent | yes |  |
| 0xE | 0x2 | SPECIAL_NODE - npu_llcbw_hwmon_hyst_opt | yes |  |
| 0xE | 0x3 | /sys/class/devfreq/soc:qcom,npu-llcc-ddr-bw/bw_hwmon/sample_ms | yes |  |
| 0xE | 0x4 | /sys/class/devfreq/soc:qcom,npu-llcc-ddr-bw/bw_hwmon/io_percent | yes |  |
| 0xE | 0x5 | SPECIAL_NODE - npu_ddr_llcbw_hwmon_hyst_opt | yes |  |
| 0xF | 0x0 | /proc/sys/walt/sched_asymcap_boost | yes |  |
| 0xF | 0x1 | /proc/sys/walt/task_load_boost | yes |  |
| 0xF | 0x2 | /proc/sys/walt/sched_cluster_util_thres_pct | yes |  |
| 0xF | 0x3 | /proc/sys/walt/sched_idle_enough | yes |  |
| 0xF | 0x4 | /proc/sys/walt/sched_em_inflate_pct | yes |  |
| 0xF | 0x5 | /proc/sys/walt/sched_em_inflate_thres | yes |  |
| 0xF | 0x6 | /proc/sys/walt/sched_heavy_nr | yes |  |
| 0xF | 0x7 | /proc/sys/walt/cluster%d/smart_freq/ipc_freq_levels | yes |  |
| 0xF | 0x8 | /proc/sys/walt/sched_max_freq_partial_halt | yes |  |
| 0xF | 0x9 | /proc/sys/walt/sched_idle_enough_clust | yes |  |
| 0xF | 0xA | /proc/sys/walt/sched_cluster_util_thres_pct_clust | yes |  |
| 0xF | 0xB | /proc/sys/walt/sched_walt_rotate_big_tasks | yes |  |
| 0xF | 0xC | /dev/cpuset/audio-app/cpus | yes |  |
| 0xF | 0xD | /proc/sys/walt/sched_pipeline_util_thres | yes |  |
| 0xF | 0xE | /proc/sys/walt/cluster%d/cluster%d/load_sync_settings%s | yes |  |
| 0xF | 0xF | /proc/sys/walt/sched_pipeline_busy_boost_pct | yes |  |
| 0xF | 0x10 | /proc/sys/walt/sched_pipeline_special_task_util_thres | yes |  |
| 0xF | 0x11 | /proc/sys/walt/sched_pipeline_non_special_task_util_thres | yes |  |
| 0xF | 0x12 | /proc/sys/walt/sched_pipeline_pin_thres_low_pct | yes |  |
| 0xF | 0x13 | /proc/sys/walt/sched_pipeline_pin_thres_high_pct | yes |  |
| 0xF | 0x14 | /proc/sys/walt/cluster%d/smart_freq/ipc_freq_levels | yes |  |
| 0xF | 0x15 | /proc/sys/walt/sched_ed_boost | yes |  |
| 0xF | 0x16 | /proc/sys/walt/sched_pipeline_special | no |  |
| 0xF | 0x17 | /proc/sys/walt/cluster%d/smart_freq/legacy_freq_levels | yes |  |
| 0xF | 0x18 | /proc/sys/walt/sched_single_thread_pipeline | yes |  |
| 0xF | 0x19 | /proc/sys/walt/sched_pipeline_rearrange_delay_ms | yes |  |
| 0xF | 0x1A | /proc/sys/walt/sched_util_busy_hyst_cpu_util | no |  |
| 0xF | 0x1B | /proc/sys/walt/sched_force_frequent_yielder | yes |  |
| 0xF | 0x1C | /proc/sys/walt/sched_sibling_cluster | yes |  |
| 0x10 | 0x0 | /proc/sys/kernel/sched_util_clamp_min | no |  |
| 0x10 | 0x1 | /proc/sys/kernel/sched_util_clamp_max | no |  |
| 0x10 | 0x2 | /sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq | no |  |
| 0x10 | 0x3 | /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq | no |  |
| 0x11 | 0x0 | /config/qcom_mpam/%s/tasks | yes | 7 |
| 0x11 | 0x1 | /config/qcom_mpam/%s/schemata | yes | 7 |
| 0x11 | 0x2 | /config/platform_mpam/slc/apps/partid0/schemata | yes | 7 |
| 0x11 | 0x3 | /config/platform_mpam/slc/apps/partid1/schemata | yes | 7 |
| 0x11 | 0x4 | /config/platform_mpam/slc/gpu/schemata | yes | 7 |
| 0x11 | 0x5 | /config/platform_mpam/slc/nsp/schemata [sun,tuna] | yes | 7 |
| 0x11 | 0x6 | /config/platform_mpam/noc_bw/cpu/schemata [tuna,kera] | yes | 7 |
| 0x11 | 0x7 | /config/platform_mpam/noc_bw/gpu/schemata | yes | 7 |
| 0x11 | 0x8 | /config/platform_mpam/noc_bw/nsp/schemata | yes | 7 |
| 0x12 | 0x0 | /proc/sys/walt/sched_auto_penalty | yes |  |
| 0x13 | 0x0 | /dev/cpuctl/camera-daemon/cpu.shares | yes |  |
| 0x13 | 0x1 | /dev/cpuctl/top-app/cpu.shares | yes |  |
| 0x13 | 0x2 | /dev/cpuctl/background/cpu.shares | yes |  |
| 0x3 | 0xb |  | no | override  sched_spill_nr_run |
| 0x3 | 0xc |  | no | override  sched_static_cpu_pwr_cost |
| 0x3 | 0xd |  | no | override  sched_restrict_cluster_spill |
| 0x3 | 0x1a | /sys/devices/system/cpu/cpu0/cpufreq/walt/boost |  | override   |
| 0x3 | 0x1b |  | no | override   |
| 0x3 | 0x1c |  | no | override   |
| 0x3 | 0x1d | /proc/sys/walt/sched_busy_hysteresis_enable_cpus |  | override   |
| 0x3 | 0x1e | /proc/sys/walt/sched_min_task_util_for_colocation |  | override   |
| 0x3 | 0x1f | /proc/sys/walt/sched_min_task_util_for_boost |  | override   |
| 0x3 | 0x2a |  | no | override  sched_prefer_spread |
| 0x3 | 0x2c |  | no | override   |
| 0x3 | 0x2d |  | no | override   |
| 0x3 | 0x3c | /proc/sys/walt/sched_wake_up_idle |  | override   |
| 0x3 | 0x3d | /proc/sys/walt/%s | yes | override   |
| 0x5 | 0xf | /sys/devices/system/cpu/cpu0/cpufreq/walt/hispeed_freq |  | override   |
| 0x6 | 0xa |  | no | override   |
| 0x6 | 0xb | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc/up_scale |  | override tuna,kera  |
| 0x6 | 0xc |  | no | override tuna  |
| 0x6 | 0xd | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc/io_percent |  | override tuna,kera  |
| 0x6 | 0xe | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc |  | override tuna,kera  |
| 0x6 | 0xf | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc/sample_ms |  | override tuna,kera  |
| 0x6 | 0x1c | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc/second_ab_scale | yes | override tuna,kera  |
| 0x6 | 0x1e | /sys/devices/system/cpu/bus_dcvs/LLCC/240b7400.qcom,bwmon-llcc/ab_scale | yes | override tuna,kera new frequency opcodes for  MEDIUM_CPU_LLCC_BW nodes |
| 0x6 | 0x1a | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/max_freq | no | override tuna,kera  |
| 0x6 | 0x1b | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/second_ab_scale | no | override tuna,kera  |
| 0x6 | 0x1d | /sys/devices/system/cpu/bus_dcvs/LLCC/240b3400.qcom,bwmon-llcc-gold/ab_scale | no | override tuna,kera  |
| 0xa | 0x5 |  | no | override   |
| 0xa | 0x6 |  | no | override   |
| 0xa | 0x8 |  | no | override   |
| 0xa | 0x9 |  | no | override   |
| 0xb | 0x2 | /proc/sys/walt/input_boost/input_boost_freq | no | override   |
| 0xb | 0x3 |  | no | override   |
| 0xb | 0x6 |  | no | override  disable_ppr |
| 0xb | 0x10 |  | no | override   |
| 0xb | 0xb | SPECIAL_NODE - apply_value |  | override   |
| 0xb | 0x12 | /proc/sys/walt/input_boost/input_boost_freq |  | override  GPU |
| 0xa | 0xa | SPECIAL_NODE - apply_value |  | override  LLCC_DDR_BW old opcodes unsupported |
| 0xc | 0x0 |  | no | override   |
| 0xc | 0x1 |  | no | override   |
| 0xc | 0x2 |  | no | override   |
| 0xc | 0x3 |  | no | override   |
| 0xc | 0x4 |  | no | override  LLCC_DDR_BW new opcodes |
| 0xc | 0x5 | /sys/devices/system/cpu/bus_dcvs/DDR/24091000.qcom,bwmon-ddr/up_scale |  | override tuna,kera  |
| 0xc | 0x6 |  | no | override  llcc ddr max freq |
| 0xc | 0x7 | /sys/devices/system/cpu/bus_dcvs/DDR/24091000.qcom,bwmon-ddr/decay_rate |  | override tuna,kera  |
| 0xc | 0x8 | /sys/devices/system/cpu/bus_dcvs/DDR/24091000.qcom,bwmon-ddr/io_percent |  | override tuna,kera  |
| 0xc | 0x9 | /sys/devices/system/cpu/bus_dcvs/DDR/24091000.qcom,bwmon-ddr |  | override tuna,kera  |
| 0xc | 0xa |  | no | override   |
| 0xc | 0xb | /sys/devices/system/cpu/bus_dcvs/DDR/24091000.qcom,bwmon-ddr/low_power_io_percent |  | override tuna,kera  |
| 0xc | 0xc |  | no | override   |
| 0xc | 0xd | /sys/devices/system/cpu/bus_dcvs/DDR/24091000.qcom,bwmon-ddr/sample_ms |  | override tuna,kera  |
| 0xc | 0xe | /sys/devices/system/cpu/bus_dcvs/DDR/24091000.qcom,bwmon-ddr/idle_mbps |  | override tuna,kera  |
| 0xc | 0xf | /sys/devices/system/cpu/bus_dcvs/DDR/24091000.qcom,bwmon-ddr/min_freq |  | override tuna,kera  |
| 0xc | 0x10 | /sys/devices/system/cpu/bus_dcvs/DDR/24091000.qcom,bwmon-ddr/max_freq |  | override tuna,kera  |
| 0xc | 0x11 |  | no | override   |
| 0xc | 0x12 | /sys/devices/system/cpu/bus_dcvs/DDR/24091000.qcom,bwmon-ddr/ab_scale |  | override tuna,kera  |
| 0xc | 0x15 |  | no | override tuna,kera  |
| 0xc | 0x16 |  | no | override tuna,kera  |
| 0xd | 0x0 |  | no | override   |
| 0xd | 0x1 |  | no | override   |
| 0xd | 0x2 |  | no | override   |
| 0xd | 0x3 |  | no | override   |
| 0xd | 0x4 |  | no | override   |
| 0xd | 0x5 |  | no | override   |
| 0xd | 0x6 |  | no | override   |
| 0xd | 0x7 |  | no | override   |
| 0xd | 0x8 |  | no | override   |
| 0xd | 0x9 | /sys/devices/system/cpu/bus_dcvs/LLCC/soc:qcom,memlat:llcc:gold/ipm_ceil |  | override   |
| 0xd | 0xa |  | no | override   |
| 0xd | 0xb |  | no | override   |
| 0xd | 0xc |  | no | override   |
| 0xd | 0xd |  | no | override   |
| 0xd | 0xe | /sys/devices/system/cpu/bus_dcvs/DDR/soc:qcom,memlat:ddr:gold/ipm_ceil |  | override   |
| 0xd | 0xf |  | no | override   |
| 0xd | 0x10 |  | no | override   |
| 0xd | 0x11 |  | no | override   |
| 0xd | 0x12 |  | no | override   |
| 0xd | 0x13 |  | no | override   |
| 0xd | 0x14 |  | no | override   |
| 0xd | 0x15 |  | no | override   |
| 0xd | 0x16 |  | no | override   |
| 0xd | 0x17 |  | no | override   |
| 0xd | 0x18 |  | no | override   |
| 0xd | 0x20 |  | no | override   |
| 0xd | 0x24 |  | no | override   |
| 0xd | 0x25 |  | no | override   |
| 0xd | 0x27 |  | no | override   |
| 0xd | 0x2a |  | yes | override tuna  |
| 0xd | 0x2b |  | yes | override tuna  |
| 0xd | 0x2c |  | yes | override tuna  |
| 0xd | 0x2d |  | yes | override tuna  |
| 0xd | 0x2e |  | yes | override tuna  |
| 0xd | 0x2f |  | yes | override tuna  |
| 0xe | 0x0 |  | no | override   |
| 0xe | 0x1 |  | no | override   |
| 0xe | 0x3 |  | no | override   |
| 0xe | 0x4 |  | no | override   |
| 0xf | 0x1a |  | yes | override   |

---

## 4. `powerhint.xml` de esta ROM

- 154 `<Config>` totales; **68 aplican a `sun`** (target `"sun"` o `"sun,tuna"`; `"sun, tuna"` con espacio es un typo de Xiaomi: 1 config `0x00001330` que probablemente no matchea `sun` por el espacio). Los targets `kera` (22) y `tuna` (60) son otros SoCs.
- IDs presentes en `sun`: `0x1203` (video encode 30 fps), `0x1206` (sustained performance), `0x1207` (VR), `0x1301` (VR sustained), `0x130A`–`0x1312` (QVR levels; bloque común con límites CPU/GPU), `0x1330`–`0x1339`, `0x1340`–`0x1376`, `0x1502/1504/1505/1506`, `0x15E0`.
- Ejemplo `0x130A` (sun,tuna): `0x40800000=0x386` (902 kHz), `0x40804000=0x82C` (2092 kHz), `0x40800100=0x253` (595 kHz), `0x40804100=0x506` (1286 kHz), `0x40800200=0x399` (921 kHz), `0x40804200=0x840` (2112 kHz), `0x42804000=9`, `0x42808000=5`. Coincide con los comentarios XML: “B CPU min ~0.902 GHz / max ~2.092 GHz; L CPU ~0.595/1.286; P CPU ~0.921/2.112; GPU min pwrlevel 9 (315 MHz) / max pwrlevel 5 (540 MHz); Min Big CPUs 3; Min Prime CPUs 1; Indefinite”. **[INF]** En `sun` de 4 clústeres, `B`=clúster grande (cpu2-4), `L`=clúster bajo (cpu0-1, “silver/little”), `P`=prime (cpu7); el clúster 2 (titanium, cpu5-6) se controla con opcodes `0x40800300/0x40804300`… en otras configs `tuna`/`sun` (p. ej. `0x1363` usa `0x40804000/0x40804200/0x40800000/0x40800200`).
- Ejemplo `0x1334` (sun): `0x40400000=1` (SCHED_MIGT_EXCLUSIVE_ENABLE), `0x40800100=0x40C` (1036 kHz), `0x40800000=0x4CC` (1228 kHz), `0x40C20000=0x14`, `0x40C1C000=0x1E`.
- Ejemplo `0x1363` (sun): `0x40400000=1`, `0x40804000=1324800`, `0x40800000=1324800`, `0x40804200=1363200`, `0x40800200=1363200` (frecuencias directamente en kHz).
- Los hints se aplican con `Timeout` (la mayoría `0` = sin timeout/indefinido hasta release; otros con duración), `Enable="true"`; `libqti-perfd` mantiene un contador de referencias por recurso para restaurar el valor previo al liberar (strings `Perflock acquire/release call for resource index`, `default_values` en `/data/vendor/perfd`).

### 4.1 Opcodes más frecuentes en `sun` (frecuencia de aparición y lectura) **[XML]**

| Opcode | Apariciones | Lectura |
|--------|------------:|---------|
| `0x5fc00000`, `0x5fc04000` | 54 c/u | recurso core/task de Qualcomm, valor típico `0x3F`/`0x7F` (máscara de CPUs?) **[?]** |
| `0x40ce0200` | 38 | bus/L3/DDR empaquetado (2×16 bits) **[?]** |
| `0x40800000` | 36 | MIN_FREQ clúster big/silver |
| `0x4185c000/41854000/41858000`, `0x4183c000/41834000/41838000` | 30-33 c/u | bloque wake/placement (pares `0x21,0x64,0`) **[?]** |
| `0x41440000`, `0x41444000` | 30/29 | `PL_BIG` / control PL (0/1) |
| `0x40804000`, `0x40800200`, `0x40804200` | 28/27/27 | MAX_FREQ big / MIN_FREQ prime / MAX_FREQ prime |
| `0x41008000`, `0x41008200` | 25 c/u | sched/cgroup migración **[?]** |
| `0x42808000` | 24 | GPU (familia `0x4280xxxx`) |
| `0x40400000` | 20 | MPCTLV3_SCHED_MIGT_EXCLUSIVE_ENABLE |
| `0x43c0c000` | 19 | memlat/DDR/L3 **[?]** |
| `0x40800100`, `0x40804100` | 10 c/u | MIN/MAX_FREQ “little”/cluster0 |
| `0x40408000` | 10 | LPM_BIAS_HYST / sched_busy_hyst_ns |

---

## 5. `perfboostsconfig.xml` (perf2-hal)

- 243 `<Config>`; **129 con `Target="sun"`**. IDs más usados en `sun`: `0x1080` (33), `0x1087` (20), `0x1081` launch boost (9), `0x1094` (8), `0x109B` (8), `0x1097` (7), `0x1098/1099/109A` (6 c/u), `0x10A6` (6), `0x11A0` (5), `0x1082` (2). Cada uno tiene `Type` (1..N) y `Timeout` ms; `perfboostselection.xml` elige el Type/duración según app/actividad.
- Opcodes más usados en `sun`: `0x40c00000` (SCHEDBOOST, 72), `0x40808200` (59), `0x41000000` (59), `0x40808000` (53), `0x4080c000`/`0x4080c200` (52 c/u), `0x40c74000` (50), `0x40408000` (50), `0x40c78000`/`0x40c7c000` (46 c/u), `0x41000200` (39), `0x40ce0200` (38), `0x40800000` (30), `0x41844000` (29), `0x5fcc0000` (18), `0x40ca4000` (17), `0x42834000` (16), `0x5fc00000` (16), `0x43468000` (16), `0x40804000` (15), `0x40804200` (14), `0x40800200` (14).
- Ejemplo `Id=0x1081 Type=1 Timeout=1500 Target="sun"` (~línea 38): `0x40C00000=5` (SCHED boost full?), `0x40804000=2745`, `0x40804200=4089`, `0x40800000=2745`, `0x40800200=4089` kHz, `0x41848000=0x127A78` (1.211.000 kHz LLCC max), `0x41844000=0x127A78`, `0x42C10000=1`, `0x43488000=0x47B760` (4.701.000 kHz DDR lat gold), `0x42834000=1`, `0x4100C000=3`, `0x42C50000=0x3FF`, `0x42C54000=0x400`… Es el “app launch boost” de 1.5 s: SCHED boost + subida de mínimos de CPU a 2.745/4.089 GHz + LLCC/DDR a máximo + GPU touch wake.
- Ejemplo `Type=3 Timeout=15000 Target="sun"` (game launch, ~línea 63): `0x40C00000=3`, `0x40C74000=0xFF`, `0x40408000=0x63`, `0x40CE0200=0x003C0028`, `0x42C50000=0x3FF`, `0x42C54000=0x400`, `0x5FCC0000=0`.
- `perfconfigstore.xml`/`targetconfig.xml` definen mapeos de app/actividad→boost y parámetros de perf; `qapeboostsconfig.xml` (44 configs) es el equivalente para el motor QAPE/gaming (usado por `vendor.qti.snapdragonServices.qape`).

---

## 6. Correspondencia con nodos del kernel observados en runtime

| Opcode(s) XML | Recurso Major/Minor | Nodo final (override del target) | Observado en el dispositivo (`HYPEROS_POWER_ARCHITECTURE.md`) |
|---------------|---------------------|----------------------------------|--------------------------------------------------------------|
| `0x40C00000` | 0x3:0x0 | `/proc/sys/walt/sched_boost` | existe, lectura denegada a `shell` |
| `0x40800000/100/200/300`, `0x40804000/4100/4200/4300` | 0x2:0x0 / 0x2:0x1 y familia WALT | `/sys/kernel/msm_performance/parameters/cpu_min_freq` y `cpu_max_freq` (antes `/sys/module/msm_performance/...` en common) | `/sys/kernel/msm_performance/parameters/{cpu_min_freq,cpu_max_freq}` existen, denegados |
| `0x40408000` | 0x1:0x2 | `/proc/sys/walt/sched_busy_hyst_ns` (override) | existe |
| `0x40808000/8200/...`, `0x4080C000/C200/...` | 0x2:0x2/0x3/0x5/0x6 y 0xF/0x5 | `policy0/walt/adaptive_low_freq`, `adaptive_high_freq`, `adaptive_level_1`, `hispeed_cond_freq`, `rtg_boost_freq`, `hispeed_freq`, `pl`, `up/down_rate_limit_us` | nodos `policy*/walt/*` (algunos listados por common XML; en `yupei` el sysfs `walt` está en `policyN/walt/` o `/proc/sys/walt`) |
| `0x40400000` | SPECIAL (`SCHED_MIGT_EXCLUSIVE_ENABLE`) | lógica en `libqti-perfd` (no sysfs directo) | — |
| GPU `0x42804000/8000/C000/...` | 0xA:0x0–0x10 | `/sys/class/kgsl/kgsl-3d0/{min_pwrlevel,max_pwrlevel,devfreq/min_freq,devfreq/max_freq,idle_timer,touch_wake,dcvs_tuning_*}` | `/sys/class/kgsl*` denegado a `shell`; existen |
| `0x4303C000`, `0x43488000`, `0x43468000` | 0xC/0xD | `/sys/devices/system/cpu/bus_dcvs/DDR/...`, `LLCC/...`, `L3/...`, `memlat_settings` | `bus_dcvs` parcialmente legible (`L3`, `LLCC`, `DDR` OPPs) |
| `0x41844000/41848000` | 0x6/0xC | `/sys/devices/system/cpu/bus_dcvs/LLCC/...`, `DDR/...bwmon...` | existen |

---

## 7. Metodología y limitaciones

- **Confirmado:** listado completo de recursos Major/Minor y nodos (generado de XML), overrides de target, IDs y opcodes usados en `sun`, ejemplos de decodificación con valores reales, cadenas y símbolos de `libqti-perfd`/`perf2-hal`.
- **No confirmado:** el mapeo exacto de todos los opcodes legacy (especialmente familias `0x5FC0xxxx`, `0x40CExxxx`, `0x4183xxxx`, `0x4185xxxx`, `0x40C4xxxx`, `0x43Cxxxxx`) y las transformaciones de valor (`mapped value`, índices de clúster/pwrlevel). `libqti-perfd.so` tiene 758 funciones dinámicas y tablas en `.rodata`; el siguiente paso es desensamblarlo en Ghidra (en PC) y localizar las tablas de mapeo `old opcode → resource index` y `OptsHandler::*`. Las pruebas runtime (escribir un hint con `perf_hint`/`IPerf` y trazar `waltgov_next_freq`/`msm_performance`) requieren root o cliente AIDL con permisos.
