# YUPEI_GPU_MEMORY_DVFS — GPU Adreno/KGSL, devfreq, bus_dcvs, memlat, DDRQOS, L3/LLCC

**Dispositivo:** `yupei` / SM8735P, Adreno 825, kernel 6.6.118 observado, sin root.
**Fuentes:** **[YUPEI-SRC]** `MiCode/Xiaomi_Kernel_OpenSource:yupei-w-oss` — `drivers/devfreq/governor_msm_adreno_tz.c`, `governor_gpubw_mon.c`, `governor.h`, `drivers/devfreq/devfreq.c`, `drivers/soc/qcom/dcvs/{dcvs.c,memlat.c,bwmon.c,bwmon.h,dcvs_epss.c,dcvs_icc.c,dcvs_fp.c,cpufreq_stats_scmi_v*.c}`; **[ONYX-SRC]** `seventeen` (6.6.144) para contraste; **[OBS]** `HYPEROS_POWER_ARCHITECTURE.md` y lecturas del dispositivo; **[INF]**; **[?]**.

## 0. Observado en el dispositivo **[OBS]**

- GPU: **Adreno 825** (`dumpsys SurfaceFlinger`: `GLES: Qualcomm, Adreno (TM) 825, OpenGL ES 3.2 V@0800.75.1`, Vulkan `adreno`), `ro.hardware.egl=adreno`.
- Plataforma KGSL: `/sys/devices/platform/soc/3d00000.qcom,kgsl-3d0` con `devfreq/3d00000.qcom,kgsl-3d0`; módulos `msm_kgsl`, `governor_msm_adreno_tz`, `governor_gpubw_mon`, `gpu_mem`, `adreno_dispatch_job`; hilos `kgsl_hwsched`, `kgsl-events`, kworkers `kgsl`. `dumpsys SurfaceFlinger` reporta `GPU missed frame count: 6493`.
- **Restringido a `shell`:** `/sys/class/kgsl` y `/sys/class/kgsl/kgsl-3d0` (Permission denied); `/sys/kernel/gpu/{gpu_busy,gpu_clock,gpu_freq_table,gpu_max_clock,gpu_min_clock,gpu_model,gpu_tmu}` (existen, Permission denied); directorio devfreq de KGSL y `/sys/class/devfreq` (Permission denied). No se pudieron leer frecuencias/niveles de potencia GPU reales.
- Térmica GPU: zonas `gpu-0..5` (43–45 °C en la captura; 42.2–43.8 °C por HAL), cooling devices `kgsl` (max 10), `gpu` (max 10), `gpu_dump_skip_cdev` (módulo).
- **DVFS de bus legible** (`/sys/devices/system/cpu/bus_dcvs/`):

| Recurso | `cur_freq` | `hw_min` | `hw_max` | `boost_freq` | Frequencias disponibles |
|---------|-----------|----------|----------|--------------|--------------------------|
| DDR | Permission denied | 547000 | 4761600 | 547000 | 547000 1353600 1555200 1708000 2092800 2736000 3187200 3686400 4224000 4761600 |
| DDRQOS | 0 | 0 | 1 | 0 | 0 1 |
| L3 | 1804800 | 364800 | 1804800 | 364800 | 364800 518400 614400 806400 902400 998400 1094400 1209600 1344000 1497600 1593600 1804800 |
| LLCC | 806000 | 350000 | 1211200 | 350000 | 350000 533000 600000 806000 933000 1066000 1211200 |

- Subdirectorios DDR: `memlat` y consumidores `soc:qcom,memlat:ddr:{silver,prime,prime-latfloor,gold-compute}`; `memlat_settings/{cpucp_sample_ms,sample_ms,hlos_cpucp_offset,cpucp_log_level,flush_cpucp_log}`.
- IRQs `240b7400.qcom,bwmon-llcc` (1.33 M) y `24091000.qcom,bwmon-ddr` (0.42 M) activas; `apps_rsc-drv-2` (4.52 M), `qcom_cpucp` (33), `hfi` (0.57 M), `msm-vidc` (0.35 M), `msm_drm` (0.55 M).
- Módulos relacionados: `qcom_cpucp`, `cpucp_fast`, `cpucp_log`, `qcom_scmi_client`/SCMI (`scmi_cpufreq`, `cpufreq_stats_scmi_v2/v3`), `c1dcvs`/`c1dcvs_scmi*`, `dynpf_scmi`, `qnoc_qos`, `qti_devfreq_cdev`, `ddr_cdev`, `bcl_*`, `mca_*`, `msm_video`, `msm_eva` (EVA), `msm_mmrm`; `/sys/devices/system/cpu/bus_dcvs` y `/sys/devices/system/cpu/c1dcvs`, `/sys/devices/system/cpu/dynpf`, `/sys/devices/system/cpu/cpufreq_stats_scmi_v*.c` presentes en árbol.
- **No hay** `bus_dcvs/cur_freq` de DDR legible; no se puede confirmar frecuencia DDR actual ni si el voto viene de CPUCp (firmware) o kernel sin root.

---

## 1. Subsistema GPU (KGSL + devfreq)

### 1.1 KGSL **[OBS + INF; código KGSL no incluido en los árboles públicos descargados]**

- `msm_kgsl` es el driver DRM/KGSL de Qualcomm (kernel vendor). Expone `/sys/class/kgsl/kgsl-3d0/*` (normalmente: `devfreq/cur_freq`, `devfreq/governor`, `gpuclk`, `gpubusy`, `pwrlevels`, `min_pwrlevel`, `max_pwrlevel`, `thermal_pwrlevel`, `force_clk_on`, `idle_timer`, `gpu_model`, `gpu_freq_table`, `gpu_tmu`, `gpu_busy`). En el dispositivo esos nodos existen (`/sys/kernel/gpu` enlaza/duplica algunos) pero están restringidos a `shell` **[OBS]**.
- El scheduler de GPU es **por hardware** (`kgsl_hwsched`), con ringbuffers/dispatch jobs (`adreno_dispatch_job`); el driver registra un **devfreq device** (`3d00000.qcom,kgsl-3d0/devfreq/3d00000.qcom,kgsl-3d0`) cuyo `profile` provee `freq_table`, `get_dev_status`, `get_cur_freq`, etc., y cuyo gobernador es **`msm_adreno_tz`** (o `gpubw_mon` como segundo devfreq para el bus, ver §1.3) **[INF a partir de los módulos y governor files]**.
- **Runtime PM:** `msm_kgsl` usa `pm_runtime` con `idle_timer`/`force_clk_on`, `suspend`/`resume` (el governor `tz_handler` recibe eventos `DEVFREQ_GOV_SUSPEND`/`RESUME`), y votos de clk/regulador/interconnect por el `gpu_qtb`/`24100000.interconnect` (devlinks observados). Con pantalla apagada, el GPU entra en `runtime_suspend` si no hay contexto activo; no verificable el estado real sin root **[?]**.

### 1.2 `governor_msm_adreno_tz` **[YUPEI-SRC governor_msm_adreno_tz.c]**

- Es un gobernador devfreq que **delega la decisión de nivel en el firmware TrustZone/QSEE** (TZ) mediante llamadas SCM/QSEECOM con memoria compartida (`qtee_shmbridge`):
  - IDs de mensaje: `TZ_UPDATE_ID` (0x4) / `TZ_RESET_ID` (0x3) / `TZ_INIT_ID` (0x6), y variantes 64-bit `TZ_RESET_ID_64=0x7`, `TZ_UPDATE_ID_64=0x8`, `TZ_INIT_ID_64=0x9`, `TZ_V2_UPDATE_ID_64=0xA`, `TZ_V2_INIT_ID_64=0xB`, `TZ_V2_INIT_CA_ID_64=0xC`, `TZ_V2_UPDATE_WITH_CA_ID_64=0xD` (**context-aware**).
  - `tz_init()` negocia versión (`MAX_TZ_VERSION=0`), tabla `tz_pwrlevels[]` (freq table del perfil), flags (`priv->flags`, `ctxt_aware`, `disable_busy_time_burst`, `mod_percent`) y datos de contexto.
  - `__secure_tz_update_entry3(level, total_time, busy_time, context_count, priv)` envía un paquete con `(nivel actual, total_time, busy_time, context_count, ...)` y recibe el **delta de nivel** (`val`) a aplicar; `level += val`, clamp `[0, max_state-1]`; `*freq = freq_table[level]` (`tz_get_target_freq`, líneas 344-424).
- Lógica propia del kernel antes/después de TZ:
  - `stats = devfreq_update_stats(devfreq)` obtiene `total_time` y `busy_time` del KGSL;
  - `mod_percent` (sysfs, clamp 10..1000, default 100) escala `busy_time`; se acumula en `priv->bin.total_time/busy_time`;
  - si `total_time == 0` o `bin.total_time < FLOOR (5000)` o `bin.busy_time < MIN_BUSY (1000)` → no cambia frecuencia;
  - **burst**: si `!disable_busy_time_burst && bin.busy_time > CEILING (50000)` → `val = -1 * level` (salta directamente al nivel 0 = frecuencia máxima) sin consultar a TZ; si no, consulta TZ;
  - `compute_work_load()` normaliza `busy` por frecuencia máxima (`busy * current_freq / freq_table[0]`) y actualiza estadísticas `gpu_load` (% busy) y `suspend_time`;
  - sysfs de atributos (`gpu_load`, `suspend_time`, `mod_percent`, `bus_split`, `context_count`, `disable_busy_time_burst`, etc. vía `adreno_tz_attr_list`).
- **Conclusión:** la política de frecuencia GPU (cuánto subir/bajar por carga, histéresis, contexto) reside en **firmware TZ**; el kernel solo aporta muestras de busy/total y aplica el delta devuelto (más el atajo de burst y la exposición sysfs). Sin TZ/QSEE (p.ej. Linux mainline sin firmware secure) este gobernador no funciona; la alternativa mainline es `simple_ondemand`/`msm-adreno-tz` propio.

### 1.3 `governor_gpubw_mon` **[YUPEI-SRC governor_gpubw_mon.c]**

- Es un gobernador devfreq para un **devfreq de busmonitor** de GPU (`struct msm_busmon_extended_profile`), no para el core clock GPU: mide tráfico/espera de memoria de la GPU y emite votos de ancho de banda (IB/AB) al bus/interconnect.
- `devfreq_gpubw_get_target(df, &freq)`:
  - `devfreq_update_stats(df)` llena `last_status` y `xstats b` (con `gpu_time`, `ram_time`, `ram_wait`, `buslevel`, `gpu_minfreq`);
  - acumula `priv->bus.{total_time,gpu_time,ram_time,ram_wait}`; si `total_time < sampling_ms` del perfil → no decide;
  - `generate_hint(priv, b, *freq, b.gpu_minfreq)` produce un hint (prioridad/floor) para el bus;
  - calcula **ancho de banda**:
    - si `bus_profile->bus_width` definido: `norm_ab = ram_time / total_time`; `ab_mbytes = (norm_ab * width * 1e6) >> 20`, redondeado a `BW_STEP`; `percent_ab` para IB;
    - si no, `norm_ab = ram_time / total_time`; normaliza contra `norm_ab_max` (que se autoajusta al máximo observado, arrancando en 300) → `percent_ab = 100 * norm_ab / norm_ab_max`;
  - resetea contadores y devuelve `*freq` (normalmente `current_frequency` del devfreq de bus, no del core).
- Proporciona así al bus DDR/interconnect una señal basada en el **tiempo de espera de RAM de la GPU** (`ram_wait`) y no solo en la frecuencia GPU; `gpubw_mon` y `msm_adreno_tz` se complementan: uno fija el nivel GPU según TZ, el otro vota memoria/bus.

---

## 2. DVFS de bus, caché y memoria (Qualcomm DCVS)

### 2.1 `bus_dcvs` y `dcvs.c` **[YUPEI-SRC drivers/soc/qcom/dcvs/dcvs.c]**

- `qcom,dcvs` framework (módulo `qcom_cpufreq`/`dcvs` en el árbol) abstrae **hardware DCVS** (`struct dcvs_hw`: tabla de frecuencias, `boost_freq`, `cur_freq`, paths **fast/slow**, votantes) y **paths** (`DCVS_SLOW_PATH` agregado con `boost_freq` mínimo, `DCVS_FAST_PATH`).
- `get_target_freq(path, freq)`: redondea al alza en la tabla; en slow path aplica `max(freq, hw->boost_freq)`.
- `qcom_dcvs_sp_update()` agrega votos de múltiples clientes (votantes con nombre), calcula `new_freq`, y escribe en el hardware/firmware (SCMI/CPUCp o MMIO EPSS) mediante `qcom_dcvs_hw_*`/callbacks; sysfs `DDR/{cur_freq? ,hw_min_freq,hw_max_freq,boost_freq,available_frequencies}`, `L3/*`, `LLCC/*`, `DDRQOS/*` (observados en `/sys/devices/system/cpu/bus_dcvs` **[OBS]**) son la interfaz de este framework.
- **DDRQOS** (`0..1`) es un nodo de QoS binario (modo/prioridad) votado por consumidores (GPU/display/cámara/CPU) para forzar políticas de latencia/arbitraje DDR.
- Archivos adyacentes: `bwmon.c` (monitores hardware de ancho de banda con contadores y umbrales/IRQ: `240b7400.qcom,bwmon-llcc`, `24091000.qcom,bwmon-ddr` **[OBS IRQ]**), `dcvs_epss.c`, `dcvs_icc.c`, `bwprof.c`, `c1dcvs_scmi*.c`, `dynpf_scmi.c`, `cpufreq_stats_scmi_v*.c`, `pmu_lib.c`, `qcom_scmi_client.c`. El firmware **CPUCp** (módulos `qcom_cpucp`, `cpucp_fast`) ejecuta algoritmos de predicción de ancho de banda (`dynpf`, `c1dcvs`) en el microcontrolador de recursos; el kernel/hlos aporta muestras y votos (`memlat_settings/cpucp_sample_ms`, `hlos_cpucp_offset`).

### 2.2 `memlat` (monitor de latencia de memoria) **[YUPEI-SRC drivers/soc/qcom/dcvs/memlat.c]**

- Objetivo: subir la frecuencia DDR cuando la latencia de acceso a memoria crece (antes de que el rendimiento se degrade), midiendo **stalls** de front-end/back-end y ciclos por CPU con los PMU de ARM (`arm-pmu`).
- `memlat_mon_probe()`/`memlat_grp_probe()` leen DT: grupos (`memlat_group`) con `type` (`SAMPLING_MON`, `HW_MON`, `CPUCp`), CPUs asociadas, eventos PMU (`CYC_IDX` ciclos, `FE_STALL_IDX`, `BE_STALL_IDX`, etc.), tabla de frecuencias, `memlat` params (`sample_ms`, `hw_mon_*`), y path DCVS al que votan (`DDR` en el dispositivo: `soc:qcom,memlat:ddr:{silver,prime,prime-latfloor,gold-compute}` **[OBS sysfs]**).
- Flujo de muestreo:
  - `memlat_hrtimer_handler()` (periodo `sample_ms`/tick) → `calculate_sampling_stats()` lee deltas de contadores PMU por CPU (`delta->common_ctrs`, `delta->grp_ctrs`), calcula `freq_mhz = cycles / delta_us`, `fe_stall_pct = 100 * fe_stall / cycles`, `be_stall_pct`, y `memlat` (latencia estimada) por monitor/grupo;
  - `memlat_sched_tick_cb()`/`memlat_pmu_idle_cb()` integran contabilidad de ticks/idle;
  - `memlat_update_work()` → `calculate_mon_sampling_freq(mon)` convierte la latencia/stalls en frecuencia objetivo (mapeo monótono con histéresis), toma el **máximo por grupo**, aplica `adaptive_*` si está configurado y vota `qcom_dcvs_update_votes(name, {ib=max_freq, ab=0, hw_type=grp}, ..., sampling_path_type)`;
  - `memlat_update_fp_vote()` permite votos “fast path”/floor; `sampling_cur_freq` evita votos redundantes.
- En el dispositivo los monitores `silver`, `prime`, `prime-latfloor`, `gold-compute` están declarados en DT/sysfs; cuáles están activos y sus valores (`sample_ms`, etc.) son **[?]** sin root (solo se listó el directorio). Los IRQ `bwmon-llcc`/`bwmon-ddr` son de `bwmon` (monitores hardware de ancho de banda), complementarios a `memlat` (PMU-based).

### 2.3 L3 y LLCC

- **L3** (caché de sistema, tabla 364.8–1804.8 MHz **[OBS]**): nodo `bus_dcvs/L3` con `hw_min/hw_max/boost/available_frequencies` y `cur_freq` (1804.8 MHz en captura); lo votan `bwmon`/`memlat`/interconnect y firmware; **LLCC** (Last Level Cache Controller, 350–1211.2 MHz, `cur_freq=806 MHz` **[OBS]**): `bus_dcvs/LLCC`, con IRQ `bwmon-llcc` midiendo tráfico; también puede tener `qcom,llcc` como devfreq/interconnect. `qnoc_qos` (interconnect QoS) y `qcom_cpucp` modelan la relación frecuencia↔ancho de banda de estas cachés. Los valores concretos de votantes y curvas están en DT/firmware **[?]**.

---

## 3. Coordinación CPU ↔ GPU ↔ caché ↔ memoria

```text
  CPU clúster (WALT + qcom-cpufreq-hw/EPSS)
     │  freq/voltaje por clúster; cycle counter; thermal pressure
     ├─► interconnect/ICC votes (OPPs con required-opps si DT)  ─┐
     ├─► memlat PMU sampling (FE/BE stall, cycles) ──► voto DDR  │
     ├─► bwmon (contadores hardware DDR/LLCC, IRQ) ──► votos BW  ├─► bus_dcvs/qcom_dcvs + CPUCp/firmware
     └─► DDRQOS votes                                            │       ├─ DDR (547–4761.6 MHz)
  GPU Adreno (KGSL devfreq)                                     │       ├─ L3  (364.8–1804.8 MHz)
     ├─ msm_adreno_tz: busy/total + TZ decision → nivel GPU      │       └─ LLCC(350–1211.2 MHz)
     └─ gpubw_mon: ram_time/ram_wait → voto IB/AB bus ───────────┘
  Display/cámara/video/NPU (msm_drm, msm_vidc, msm_eva, cdsp) ──► votos ICC/BW propios
  Firmware CPUCp/RPMh: agrega votos, aplica dynpf/c1dcvs, moisture/thermal limits
```

- **Decisiones en kernel:** leer contadores PMU/bwmon, calcular stalls/ratios, agregar votos, redondear a tabla, escribir registros/votos, exponer sysfs; en GPU, muestrear busy/total y aplicar el delta que devuelve TZ (más burst).
- **Decisiones en firmware:** nivel GPU final y política de frecuencia GPU (TZ/QSEE via SCM), tablas OPP/voltaje CPU (EPSS/OSM/CPR), agregación/votación final de bus/DDR/L3/LLCC (CPUCp/SCMI/RPMh), predicción de ancho de banda (`dynpf`, `c1dcvs`), límites por corriente/temperatura (BCL/PMIC), y posiblemente `memlat` cuando corre en CPUCp.
- **Decisiones en userspace:** perfiles de rendimiento/energía (juegos, cámara, vídeo) que cambian umbrales/min-pwrlevel, `powerhint`, `perf2-hal`, `miperf2`, `poweropt`, `mi_thermald` (cooling devices `kgsl`, `gpu`, `ddr_cdev`, `battery`), y la temperatura objetivo.
- **Efecto conjunto:** cuando la CPU sube de frecuencia, `memlat` detecta más stalls o el interconnect sube L3/LLCC/DDR para no ahogar a la CPU; si la GPU sube, `gpubw_mon`/KGSL votan más ancho de banda y DDR; `bwmon` realimenta subidas/bajadas; el firmware CPUCp fusiona todo y limita por térmica/BCL. En reposo, los votos caen a `hw_min` (DDR 547 MHz, L3 364.8 MHz, LLCC 350 MHz) y GPU a su nivel mínimo; en la captura (carga alta) L3 estaba al máximo (1804.8 MHz) y LLCC a 806 MHz, coherente con actividad de CPU/display.

---

## 4. Verificación pendiente con root

1. **GPU:** leer `/sys/class/kgsl/kgsl-3d0/*` (`devfreq/cur_freq`, `governor`, `pwrlevels`, `min/max_pwrlevel`, `gpuclk`, `gpubusy`, `gpu_model`, `gpu_freq_table`, `gpu_tmu`, `thermal_pwrlevel`, `idle_timer`, `force_clk_on`), `/sys/kernel/debug/kgsl/*`, `/sys/kernel/debug/devfreq/*`; confirmar gobernador activo y si `gpubw_mon` está asociado a un segundo devfreq.
2. **Bus/DDR:** `DDR/cur_freq`, votantes en `/sys/kernel/debug/qcom_dcvs*`/`interconnect` (`/sys/kernel/debug/interconnect/interconnect_summary`), `memlat_settings` reales, `c1dcvs`/`dynpf` nodos, `/sys/class/devfreq/*` (todos), `dmesg | grep -iE "dcvs|memlat|bwmon|cpucp|kgsl|adreno"`.
3. **Firmware:** trazas `dcvsh_freq`, `dcvsh_throttle`, `devfreq`, `kgsl`, `power:gpu_frequency`/`gpu_work_period`, y comparación con cargas GPU sintéticas (GL/Vulkan) y vídeo; medir consumo con `battery`/charge counter o instrumentación externa.
4. **Reutilización:** `msm_adreno_tz` depende de TZ/QSEE y del ABI KGSL; en Linux mainline con `msm`/freedreno habría que usar devfreq OPP + gobernador propio/simple_ondemand (no se reutiliza el binario TZ). `gpubw_mon`, `dcvs.c`, `memlat.c`, `bwmon.c` son GPL y portables si se dispone de DT (PMU events, bwmon hw, interconnect/OPP); sin firmware CPUCp la parte de `dynpf`/`c1dcvs` se pierde y habría que hacer agregación en kernel/userspace. Los nodos `bus_dcvs` observados (L3/LLCC/DDR) son la interfaz natural para verificar y operar el DVFS de bus en un kernel vendor desde Arch Linux ARM.
