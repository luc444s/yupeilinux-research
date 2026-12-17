# YUPEI_DEVICE_TREE_ANALYSIS — DTB/DTBO, OPPs, idle-states, dominios, cooling e interconnects

**Fuentes [ROM]:** `OS4.0.2.0.XPZMIXM` extraída en `~/yupeilinux/rom/`:
- `vendor_boot.img` → `vendor_boot_parts/dtb{0,1,2}.dtb` (DTB base), `dtb2.dtb` = **TunaP SoC** (`qcom,tunap`, msm-id `0x2b6`), el usado por SM8735/yupei; `dtb0`=Tuna (`0x28f`), `dtb1`=Tuna 7 (`0x2a9`).
- `dtbo.img` → `dtbo_parts/dtbo_0_0.dtb`: overlay de placa **"Qualcomm Technologies, Inc. Yupei based on SM8735"**, compatible `qcom,tuna-mtp`, `qcom,tunap-mtp`; `qcom,pmic-id-size=8`, `qcom,pmic-id=<0 0 0 0 0x57 0 0 0x4c>`; 185 fragmentos, 758 nodos `__overlay__` (PMICs, thermal-zones, display, touch, carga, etc.).
- Convertidos a DTS con `dtc` (`vendor_boot_parts/dtb2.dts` 23.919 líneas, `dtbo_parts/dtbo_0_0.dts` 16.026 líneas).
- **[OBS]** `HYPEROS_POWER_ARCHITECTURE.md` (sysfs runtime) y **[SRC]** `yupei-w-oss` para validar cómo el kernel interpreta el DT.

> **Nota:** el DT de CPU/GPU/DCVS/thermal base está en `dtb2` (TunaP); el `dtbo` de yupei sobrescribe nodos (PMIC, thermal zones, carga, panel, etc.). El `dtbo` **no** redefine CPU/EPSS/idle-states/DCVS; esos vienen de `dtb2`. Los estados observados en runtime (`/sys/devices/system/cpu/cpu*/cpuidle`, `cpu_capacity`, `cpu_cpufreq`) coinciden con `dtb2` + LUT EPSS.

---

## 1. Topología CPU y Energy Model en DT

`/cpus/cpu@N` **[XML-DT]**:

| CPU | `reg` | `qcom,freq-domain` | `cpu-idle-states` (phandles) | `capacity-dmips-mhz` | `dynamic-power-coefficient` | `#cooling-cells` |
|-----|-------|--------------------|------------------------------|---------------------|-----------------------------|------------------|
| cpu0 | 0x0 | `<&cpufreq_hw 0>` | `GOLD_OFF_CL0`, `GOLD_RAIL_OFF_CL0` | 0x400 (1024) | **100** | 2 |
| cpu1 | 0x100 | `<&cpufreq_hw 0>` | `GOLD_OFF_CL0`, `GOLD_RAIL_OFF_CL0` | 0x400 | 100 | 2 |
| cpu2 | 0x200 | `<&cpufreq_hw 1>` | `GOLD_OFF_CL1`, `GOLD_RAIL_OFF_CL1` | 0x400 | **121** | 2 |
| cpu3 | 0x300 | `<&cpufreq_hw 1>` | `GOLD_OFF_CL1`, `GOLD_RAIL_OFF_CL1` | 0x400 | 121 | 2 |
| cpu4 | 0x400 | `<&cpufreq_hw 1>` | `GOLD_OFF_CL1`, `GOLD_RAIL_OFF_CL1` | 0x400 | 121 | 2 |
| cpu5 | 0x500 | `<&cpufreq_hw 2>` | `GOLD_OFF_CL2`, `GOLD_RAIL_OFF_CL2` | 0x400 | **121** | 2 |
| cpu6 | 0x600 | `<&cpufreq_hw 2>` | `GOLD_OFF_CL2`, `GOLD_RAIL_OFF_CL2` | 0x400 | 121 | 2 |
| cpu7 | 0x700 | `<&cpufreq_hw 3>` | `GOLD_PLUS_OFF`, `GOLD_PLUS_RAIL_OFF` | **0x485 (1157)** | **295** | 2 |

- Todos `compatible="qcom,kryo"`, `enable-method="psci"`, `power-domains=<&psci …>`, `power-domain-names="psci"`, `next-level-cache` L2→L3, `cpu-release-addr=<0 0xe3940000>`.
- **Energy Model:** el DT aporta `dynamic-power-coefficient` por CPU (100 para clúster 0; 121 para clústeres 1-2 y un núcleo del 1; 295 para el prime X4) y `capacity-dmips-mhz` (1024/1157). El kernel genera los estados de rendimiento del EM a partir de las OPPs registradas por `qcom-cpufreq-hw` (leídas de la LUT EPSS, no de una tabla `operating-points-v2` del DT) + estos coeficientes. Las **capacidades runtime** observadas (569/852/792/1024) son las normalizadas por el kernel/EM, no el valor crudo `capacity-dmips-mhz`.
- **No hay `operating-points-v2` de CPU en el DT** (§4): la frecuencia/voltaje viene de la LUT de hardware EPSS; `qcom,cpufreq-hw` registra las OPPs dinámicamente (`dev_pm_opp_add`).

---

## 2. Idle states y dominios de potencia (PSCI / genpd)

### 2.1 Estados por CPU (`idle-states`, `entry-method = "psci"`) **[DT]**

| Nodo | `idle-state-name` | `entry-latency-us` | `exit-latency-us` | `min-residency-us` | `arm,psci-suspend-param` | Runtime observado (exit latency / target residency) |
|------|-------------------|-------------------:|------------------:|-------------------:|--------------------------|------------------------------------------------------|
| `GOLD_OFF_CL0` (`gold-cluster0-c3`) | pc | 400 | 1100 | **4011** | `0x40000003` | 1500 µs / 4011 µs ✓ (entry+exit=1500) |
| `GOLD_RAIL_OFF_CL0` (`gold-cluster0-c4`) | rail-pc | 550 | 1050 | **7951** | `0x40000004` | 1600 µs / 7951 µs ✓ |
| `GOLD_OFF_CL1` (`gold-cluster1-c3`) | pc | 400 | 1100 | 4011 | `0x40000003` | 1500 / 4011 ✓ |
| `GOLD_RAIL_OFF_CL1` (`gold-cluster1-c4`) | rail-pc | 550 | 1050 | 7951 | `0x40000004` | 1600 / 7951 ✓ |
| `GOLD_OFF_CL2` (`gold-cluster2-c3`) | pc | 400 | 1100 | 4011 | `0x40000003` | 1500 / 4011 ✓ |
| `GOLD_RAIL_OFF_CL2` (`gold-cluster2-c4`) | rail-pc | 550 | 1050 | 7951 | `0x40000004` | 1600 / 7951 ✓ |
| `GOLD_PLUS_OFF` (`gold-plus-c3`) | pc | 450 | 1200 | **6230** | `0x40000003` | 1650 / 6230 ✓ |
| `GOLD_PLUS_RAIL_OFF` (`gold-plus-cluster3-c4`) | rail-pc | 500 | 1350 | **7480** | `0x40000004` | 1850 / 7480 ✓ |

- `local-timer-stop;` en todos. El binding convierte `entry_latency`/`exit_latency` a `exit_latency` total (entry+exit) y `min-residency-us` a `target_residency_ns`; de ahí que el sysfs muestre 1500/1600/1650/1850 y 4011/7951/6230/7480. **Coincidencia exacta DT ↔ runtime → [confirmado]**.
- `WFI` (state0) no está en DT: lo añade `cpuidle-psci`/`psci_idle` como estado base (latencia 1 µs, residencia 1 µs).

### 2.2 Estados de dominio (`domain-idle-states`) **[DT]**

| Nodo | `idle-state-name` | entry µs | exit µs | min-residency µs | `arm,psci-suspend-param` |
|------|-------------------|----------:|--------:|-----------------:|--------------------------|
| `CLUSTER_PWR_DN` (`cluster-d4`) | **l3-off** | 750 | 2350 | 9144 | `0x41000044` |
| `CX_RET` (`cx-ret`) | **cx-ret** | 1561 | 2801 | 8550 | `0x41001344` |
| `APSS_OFF` (`cluster-e3`) | **llcc-off** | 2800 | 4400 | 10150 | `0x4100b344` |

- Estos tres estados son los que gobierna `qcom-cluster-lpm` sobre el **PM domain PSCI** (`psci_pd_power_off` → `PSCI CPU_SUSPEND` con el parámetro indicado); el firmware EL3/TZ/RPMh ejecuta `l3-off`, retención de CX (`cx-ret`) o apagado APSS con LLCC off (`llcc-off`).
- `cluster-device { compatible = "qcom,lpm-cluster-dev"; power-domains = <&apss_pd>; }` **[DT]** activa `qcom-cluster-lpm` (`drivers/cpuidle/governors/qcom-cluster-lpm.c`, match `qcom,lpm-cluster-dev`). El nodo observado en runtime `/sys/devices/system/cpu/qcom_lpm/cluster-pd` corresponde a este dominio **[OBS]**. Los parámetros DT opcionales `qcom,pred-prem-cnt`/`qcom,sample-invalid-time` no aparecen en este nodo (se usan defaults del driver: 40000 µs / 3).
- `power-domains` PSCI (`psci` compatible `arm,psci-1.0`, método SMC/HVC) es el nexo kernel→firmware.

---

## 3. `qcom,cpufreq-epss` (EPSS/OSM) en DT **[DT]**

```dts
cpufreq_hw: qcom,cpufreq-hw {
    compatible = "qcom,cpufreq-epss";          // variante EPSS (no -pdmem, no legacy qcom,cpufreq-hw)
    reg = <0x17d91000 0x1000>, <0x17d92000 0x1000>, <0x17d93000 0x1000>, <0x17d94000 0x1000>;
    reg-names = "freq-domain0", "freq-domain1", "freq-domain2", "freq-domain3";
    clocks = <&rpmhcc 0>, <&gcc 0>; clock-names = "xo", "alternate";
    interrupts = <GIC_SPI 0x1e ...>, <0x1f>, <0x13>, <0x2e2>;
    interrupt-names = "dcvsh0_int", "dcvsh1_int", "dcvsh2_int", "dcvsh3_int";
    #freq-domain-cells = <1>;
};
qcom,cpufreq-hw-debug { compatible = "qcom,cpufreq-hw-epss-debug"; qcom,freq-hw-domain = <&cpufreq_hw 0 1 2 3>; };
```

- **4 dominios de frecuencia independientes** (freq-domain0=cpu0-1, 1=cpu2-4, 2=cpu5-6, 3=cpu7) mapeados por `qcom,freq-domain` de cada CPU. Cada dominio tiene su bloque EPSS a `0x17d91000 + n*0x1000`.
- **OPPs/voltajes:** no hay `operating-points-v2`; el driver lee la LUT de EPSS vía `reg_freq_lut=0x100`, `reg_volt_lut=0x200`, `reg_perf_state=0x320`, `lut_row_size=4` (EPSS). El voltaje de la LUT se usa solo para registrar OPPs (el hardware EPSS/OSM aplica su tabla CPR). Las OPPs observadas en sysfs (15/23/21/18+3 boost) coinciden con el espacio de la LUT.
- **LMH/DCVS:** las 4 interrupciones `dcvsh{0..3}_int` son las que usa `qcom_cpufreq_hw_lmh_init()` (`platform_get_irq_optional(pdev, index)`) y `qcom_lmh_dcvs_handle_irq()` para aplicar `arch_update_thermal_pressure()` y `dcvsh_freq_limit` (desactiva IRQ y hace polling cada 10 ms mientras dure el throttle).
- `fast_switch_enabled`: como `dev_pm_opp_of_add_table()` devuelve `-ENODEV` (no hay OPPs DT), el driver pone `px` `policy->fast_switch_possible=true` e `icc_scaling_enabled=false`; es decir, **no vota interconnect desde cpufreq** y el gobernador `walt` usa `cpufreq_driver_fast_switch` (writel del índice). **[INF directa de código + ausencia de OPPs DT]**
- El DT no contiene `qcom,per-core-dcvs`; se asume escritura única por política (sin per-corea). **[?]** confirmar en `dmesg`/driver debug con root.

---

## 4. GPU (KGSL) en DT **[DT]**

- Nodo `msm_gpu: qcom,kgsl-3d0@3d00000`: `compatible = "qcom,adreno-gpu-gen8-6-0", "qcom,kgsl-3d0"`; `qcom,chipid = <0x44030000>`; `qcom,gpu-model = "Adreno825"`; `qcom,ubwc-mode = <5>`; `qcom,min-access-length = <0x20>`; `nvmem-cell-names = "speed_bin"`; `qcom,tzone-names = "gpu-0"..."gpu-5"`; `qcom,bus-table-ddr` (12 entradas: 0, 0xbebc2=781 kHz?, 0x209a8e=2136 MHz? etc. en kHz: 0, 781250?, 1555200?, 2736000?, 3187200?, 3686400?, 4224000?, 4700000?... — valores del bus DDR que vota KGSL); `qcom,bus-table-cnoc = <0 0x64>`; `interconnect-names="gpu_icc_path"`; `interrupts = <GIC_SPI 0x12c>, <0x50>` (`kgsl_3d0_irq`, `cx_host_irq`); registros `kgsl_3d0_reg_memory`, `rscc`, `cx_dbgc`, `cx_misc`, `qdss_gfx`, `qdss_etr`, `qdss_tmc`; `#cooling-cells=2`; `zap-shader memory-region`; `qcom,gpu-mempools` (6 pools con reserved/page-size).
- **Bins de pwrlevel** (`qcom,gpu-pwrlevel-bins`), con `qcom,speed-bin` e `qcom,initial-pwrlevel`:

| Nivel | Bin 0 (initial 10) | Bin 1 (initial 8) | Bin 2 (initial 10) | `qcom,level` (bin0) | bus-freq (índice) |
|------:|-------------------:|------------------:|-------------------:|--------------------:|-------------------|
| 0 | 1150 MHz | 1025 MHz | 1150 MHz | 0x1b0 (432) | 0x0b |
| 1 | 1100 MHz | 937 MHz | 1100 MHz | 0x1a0 (416) | 0x0b |
| 2 | 1050 MHz | 873 MHz | 1050 MHz | 0x190 (400) | 0x0b |
| 3 | 937 MHz | 763 MHz | 937 MHz | 0x180 (384) | 0x0a |
| 4 | 873 MHz | 688 MHz | 873 MHz | 0x140 (320) | 0x0a |
| 5 | 763 MHz | 644 MHz | 763 MHz | 0x100 (256) | 0x08 |
| 6 | 688 MHz | 510 MHz | 688 MHz | 0x0e0 (224) | 0x06 |
| 7 | 644 MHz | 362 MHz | 644 MHz | 0x0c0 (192) | 0x06 |
| 8 | 510 MHz | 264 MHz | 510 MHz | 0x080 (128) | 0x06 |
| 9 | 362 MHz | — | 362 MHz | 0x040 (64) | 0x03 |
| 10 | 264 MHz | — | 264 MHz | 0x038 (56) | 0x01 |

- El DT **no fija el gobernador de GPU** ni la frecuencia por defecto; las pwrlevels se derivan de estos bins y `initial-pwrlevel` (nivel más alto = menor frecuencia; índice 0 = máxima). El script post-boot de `sun`/`tuna` no toca kgsl; `msm_adreno_tz` usará el `freq_table` construido por KGSL desde los bins y `devfreq` (gobernador `msm_adreno_tz`), con los nodos sysfs `min_pwrlevel/max_pwrlevel/idle_timer/...` modificables por `libqti-perfd` (Major 0xA). El arranque Xiaomi (`init.target.rc`) solo ajusta permisos/nodos (`metis/migt/mi_game`) y configura Daemons; `kgsl` queda a los defaults de KGSL + `perf2` runtime **[?]**.
- **No hay nodo `opp-table` de GPU ni `dynamic-power-coefficient` GPU** en `dtb2`: el EM de GPU no está expuesto; `governor_msm_adreno_tz` delega en TZ (ver `YUPEI_GPU_MEMORY_DVFS.md`).

---

## 5. DCVS de bus/memoria (`qcom,dcvs`, `qcom,memlat`, `bwmon`) **[DT]**

### 5.1 `qcom,dcvs`

- `l3`: `compatible="qcom,dcvs-hw"`, `hw-type=2`, `bus-width=32`, `reg=<0x17d90000 0x4000, 0x17d90100 0xa0>` (`l3-base`, `l3tbl-base`), path `sp` `dcvs-path-type=0`, `shared-offset=0x90`.
- `ddr`: `hw-type=0`, `bus-width=4`, `freq-tbl` phandle, paths `sp` (path-type 0, interconnect `<&mc_virt 3 &mc_virt 0x200>`) y `fp` (path-type 1, `fp-voter`); `hw-type=1` `llcc` (`bus-width=16`, path sp/fp); `ddrqos` (`hw-type=3`, `bus-width=1`, path sp). `qcom,dcvs-fp` nodo `compatible="qcom,dcvs-fp"`, `qcom,llcc-bcm-name="SH5"`.
- `qcom,memlat` grupos `ddr`, `llcc`, `l3` con `qcom,target-dev` y `qcom,sampling-path` (los paths `fp` de DCVS) y monitores (tablas `qcom,cpufreq-memfreq-tbl` en **kHz CPU ↔ MHz? los valores DT están en kHz**: p.ej. `0x858b8=547000` kHz; ver tabla decodificada). Todos `sampling-enabled` salvo que se indique; `gold-compute` con `qcom,compute-mon`.

### 5.2 Tablas memlat decodificadas (CPU kHz → memoria kHz) **[DT]**

**DDR (`memlat ddr`):**

| Monitor (CPUs) | Tabla CPU→DDR (kHz) |
|----------------|---------------------|
| silver (cpu0-1) | 1075200→547000, 1401600→1555200, 2016000→2092800 |
| gold (cpu2-4) | 633600→547000, 940800→1555200, 1190400→1708000, 1401600→2092800, 1824000→2736000, 2073600→3187200, 2803200→3686400, 2918400→4224000, 3014400→4700000 |
| prime (cpu7) | 633600→547000, 960000→1555200, 1228800→1708000, 1478400→2092800, 2169600→3187200, 2956800→3686400, 3187200→4224000, 3206400→4700000 |
| gold-compute (cpu2-7, compute-mon) | 2073600→547000, 3014400→2092800 |
| prime-latfloor (cpu7) | 2169600→547000, 2956800→2092800, 3206400→4224000 |

**LLCC (`memlat llcc`):**

| Monitor | Tabla CPU→LLCC (kHz) |
|---------|----------------------|
| silver (cpu0-1) | 883200→350000, 1401600→533000, 2016000→600000 |
| gold (cpu2-7) | 633600→350000, 1190400→533000, 1401600→600000, 1824000→806000, 2803200→933000, 2918400→1066000, 3014400→1211000 |
| gold-compute | 2073600→350000, 3014400→600000 |

**L3 (`memlat l3`):**

| Monitor | Tabla CPU→L3 (kHz) |
|---------|--------------------|
| silver (cpu0-1) | 364800→364800, 614400→518400, 748800→614400, 883200→806400, 979200→902400, 1075200→998400, 1286400→1209600, 1401600→1344000, 1632000→1497600, 1785600→1593600, 2016000→1804800 |
| gold (cpu2-4) | 480000→364800, 633600→518400, 940800→614400, 1190400→902400, 1401600→998400, 1632000→1209600, 2073600→1344000, 2438400→1497600, 2803200→1593600, 3014400→1804800 |
| prime (cpu7) | 480000→364800, 633600→518400, 940800→614400, 1228800→902400, 1478400→1209600, 1920000→1344000, 2169600→1497600, 2515200→1593600, 3206400→1804800 |

> Estas tablas son la traducción directa CPU-frecuencia→frecuencia de memoria que usan los monitores `memlat` (PMU stalls); en runtime el kernel además aplica los `ipm_ceil`/`boost_freq`/`freq_scale_*` que escribe el script post-boot (`YUPEI_BOOT_POWER_SEQUENCE.md`). En la captura, `L3/cur_freq=1804800`, `LLCC/cur_freq=806000`, `DDR` no legible; `DDR` disponible 547000–4761600, `L3` 364800–1804800, `LLCC` 350000–1211200 coinciden con el DT/sysfs **[OBS/DT]**.

### 5.3 Interconnects / NOCs

- Nodos `interconnect` en DT: `clk_virt@0`, `mc_virt@1`, `config_noc@1600000`, `cnoc_main@1500000`, `system_noc@1680000`, `pcie_noc@16c0000`, `aggre1_noc@16e0000`, `aggre2_noc@1700000`, `mmss_noc@1780000`, `gem_noc@24100000`, `nsp_noc@320c0000`, `lpass_ag_noc@7e40000`, `lpass_lpiaon_noc@7400000`, `lpass_lpicx_noc@7420000` (todos `#interconnect-cells=1`).
- Consumidores clave: GPU `interconnects=<&gem_noc … &mc_virt …>` (`gpu_icc_path`), UFS (`ufs-ddr`, `cpu-ufs`), SDHC, PCIe, NSP/ADSP/CDSP, display/cámara. Los `bus_dcvs` paths `ddr_sp`/`llcc_sp`/`ddrqos_sp` también usan `<&mc_virt …>`/`<&gem_noc …>`.
- El acoplamiento fino CPU↔L3/LLCC↔DDR lo realizan `qcom,memlat` + `bwmon` + `dynpf_scmi`/`c1dcvs` en CPUCp, con votos de interconnect de los consumidores; el DT fija los umbrales por defecto.

---

## 6. Térmica, cooling devices y reguladores **[DT + OBS]**

- `dtb2` contiene **30 nodos con `compatible="qcom,...thermal"`** (entre ellos 12 alarmas PMIC: `pm8550ve_{d,f,g,i}`, `pm8550vs_{c,d,e,f,g,j}`, `pmr735d`, `pmxr2230`), `thermal_zones` con **12 zonas nombradas** en el DTS base y **89 referencias `cooling-device`** hacia `#cooling-cells` (53 nodos con `#cooling-cells`). El overlay `dtbo_0_0.dtb` añade/sobrescribe `thermal_zones` (`fragment@… target=<&thermal_zones>`), incluyendo las zonas de placa/SoC específicas de yupei; en runtime se observaron **45+ zonas** (`aoss-0..3`, `cpu-2-0-0..2`, `cpu-1-0-0`, `cpu-1-2-0/1`, `cpu-1-3-0/1`, `cpu-1-4-0/1`, `cpu-0-0-0`, `cpu-0-1-0`, `camera-0/1`, `video`, `ddr-0`, `gpu-0..5`, `nsphvx-0/1`, `nsphmx-0/1`, `mdmss-0..3`, `pmxr2230-bcl-lvl0..2`, `vbat`, `pm7550ba-ibat-lvl0/1`, `ambient_sensor*`, `board_sensor*`, etc.) **[OBS]**.
- **Cooling devices** (DT + runtime `cooling_device*`): `cpu-hotplug0..5`, `thermal-pause-*`/`pause-cpuN`, `cpufreq-cpu0/2/5/7` (`#cooling-cells` en CPU nodes; max_state 14/22/20/22), `cpu-cluster0..3`, `ufs` (max 2), `battery` (max 16, cur 6), `display-fps` (max 16), `kgsl` (max 10), `panel0-backlight` (max 255), `gpu` (max 10, cur 1), `cdsp_hw` (1), `cdsp` (8, cur 3), `icnss_cdev1/2` (5/1). Los mapas térmicos de `dtb2`/`dtbo` ligan trips (`bcl-lvl0/1/2`, `socd`, `cpu`, `gpu`, etc.) a estos cooling devices con estados `min/max` (p. ej. `cooling-device = <&msm_gpu 2 2>` en BCL lvl0, `<&msm_gpu 7 7>` en socd, `<&cpuN …>`).
- **Trip points:** cada zona de `dtb2` define `trips` (`temperature`, `hysteresis`, `type`) y `cooling-maps`; los valores concretos están en las líneas de `thermal_zones` (no se volcaron todos aquí; `thermal_zone1/trip_point_0_temp=135000` en runtime **[OBS]**). Las políticas (step_wise/power_allocator) se configuran por DT/driver.
- **Reguladores / PMIC:** `rpmh-regulator-*`, `pmxr2230`/`pm7550ba`/`pm8010` etc. (usados por EPSS/CPR, GPU, UFS, display); `qcom,spmi-adc5` para termistores; `bcl_pmic5`/`bcl_soc` para límites de corriente/voltaje de batería (`pm7550ba-bcl-lvl*`, `pmxr2230-bcl-lvl*`, `vbat`, `ibat`).
- **Charger / xm_power:** nodos PMIC y `qcom,pmic_glink` en `dtbo`/`dtb2`; `mca_*`/`bq27z561`/`sc8581` en módulos (ver `YUPEI_KERNEL_MODULE_DIFF.md`). El usuario final no ve el detalle de carga si `mi_thermald`/`xm_power` no se reutilizan.

---

## 7. Consecuencias e incógnitas

- **Confirmado por DT:** 4 dominios EPSS (`qcom,cpufreq-epss`, 4 freq-domains, 4 IRQ LMH), 4 clústeres de CPU con DPC propios (100/121/121/121/121/121/121/295), 8 idle-states de CPU + 3 de dominio (`l3-off`, `cx-ret`, `llcc-off`), `qcom,lpm-cluster-dev`, GPU Adreno825 con 3 bins de pwrlevels (11 niveles máx), DCVS L3/DDR/LLCC/DDRQOS con memlat por tabla, interconnects y amplia red térmica/cooling.
- **Incógnitas que requieren leer más DT con root o decodificar los fragmentos overlay:** valores exactos de `trips`/`cooling-maps` de las zonas de placa añadidas por `dtbo` (se pueden extraer del DTS ya generado con un parser, pendiente de resumen); `qcom,per-core-dcvs` ausente; si KGSL/`msm_adreno_tz` usa `gpubw_mon` como segundo devfreq (no está en DT base como nodo separado; se instancia por KGSL); `qcom,gpu-pwrlevel-bins` speed_bin real del chip (el runtime no lo expone sin root; `nvmem speed_bin`).
- **Para Arch Linux ARM:** este DT es la fuente de verdad para portar OPPs EPSS, idle-states (ya coinciden con runtime), dominios genpd, memlat/bwmon, pwrlevels GPU e interconnects. El EM de CPU puede reconstruirse de `dynamic-power-coefficient` + OPPs; el de GPU no existe en DT y depende de TZ/medición.
