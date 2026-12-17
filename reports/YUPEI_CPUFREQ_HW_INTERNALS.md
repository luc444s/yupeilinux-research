# YUPEI_CPUFREQ_HW_INTERNALS — `qcom-cpufreq-hw`, EPSS/OSM, LUT y voltajes

**Dispositivo:** `yupei` / SM8735P, kernel 6.6.118 observado (sin root).
**Fuentes:** **[YUPEI-SRC]** `MiCode/Xiaomi_Kernel_OpenSource:yupei-w-oss` — `drivers/cpufreq/qcom-cpufreq-hw.c`, `qcom-cpufreq-hw-debug.c`, `qcom-cpufreq-thermal.c`, `include/linux/qcom-cpufreq-hw.h`, `drivers/soc/qcom/dcvs/*`, `arch/arm64/boot/dts/vendor/qcom/*` (no descargado completo; referencia), `kernel/sched/walt/cpufreq_walt.c`; **[ONYX-SRC]** `xiaomi-onyx-dev/android_kernel_xiaomi_sm8735:seventeen` (6.6.144) para diff; **[OBS]** sysfs del dispositivo en `HYPEROS_POWER_ARCHITECTURE.md`; **[INF]** inferencias; **[?]** desconocido.

## 0. Observado en el dispositivo **[OBS]**

- 4 políticas independientes: `policy0` (cpu0-1, 364.8–2016 MHz, 15 OPPs), `policy2` (cpu2-4, 480–3014.4 MHz, 23 OPPs), `policy5` (cpu5-6, 480–2803.2 MHz, 21 OPPs), `policy7` (cpu7, 480–2956.8 MHz + 3014.4/3168/3206.4 MHz boost).
- `scaling_driver=qcom-cpufreq-hw`; gobernador activo `walt`; disponibles `walt conservative powersave performance schedutil`.
- `cpuinfo_max_freq`: 2016000 / 3014400 / 2803200 / 3206400 kHz. En la captura `scaling_max_freq` estaba capado por debajo del máximo en policy2 (2438400), policy5 (2438400) y policy7 (2400000), y `scaling_min_freq` elevado en policy0 (441600 > 364800), policy2/policy5/policy7 (633600/480000/633600 > 480000): **límites dinámicos de userspace/perfmgr/thermal activos**.
- `/sys/devices/system/cpu/cpufreq/boost=1`. `stats/total_trans`: 1.005.928 / 201.685 / 559.744 / 35.829. `time_in_state` y `trans_table` (policy0 legible) disponibles. `dcvsh_freq_limit = 4294967295` (U32_MAX, sin límite térmico activo en cpu0).
- `scaling_available_governors` incluye `schedutil` upstream, pero el dispositivo usa `walt`.
- `/sys/kernel/msm_performance/parameters/*` y `/sys/module/perfmgr*` existen pero **Permission denied**; `/sys/kernel/debug` vacío. Sin acceso a voltajes/LUT por sysfs.

---

## 1. Modelo hardware: EPSS / OSM / LUT

### 1.1 Qué es cada bloque **[INF a partir del driver/Qualcomm]**

- **EPSS (Energy and Performance Scaling Subsystem)**: bloque hardware del SoC (usado en SM8550/SM8650/SM8735 en adelante) que integra el **OSM (Operating State Manager)** y el DCVS por hardware. El kernel no escribe voltajes: escribe un **índice de estado de rendimiento** en un registro MMIO y el OSM/EPSS aplica frecuencia + voltaje (CPR) de forma autónoma según la tabla interna (firmware/OTP), con control de transiciones y handshake con RPMh/PMIC.
- **OSM (parte del EPSS)**: el “microcontrolador” de DVFS por dominio; mantiene el estado actual, aplica el índice votado, gestiona límites y responde a interrupciones (p.ej. LMH/throttle). En SM8735 el driver usa el bloque `qcom,cpufreq-epss` (o `qcom,cpufreq-epss-pdmem`) con registros de la tabla `epss_soc_data`/`epss_pdmem_soc_data`.
- **LUT (Look-Up Table)**: tabla de `LUT_MAX_ENTRIES` (típicamente 32-64) filas en memoria del EPSS; cada fila tiene campos `LUT_SRC` (fuente de reloj: PLL o `cpu_hw_rate`), `LUT_L_VAL` (multiplicador/divisor), `LUT_CORE_COUNT`, y en la tabla de voltaje `LUT_VOLT` (en mV, se multiplica por 1000 en el driver). El kernel **lee** ambas LUT al probe para construir las OPPs y la `cpufreq_frequency_table`; no las modifica.

### 1.2 Registros del driver **[YUPEI-SRC qcom-cpufreq-hw.c:520-566]**

| `soc_data` | `qcom_soc_data` (`qcom,cpufreq-hw`, legacy) | `epss_soc_data` (`qcom,cpufreq-epss`) | `epss_pdmem_soc_data` (`qcom,cpufreq-epss-pdmem`) |
|------------|---------------------------------------------|----------------------------------------|--------------------------------------------------|
| `reg_enable` | 0x0 | 0x0 | 0x0 |
| `reg_domain_state` | — | 0x20 | 0x20 |
| `reg_dcvs_ctrl` | 0xbc | 0xb0 | 0xb0 |
| `reg_freq_lut` | 0x110 | 0x100 | 0x100 |
| `reg_volt_lut` | 0x114 | 0x200 | 0x200 |
| `reg_current_vote` | 0x704 | — | — |
| `reg_intr_clr` | — | 0x308 | 0x308 |
| `reg_perf_state` | 0x920 | 0x320 | 0x320 |
| `reg_cycle_cntr` | 0x9c0 | 0x3c4 | 0x3c4 |
| `lut_row_size` | 32 bytes | 4 bytes | 4 bytes |
| `accumulative_counter` | false | true | true |
| `turbo_ind_support` | true | false | false |
| `perf_lock_support` | false | false | **true** |

- `qcom,cpufreq-epss` vs `-pdmem`: la variante `pdmem` añade `perf_lock_support` (región `pdmem_base` para votos persistentes en modo “performance lock”/PMEM) y se usa cuando el DT declara el rango de memoria de performance. Cuál usa `yupei` exactamente es **[?]** sin leer el DT/dmesg; por los nodos observados (`dcvsh_freq_limit`, `accumulative_counter` en cycle counter) el bloque es EPSS (`qcom,cpufreq-epss` o `-pdmem`).

### 1.3 Carga de la LUT y registro de OPPs (`qcom_cpufreq_hw_read_lut`, líneas 286-395)

Pseudocódigo:

```text
read_lut(cpu_dev, policy):
  if dev_pm_opp_of_add_table(cpu_dev) == 0:       # DT tiene OPPs explícitas
      icc_scaling_enabled = true
      deshabilitar todas las OPPs para validarlas contra LUT
  elif ret != -ENODEV: return ret                 # tabla DT inválida
  else:
      policy->fast_switch_possible = true
      icc_scaling_enabled = false
  for i in 0..LUT_MAX_ENTRIES-1:
      d = readl(base + reg_freq_lut + i*row_size)
      src = FIELD_GET(LUT_SRC,d); lval=FIELD_GET(LUT_L_VAL,d); core_count=FIELD_GET(LUT_CORE_COUNT,d)
      if i==0: max_cc = core_count
      v = readl(base + reg_volt_lut + i*row_size); volt = FIELD_GET(LUT_VOLT,v)*1000
      freq = src ? xo_rate*lval/1000 : cpu_hw_rate/1000   # kHz
      if core_count == LUT_TURBO_IND && turbo_ind_support: table[i]=INVALID
      elif freq != prev_freq:
           if qcom_cpufreq_update_opp(cpu_dev, freq, volt) ok:
               table[i].frequency = freq
               if core_count < max_cc: table[i].flags = CPUFREQ_BOOST_FREQ
           else: table[i]=INVALID
      if i>0 && prev_freq==freq:
           if table[i-1] INVALID: revalidar como BOOST
           break
      prev_freq=freq
  table[i] = CPUFREQ_TABLE_END
  for i ... marcar last_non_boost_freq (última frecuencia antes de BOOST)
  dev_pm_opp_set_sharing_cpus(cpu_dev, policy->cpus)
```

- `qcom_cpufreq_update_opp()` (líneas 128-146): si la OPP ya existe (DT) usa `dev_pm_opp_adjust_voltage`; si no, `dev_pm_opp_add(cpu_dev, freq_hz, volt)` (voltaje entero µV) y `dev_pm_opp_enable`. El driver **no programa el voltaje**: solo se lo entrega al framework OPP para exponerlo (p.ej. `opp-microvolt` virtual/consumo) y para que `dev_pm_opp_set_opp`/regulador virtual lo use si existiera; en EPSS el hardware ignora ese voltaje y aplica el suyo de la LUT/firmware.
- Las OPPs resultantes en sysfs coinciden con las observadas **[OBS]**: p.ej. policy0 `364800 … 2016000` (15); policy2 `480000 … 3014400` (23); policy5 `480000 … 2803200` (21); policy7 `480000 … 2956800` + boost `3014400 3168000 3206400`.
- **LUT → frecuencia:** `xo_rate` es la referencia de cristal (19.2 MHz típicamente en Qualcomm; `src=1` ⇒ `freq = xo_rate * lval / 1000` kHz); `cpu_hw_rate` (frecuencia de reloj del CPU) se obtiene por DT/`clk_get_rate` para `src=0`. `LUT_MAX_ENTRIES` fija el máximo de filas (en `include/linux/qcom-cpufreq-hw.h`).

---

## 2. Selección de frecuencia y voltaje

### 2.1 Camino de escritura (kernel → EPSS)

- **`target_index(policy, index)`** (`qcom-cpufreq-hw.c:192-214`):
  1. Si `perf_lock_support` y `pdmem_base`, `writel_relaxed(index, pdmem_base)` (voto persistente).
  2. `writel_relaxed(index, base + reg_perf_state)`.
  3. Si `data->per_core_dcvs`, escribe el mismo índice también en `reg_perf_state + i*4` para cada CPU hermana del clúster (DCVS por núcleo en lugar de por clúster; indicado por DT `qcom,per-core-dcvs`).
  4. Si `icc_scaling_enabled` (hay OPPs en DT con `required-opps`/interconnect), llama `qcom_cpufreq_set_bw(policy, freq)` para votar el ancho de banda/interconnect asociado a la frecuencia.
- **`fast_switch(policy, target_freq)`** (`:268-283`): usa `policy->cached_resolved_idx` y escribe el índice directamente en `reg_perf_state` (sin locks ni sleep), permitiendo al gobernador `walt` cambiar frecuencia en contexto de IRQ/tick. Es el camino habitual si `fast_switch_enabled`.
- **Lectura:** `qcom_cpufreq_hw_get()` lee `reg_perf_state` (índice actual) y devuelve la frecuencia de la tabla; si hay LMH IRQ (`throttle_irq >= 0`) lee `qcom_lmh_get_throttle_freq()` (`reg_current_vote & 0x3ff` o `reg_domain_state & 0xff`) × `xo_rate` para reflejar la frecuencia **real throttled por hardware**.
- **Ciclos:** `qcom_cpufreq_get_cpu_cycle_counter()` lee `reg_cycle_cntr` (con `accumulative_counter=true` para EPSS, acumula en `prev_cycle_counter`), exportado para WALT (`walt_get_cycle_counts_cb`, `walt-cpufreq-cycle-cntr` driver **[OBS]**).
- El driver no toca tensión ni PLL: el OSM/EPSS aplica `index` → frecuencia+voltaje de la tabla segura de firmware/OTP; las transiciones son gestionadas por el hardware con handshake de relojes al bloque `clock-controller` (ver devlinks `3d9...`/`platform:...clock-controller` en sysfs **[OBS]**).

### 2.2 Voltajes

- **No expuestos** a `shell`: no hay `cpuinfo_cur_freq`, `voltage` ni OPP sysfs de voltajes con permisos de lectura para uid 2000 en `/sys/devices/system/cpu/cpufreq/policy*/` **[OBS]**. Los voltajes por OPP están en la LUT del EPSS (registro `reg_volt_lut`) y en la tabla de firmware/CPR; el kernel solo los lee al probe y los pasa a `dev_pm_opp_add`. Para leerlos habría que:
  - `debugfs` del driver (`qcom-cpufreq-hw-debug.c`), o
  - leer el DT (`/sys/firmware/devicetree/.../operating-points-v2`) con root, o
  - `dmesg` con `CONFIG_ARM_QCOM_CPUFREQ_HW` debug (no legible sin root), o
  - instrumentar el propio kernel vendor.
- **[INF]** En SM8735 el binning/CPR (voltaje exacto por chip) lo aplica el firmware/TZ usando el speed bin leído de efuse; por eso el valor de la LUT puede ser una “escala” y no el voltaje final real. El módulo `qcom-cpufreq-hw-debug` y `qcom-cpufreq-nvmem` (presentes en el árbol) sugieren rutas de speed bin/nvmem para leer con root.

### 2.3 Dominios de frecuencia independientes

- Cuatro políticas independientes: `policy0` (A720 2.016 GHz), `policy2` (A720 3.014 GHz), `policy5` (A720 2.803 GHz), `policy7` (X4 3.206 GHz). Cada una tiene su propio bloque EPSS/OSM y su propio `reg_perf_state`, por lo que **pueden cambiar de frecuencia en paralelo** sin coordinación de reloj compartido; comparten térmica/voltaje de rail (CPR) y presumiblemente L3/LLCC/DDR vía interconnect.
- `policy0..3` `related_cpus` observados: 0-1, 2-4, 5-6, 7 **[OBS]**.
- `per_core_dcvs` no se puede leer directamente; el `schedutil`/`walt` tratan cada política como dominio único salvo que el DT active per-core. `reg_perf_state` se escribe por política (o por core si `per_core_dcvs`). **[INF]** En SM8735 lo típico es un EPSS por clúster con votos por clúster; el bit `per_core_dcvs` probablemente esté a 0 (no verificable sin root/DT).

---

## 3. Comunicación kernel ↔ firmware y límites térmicos

### 3.1 Comunicación

- **MMIO EPSS:** escritura del índice (`reg_perf_state`) y lectura de LUT/estado; no hay mensajería por mailbox para el escalado normal. El OSM hardware consume el voto de frecuencia más alto (entre CPUs del dominio) y aplica la OPP.
- **LMH/DCVS (Limited Max Hardware / DCVS hardware):** el EPSS puede limitar la frecuencia por sí mismo (corriente/voltaje/térmica) y notifica al kernel mediante **IRQ `dcvsh-irq-<cpu>`** (`platform_get_irq_optional(pdev, index)`, nombre `dcvsh-irq-%u`, línea 586+). El handler `qcom_lmh_dcvs_handle_irq()` desactiva la IRQ, programa `throttle_work` cada 10 ms (`qcom_lmh_dcvs_poll`) y `qcom_lmh_dcvs_notify()`:
  - lee la frecuencia throttled real (`qcom_lmh_get_throttle_freq()`), la normaliza contra la OPP (`dev_pm_opp_find_freq_floor/ceil`), calcula `thermal_pressure = throttled_freq` (kHz);
  - si `throttled_freq >= frecuencia pedida`, fin del throttling: `thermal_pressure = cpuinfo.max_freq`, reactiva IRQ y traza `dcvsh_throttle(cpu,0)`;
  - si `throttled_freq >= last_non_boost_freq`, considera que es limitación de core-count boost (no térmica) y no comunica presión;
  - llama `arch_update_thermal_pressure(policy->related_cpus, thermal_pressure)` (esto reduce `capacity_of()`/`cpu_capacity` efectiva que usan EAS/WALT y `schedutil`) y guarda `data->dcvsh_freq_limit = thermal_pressure` (expuesto en sysfs `dcvsh_freq_limit`, 0444, `device_create_file`).
- **Interconnect (opcional):** si el DT define OPPs con `required-opps`/ICC, `qcom_cpufreq_set_bw()` vota ancho de banda L3/LLCC/DDR al subir frecuencia (`icc_scaling_enabled=true`). Si no hay OPPs DT, `icc_scaling_enabled=false` y el driver no vota ICC directamente; el acoplamiento de bus lo hacen `bus_dcvs`/interconnect de otros votantes.
- **cpufreq core / gobernador:** el kernel decide el índice (gobernador `walt` o `schedutil`); `cpufreq_driver_resolve_freq()` redondea a OPP válida. Límites `scaling_min_freq`/`scaling_max_freq` se aplican en el core antes de llamar al driver.
- **Térmica Linux:** `qcom-cpufreq-thermal.c` (driver cooling device, registrado como `cpufreq-cpu0/2/5/7`) y `qti_cpufreq_cdev`/`qti_thermal_vendor_hooks` pueden limitar `max_freq` ante trips; `mi_thermald`/thermal HAL actúan sobre `thermal_message`/cooling devices y sobre `scaling_max_freq`/perfmgr **[OBS módulos `cpufreq-cpu*` cooling devices; INF sobre quién escribe]**.
- **Halt/pausa temporal:** `walt_halt` (`cpus_halted_by_client(..., PAUSE_THERMAL)`) y `core_ctl` pueden sacar CPUs; el driver `qcom-cpufreq-hw` sigue registrando la política para CPUs offline (online/offline callbacks).

### 3.2 Límites térmicos y dinámicos observados

- `dcvsh_freq_limit` en `/sys/devices/system/cpu/cpu0/` = `4294967295` (U32_MAX) ⇒ en cpu0 no había límite LMH activo en la captura. Los `dcvsh_freq_limit` de cpu2/cpu5/cpu7 no se leyeron individualmente; los `scaling_max_freq` capados (2438.4/2438.4/2400 MHz) indican que **el cap venía de `scaling_max_freq` (userspace/thermal/perfmgr)**, no necesariamente de LMH.
- `qcom_cpufreq_hw` registra cooling device `cpufreq-cpuN` (max_state = nº OPPs-1: 14/22/20/22 **[OBS]**); `thermal_zone` `cpu-2-*`, `cpu-1-*`, `cpu-0-*` y `gpu-*` pueden actuar sobre ellos. `mi_thermald` (root) gestiona la política real.

---

## 4. Interacción con WALT y `perfmgr`

- **WALT → driver:** `waltgov_next_freq_shared()`/`get_next_freq()` calcula `final_freq` con la utilización de ventana, boosts, `smart_freq`, `freq_cap` y `uclamp`; luego `cpufreq_driver_fast_switch(policy, final_freq)` → `qcom_cpufreq_hw_fast_switch()` escribe `cached_resolved_idx` en `reg_perf_state`. La lectura de `walt` de `arch_scale_freq_capacity` se actualiza a partir de la frecuencia real; `arch_update_thermal_pressure` (LMH) reduce la capacidad efectiva que ven WALT/EAS.
- **WALT ← driver:** `walt` obtiene el contador de ciclos con `qcom_cpufreq_get_cpu_cycle_counter()` (driver `walt-cpufreq-cycle-cntr`) para calcular `avg_cap`/frecuencia media y contabilidad escalada; `dcvsh_freq_limit`/thermal pressure afecta `capacity_orig`/`capacity`.
- **`perfmgr` (módulo Xiaomi/Qualcomm):** en el dispositivo `/proc/sys/walt/*` y `/sys/module/perfmgr/*` están denegados, pero por los nombres y por `HYPEROS_POWER_ARCHITECTURE.md`:
  - `perfmgr` se comunica con la HAL `vendor.power`/`perf2-hal` y aplica límites por escenario escribiendo en cpufreq (`scaling_max_freq`/`scaling_min_freq`), `msm_performance` (`cpu_max_freq`, `cpu_min_freq`), `sched_boost`, `input_boost`, `uclamp` de cgroups, etc. **[INF]**
  - El `scaling_max_freq` observado por debajo de `cpuinfo_max_freq` y el `scaling_min_freq` elevado son la huella de esas escrituras (también podría ser thermal/cooling device o `poweropt-service`; distinguirlos requiere leer `perfmgr` con root).
  - El kernel `qcom-cpufreq-hw` **no conoce** a `perfmgr`; la interacción es puramente por los límites del core cpufreq (`policy->max/min`) y `msm_performance` (que usa `qcom_cpufreq` notifiers/votos).

---

## 5. Qué se puede mantener con kernel vendor desde un userspace Linux convencional

| Funcionalidad | Depende de | ¿Sobrevive sin Android? |
|---------------|-----------|--------------------------|
| Driver `qcom-cpufreq-hw` + EPSS/OSM + LUT + voltajes hardware | Kernel vendor + DT + firmware | **Sí** mientras se arranque el kernel vendor (o uno con el driver portado y DT) y se conserve el firmware EPSS/CPR. |
| Gobernador `walt` / `schedutil` | Kernel + `cpufreq` core | **Sí**; `walt` necesita su parche y los nodos sysctl (valores default de `walt_config.c` si nadie los escribe). |
| Límites por escenario (perfmgr/HAL) | Userspace Android/Binder | **No** tal cual; se pierde el ajuste automático. Un userspace Linux puede escribir `scaling_max_freq/min_freq`, `sched_boost`, etc. con scripts/daemon propio, pero el “cerebro” de perfiles de Xiaomi (`powerhint.xml`, `perf2-hal`, `poweropt`) es Binder/Android. |
| LMH/throttle térmico hardware + `dcvsh_freq_limit` + `thermal_pressure` | Kernel + EPSS IRQ + firmware | **Sí** (es kernel/firmware). |
| Lectura de voltajes reales | Firmware/OTP/debugfs | No visible en sysfs; con root/debugfs sí para diagnóstico; el hardware los aplica igual. |
| `msm_performance` | Módulo vendor + userspace | El módulo sigue en kernel vendor; sin HAL que lo alimente, sus límites quedan en defaults. |
| Interconnect scaling (`qcom_cpufreq_set_bw`) | DT OPPs + interconnect | Depende de que el DT tenga las OPPs/ICC; si no, no se vota ICC desde cpufreq. |

**Conclusión:** `qcom-cpufreq-hw` es probablemente el componente más reutilizable de toda la pila: con el kernel vendor (o portando driver+DT a mainline Linux) y un userspace Linux que escriba perfiles básicos en sysfs, se conservan DVFS por hardware, voltajes/CPR, LMH térmico y límites. Lo que se pierde sin Android es la capa de políticas dinámicas de Qualcomm/Xiaomi (ver `YUPEI_ANDROID_POWER_DEPENDENCIES.md` y `YUPEI_GOVERNOR_REUSE_FEASIBILITY.md`).

---

## 6. Verificación pendiente con root

- Leer DT: `compatible` del nodo cpufreq (`qcom,cpufreq-epss` vs `-pdmem`), `qcom,per-core-dcvs`, `operating-points-v2`, `required-opps`, interconnects y `qcom,cpufreq-hw` regs; confirmar `perf_lock_support`.
- Leer LUT/voltajes: `debugfs` de `qcom-cpufreq-hw-debug` (`/sys/kernel/debug/qcom_cpufreq_hw*`), `dmesg | grep -iE "cpufreq|epss|osms|LMH|volt|speed.?bin"`, y `qcom_cpufreq_hw_debug` si expone `perf_state`/`lut`.
- Comprobar IRQs `dcvsh-irq-*` en `/proc/interrupts` (en la captura no aparecían entre las 25 principales; buscar con root o `grep dcvsh`).
- Medir transiciones con `tracefs` `power:cpu_frequency`, `dcvsh_freq`, `dcvsh_throttle` y `schedwalt:waltgov_next_freq` antes/después de cargas y de tocar `scaling_max_freq` (con root) para identificar quién escribe los caps (`perfmgr` vs thermal).
- Confirmar si `icc_scaling_enabled` está activo (logs `qcom-cpufreq-hw` o `dev_pm_opp_of_add_table` en DT).
