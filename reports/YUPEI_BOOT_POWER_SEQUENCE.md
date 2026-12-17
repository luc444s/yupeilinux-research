# YUPEI_BOOT_POWER_SEQUENCE — Secuencia de inicialización energética desde la ROM

**Fuentes:** **[ROM]** `OS4.0.2.0.XPZMIXM` extraída en `~/yupeilinux/rom/fs/` y `~/yupeilinux/rom/ramdisk/`; **[RC]** scripts `init*.rc` (327 archivos en vendor/odm/system/system_ext/product); **[SH]** scripts `init.kernel.post_boot*.sh` de `/vendor/bin`; **[DT]** `dtb2.dts`/`dtbo_0_0.dts`; **[OBS]** valores runtime de la tablet (`HYPEROS_POWER_ARCHITECTURE.md`, kernel `6.6.118`).  
**Nota:** los `.ko` de la ROM son 6.6.57; el kernel de `boot.img` es 6.6.118 (ver discrepancia en `YUPEI_VENDOR_BINARY_ANALYSIS.md`). La secuencia de scripts/rc sí es la de OS4.0.2.0.

---

## 1. Mapa de scripts de arranque relevantes

| Fase / archivo | Qué hace (energía) |
|---------------|--------------------|
| `boot.img` cmdline: `cpufreq.default_governor=performance`, `sysctl.kernel.sched_pelt_multiplier=4`, `irqaffinity=0-1`, `cgroup_disable=pressure`, `cgroup.memory=nokmem,nosocket` | Default de gobernador temporal; `init.kernel.post_boot.sh` lo sustituye por `walt`. |
| `vendor_boot` ramdisk (`first_stage_ramdisk/fstab.qcom`, `lib/modules/*.ko` 455) | Monta particiones y carga módulos base (incluye `sched-walt.ko`, `perfmgr.ko`, `msm_performance.ko`, `qcom_lpm.ko`, `qcom-cpufreq-hw.ko`, `msm_kgsl.ko`, `governor_msm_adreno_tz.ko`, `memlat.ko`, `bwmon.ko`, `qcom-dcvs.ko`, `sched-penalty.ko`, `mi_game.ko`, `perf_helper.ko`, `plat_common.ko`, `vip_sched.ko`, `rtg.ko`...). |
| `vendor_dlkm/lib/modules/*.ko` (403; `first_stage_ramdisk` + `vendor_dlkm`; `system_dlkm` 24 MB) | Módulos DLKM (misma vermagic 6.6.57); `vendor_dlkm/etc` |
| `system/system/etc/init/hw/init.rc` | Monta cgroups (`/dev/cpuctl`, `/dev/cpuset`, `/dev/blkio`, `/dev/memcg`); `write /dev/cpuctl/nnapi-hal/cpu.uclamp.min 1` y `latency_sensitive 1`; chown/chmod de `/sys/power/*`; `write /sys/power/sync_on_suspend 0`; permisos de nodos interactivos heredados. |
| `vendor/etc/init/hw/init.qti.kernel.rc` | `on early-init`: `write /proc/sys/kernel/sched_boost 1`; monta tracefs; `on post-fs`: `cpu.uclamp.sched_boost_no_override=1` en `foreground`/`top-app`, `cpu.uclamp.colocate` (`top-app=1`, `background/foreground=0`); `on property:sys.boot_completed=1`: arranca `kernel-boot`, **`kernel-post-boot`** (`/vendor/bin/init.kernel.post_boot.sh`) y `memory-post-boot`; `on charger`: arranca `kernel-post-boot`. |
| `vendor/etc/init/hw/init.target.rc` | Permisos 0666/0664 en nodos de scheduling Xiaomi/Qualcomm (`metis`, `migt`, `mi_game`, `perf_helper`, `unionpower`, `powersave`, `walt` governor policy0/6, etc.); **`on charger`: `write /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled n`** y clkscale/auto_hibern8 de UFS. Importa `init.mi_thermald.rc`. |
| `vendor/src`-style scripts `vendor/bin/init.kernel.post_boot.sh` → `init.kernel.post_boot-tuna.sh 4` → `init.kernel.post_boot-tuna_default_2_3_2_1.sh` | **Configuración efectiva de WALT, cpufreq, HMP/EAS, cpusets, bus_dcvs/bwmon/memlat, suspensión (`s2idle`, `sleep_disabled N`) y min freqs**. Ver §2. |
| `vendor/bin/init.qcom.post_boot.sh` | Script Qualcomm legado (servicio `qcom-post-boot` en `init.qcom.rc:779`), con condicionales por `ro.board.platform`/soc; menos crítico porque el kernel-post-boot (nuevo) configura WALT/governor. |
| `vendor/etc/init/hw/init.mi_thermald.rc` | `on charger` y `on boot`: `start mi_thermald` (root). |
| `vendor/etc/init/vendor.qti.hardware.perf2-hal-service.rc` | Servicio `perf2-hal-1-0` (`class hal`, root, AIDL `vendor.qti.hardware.perf2`); triggers `vendor.change.cgroup` → cpuset/cpuctl/blkio/timerslack. |
| `vendor/etc/init/vendor.xiaomi.hardware.miperf2-service.rc` | `mkdir /data/vendor/miperf2`, servicio `miperf2-hal` (`class hal`, root). |
| `vendor/etc/init/vendor.xiaomi.hardware.uniperf-service.rc` | Servicio `uniperf_halservice` (`class hal`, root, `interface aidl vendor.xiaomi.hardware.uniperf`, `SYS_NICE`); triggers por `persist.vendor.uniperf.debug.*` y reinicio de zygote. |
| `vendor/etc/init/poweropt-service.rc` | Servicio `poweropt-service` (`class hal`, system, `readproc input`). |
| `vendor/etc/init/android.hardware.power-service.rc` | `vendor.power` (`class hal`, system). |
| `system_ext/etc/init/init.miui.ext.rc` | Arranca `system_perf_init` (`/system_ext/xbin/system_perf_init`) antes de zygote, `mqsasd` (daemon Xiaomi con socket `miuibpfservice`), `inject_mgr`, etc.; crea `/mnt/rescue/system_optimize/{performance,power,thermal}` y `/data/miuilog/{power,thermal}`. |
| `system_ext/etc/init/init.miui.cameraopt.rc` | `write /dev/cpuctl/camera-daemon/limit-level3/cpu.uclamp.min 50` (boost de cámara). |
| `system/system/etc/init/atrace.rc`, etc. | Solo permisos/trazado. |

---

## 2. Selección de script post-boot en `yupei` **[ROM/SH + OBS]**

```sh
# init.kernel.post_boot.sh
platformid=$(cat /sys/devices/soc0/soc_id)
case "$platformid" in
  "618"|"639")  init.kernel.post_boot-sun.sh 2 ;;
  "655"|"681"|"694") init.kernel.post_boot-tuna.sh 4 ;;
  "686"|"659") init.kernel.post_boot-kera.sh 3 ;;
esac
```

- En la tablet: `/sys/devices/soc0/soc_id = 694`, `/sys/devices/soc0/machine = TUNAP` **[OBS]** → se ejecuta **`init.kernel.post_boot-tuna.sh 4`**.
- `tuna.sh` calcula la topología de clústeres leyendo `policy*/related_cpus` y `topology/cluster_id`: `2_3_2_1` (cpu0-1, cpu2-4, cpu5-6, cpu7) **[OBS: 2/3/2/1]** → ejecuta **`init.kernel.post_boot-tuna_default_2_3_2_1.sh`**.
- El script `sun_*` (aunque `ro.board.platform=sun`) **no se usa** en este SoC; el ID 694 está en el grupo `tuna` del dispatcher.

### 2.1 Configuración exacta que escribe `tuna_default_2_3_2_1.sh` **[SH]**

**Core control (hotplug asistido):**
- cpu0: `nrrun_cpu_mask=0xFF`, misfit/assist=0; `enable=0`; (coincide con `core_ctl enable=0` observado en cpu0).
- cpu2: `min_cpus=3`, `busy_up_thres=60`, `busy_down_thres=30`, `offline_delay_ms=100`, `task_thres=3`, `not_preferred=0 0 0`, `nrrun_cpu_mask=0xFC`, `nrrun_cpu_misfit_mask=0x63`; `enable=0`.
- cpu5: `min_cpus=0`, `min_partial_cpus=2`, `busy_up=60`, `busy_down=30`, `task_thres=2`, `not_preferred=1 1`, `nrrun_cpu_mask=0xE0`, `assist_cpu_mask=0x1C`, `assist_cpu_misfit_mask=0x03`; **`enable=1`**.
- cpu7: `min_cpus=0`, `busy_up=60`, `busy_down=30`, `task_thres=1`, `not_preferred=1`, `nrrun_cpu_mask=0x80`, misfit/assist=0x7C/0x7C/0x03; **`enable=1`**.

**WALT (`/proc/sys/walt`):**
- `sched_max_freq_partial_halt = 1190400`.
- `sched_sbt_delay_windows=0`; `sched_sbt_pause_cpus=0x60`.
- `sched_upmigrate = "95 95 95"`; `sched_downmigrate = "85 85 85"`; `sched_group_downmigrate=80`; `sched_group_upmigrate=90`; `sched_walt_rotate_big_tasks=1`.
- `sched_coloc_downmigrate_ns=400000000`; `sched_coloc_busy_hyst_cpu_ns = "16000000 16000000 16000000 16000000 16000000 16000000 16000000 5000000"`; `sched_coloc_busy_hysteresis_enable_cpus=248`; `sched_coloc_busy_hyst_cpu_busy_pct = "10 10 10 10 10 10 10 95"`.
- `sched_util_busy_hyst_cpu_ns = "8500000 8500000 8500000 8500000 8500000 8500000 8500000 2000000"`; `sched_util_busy_hysteresis_enable_cpus=255`; `sched_util_busy_hyst_cpu_util = "1 1 1 1 1 1 1 15"`.
- `sched_cluster_util_thres_pct=40`; `sched_idle_enough=30`; `sched_ed_boost=10`.
- `sched_early_upmigrate/downmigrate` calculados a partir de `freq_to_migrate=1248000` y `policy0/scaling_max_freq` (2001600?) y los up/down (95/85).
- `sched_pipeline_cpus = 152` (0x98 = cpu3,4,7 “1P+2G”); `walt_low_latency_task_threshold=325`.
- `cluster0..3/smart_freq/legacy_freq_levels`: `cluster0: 0 1804800 6 1804800 7 1804800 8 1804800`; `cluster1/2: 0 2707200 6 2707200 7 2707200 8 2707200`; `cluster3: 0 2956800 6 2956800 7 2956800 8 2956800`.
- `sched_boost=0`; `input_boost/input_boost_freq = "1075200 0 0 0 0 0 0 0"`; `input_boost_ms=40`; `powerkey_input_boost_freq = "1785600 0 2611200 0 0 2611200 0 2515200"`; `powerkey_input_boost_ms=400`.
- `sched_pipeline_cpus` fijado; `perf_helper/sched_assi/sched_long_runnable=3000`; `sched_long_running` según script.
- `proc/sys/kernel/sched_pelt_multiplier=1` en la rama `else` (no WALT); con WALT no se escribe (cmdline ya fija 4).

**Gobernador cpufreq y WALT tunables:**
- `policy0/2/5/7/scaling_governor = "walt"`; `down_rate_limit_us=0`, `up_rate_limit_us=0` en las 4.
- `walt/pl = 0` en las 4; `rtg_boost_freq`: policy0 614400, policy2 787200, policy5 787200, policy7 0.
- `hispeed_freq`: policy0 1075200, policy2 1190400, policy5 1190400, policy7 1478400.
- `scaling_min_freq`: policy0 441600, policy2 633600, policy5 480000, policy7 614400; escribe `/data/vendor/perfd/default_scaling_min_freq = "0:441600 2:633600 5:480000 7:614400"`.
- `sched_util_clamp_min_rt_default=0`.

**Cpusets:** `background` y `system-background` = `0-1 5-6` (coincide con lo observado; el resto los crea/llena Android framework).

**bus_dcvs (Qualcomm):**
- Para cada `bus_dcvs/*`: `boost_freq = hw_min_freq`.
- `LLCC/*bwmon-llcc`: `mbps_zones="5340 8132 9155 12298 14236 16265 18478"`, `sample_ms=4`, `io_percent=80`, `hist_memory=20`, `idle_length=1`, `down_thres=30`, `guard_band_mbps=0`, `up_scale=250`, `idle_mbps=1600`, `window_ms=40`.
- `DDR/*bwmon-ddr`: `mbps_zones="2086 5161 5931 6515 7980 10437 12157 14060 16113 18161"`, `sample_ms=4`, `io_percent=80`, `hist_memory=20`, `idle_length=1`, `down_thres=30`, `guard_band_mbps=0`, `up_scale=250`, `idle_mbps=1600`, `window_ms=40`.
- `*/*latfloor`: `ipm_ceil=25000`; `L3/*gold ipm_ceil=4000`; `L3/*prime ipm_ceil=20000`; `DDRQOS/*gold ipm_ceil=50`; `DDRQOS/*prime ipm_ceil=100`.
- `DDR/*prime`: `freq_scale_pct=25`, `freq_scale_floor_mhz=1500`, `freq_scale_ceil_mhz=2726`.

**Suspensión / idle:**
- `echo s2idle > /sys/power/mem_sleep`.
- **`echo N > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled`**.
- `printk=4`; `setprop vendor.post_boot.parsed 1`.

---

## 3. Respuesta directa: ¿quién habilita cada mecanismo?

| Mecanismo | Quién lo habilita/configura | Evidencia | Estado en runtime |
|-----------|-----------------------------|-----------|-------------------|
| **`sleep_disabled`** | **`init.kernel.post_boot-tuna_default_2_3_2_1.sh`** (en `on property:sys.boot_completed=1` → `start kernel-post-boot`; también en `on charger`). Además `init.target.rc` escribe `n` en `on charger` (`/sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled`). El valor `N`/`n` lo interpreta `qcom-lpm-sysfs.c` con `kstrtobool` → `false` (0) ⇒ **habilita los estados profundos**. El default del código `bool sleep_disabled = true` sería WFI-only si el script no se ejecutara. | **[SH] [RC]** líneas: `tuna_default...sh:266`, `init.target.rc:670`; `qcom-lpm-sysfs.c` `sleep_disabled_store` | En runtime el nodo existe; no legible para `shell` **[?]** confirmar con root (`cat` debe dar 0). |
| **`prediction_disabled`** | **Nadie lo escribe** en ningún `.rc`/script de la ROM (búsqueda en 327 rc + `/vendor/bin/init*.sh`: 0 coincidencias). Permanece en su default de código `bool prediction_disabled = false` ⇒ **predicción activada**. | **[ROM]** búsqueda exhaustiva; `qcom-lpm.c:50` | Activo salvo que un servicio con root lo cambie en runtime **[?]** (no hay string `prediction_disabled` en los binarios HAL analizados). |
| **WALT** | Módulo `sched-walt.ko` cargado en arranque temprano (vendor_boot/vendor_dlkm) + `CONFIG_SCHED_WALT`; `init.qti.kernel.rc` fija `sched_boost 1` en early-init (luego el script lo baja a 0); el script `tuna_default_2_3_2_1.sh` escribe todos los tunables WALT y pone gobernador `walt` en las 4 políticas. | **[RC] [SH] [ELF modinfo]** | `scaling_governor=walt` en policy0/2/5/7 **[OBS]**; nodos `/proc/sys/walt/*` presentes. |
| **Energy Model / EAS** | **Kernel** (`CONFIG_ENERGY_MODEL=y`, `CONFIG_SCHED_MC=y`); se construye a partir de OPPs de `qcom-cpufreq-hw` + `dynamic-power-coefficient` de DT (`cpu0-1=100`, `cpu2-6=121`, `cpu7=295`) e idle-states; no requiere userspace. `sched_energy_aware` no se escribe en rc/scripts → default del kernel habilitado cuando hay EM. | **[DT] [OBS config.gz]** | EAS/EM activos; valores de `sched_energy_aware`/`util_clamp` no legibles sin root. |
| **Políticas de frecuencia (cpufreq)** | Driver `qcom-cpufreq-hw.ko` (EPSS, DT `compatible="qcom,cpufreq-epss"`); gobernador inicial `performance` por cmdline, sustituido por **`walt`** en las 4 políticas por el script post-boot; mínimos fijados por script (`scaling_min_freq`); máximos y boosts dinámicos los cambian `perf2`/`libqti-perfd`/`perfmgr` en runtime. | **[SH] [DT] [OBS]** | `scaling_min_freq` observado ≈ valores del script (policy7 algo mayor: 633600 vs 614400 por ajuste posterior de HAL/thermal **[?]**). |
| **Idle states / PSCI / genpd** | Kernel `psci_idle` + `qcom_lpm.ko` + `qcom-cluster-lpm` (DT `qcom,lpm-cluster-dev` + `domain-idle-states` cluster-d4/cx-ret/cluster-e3); userspace solo escribe `sleep_disabled` y `mem_sleep=s2idle`. | **[DT] [SH] [RC]** | `current_driver=psci_idle`, `current_governor=qcom-cpu-lpm` **[OBS]**. |
| **PerfMgr / msm_performance / perf2 / power** | Módulos cargados; HALs `class hal` arrancados por init (`vendor.power`, `poweropt-service`, `perf2-hal`, `miperf2`, `uniperf`); `perfmgr` y `msm_performance` se alimentan de los HAL vía sysfs (nodes en `resourceconfigs`). | **[RC] [XML]** | Servicios observados en `ps` **[OBS]**. |
| **Térmica** | `mi_thermald` (root) arrancado en `on boot`/`on charger`; HAL `android.hardware.thermal-service.qti`; cooling devices y zonas en DT/kernel. | **[RC] [DT]** | `mi_thermald` presente; `Thermal Status: 0`. |
| **KGSL/GPU** | `msm_kgsl.ko` + `governor_msm_adreno_tz.ko`; DT `qcom,kgsl-3d0@3d00000` con pwrlevels; script post-boot no toca kgsl directamente (solo `miui` scripts de otros targets); `libqti-perfd`/HALs modifican `min/max_pwrlevel` en runtime. | **[DT] [ELF]** | `/sys/class/kgsl*` denegado a `shell`; módulo cargado. |
| **UCLAMP/cgroups** | `init.rc`: `nnapi-hal uclamp.min=1`, `latency_sensitive=1`; `init.qti.kernel.rc`: `foreground/top-app sched_boost_no_override=1`, `top-app colocate=1`; `init.miui.cameraopt.rc`: `camera-daemon/limit-level3 uclamp.min=50`; Android framework crea/puebla cpusets/cpuctl y `nnapi-hal` (observado `nnapi-hal uclamp.min=1.00`). | **[RC] [OBS]** | Coincide con lo observado. |
| **`vendor.post_boot.parsed=1`** | Lo pone el script al terminar; algunos HAL esperan esta propiedad antes de aplicar boosts. | **[SH]** | **[?]** no leído (prop de vendor). |

---

## 4. Secuencia temporal reconstruida

```text
[Bootloader/firmware] → carga boot.img (kernel 6.6.118) + vendor_boot (DTB tunap + ramdisk con 455 .ko)
  └─ kernel init: cmdline governor=performance, irqaffinity=0-1, pelt_multiplier=4
  └─ first stage init: monta super/erofs, vendor_dlkm; modprobe módulos (sched-walt, qcom_lpm, qcom-cpufreq-hw, perfmgr, ...)
  └─ init.rc (system): monta cgroups; nnapi uclamp; /sys/power permisos; sync_on_suspend=0
  └─ init.qti.kernel.rc:
       early-init: sched_boost=1, tracefs
       post-fs: uclamp sched_boost_no_override / colocate
       boot_completed=1: start kernel-boot, kernel-post-boot, memory-post-boot
  └─ kernel-post-boot.sh → soc_id 694 → tuna.sh 4 → topología 2_3_2_1 → tuna_default_2_3_2_1.sh:
       core_ctl (enable cpu5/7), WALT tuning, governor=walt (4 policies), min freqs, cpusets bg/sysbg,
       bus_dcvs bwmon/memlat/DDRQOS, mem_sleep=s2idle, sleep_disabled=N (HABILITA idle profundo)
  └─ init.target.rc (on charger): sleep_disabled=n; permisos nodos metis/migt/mi_game/perf_helper/unionpower/powersave
  └─ init.mi_thermald.rc (on boot/charger): start mi_thermald (root)
  └─ class hal (core/hal): vendor.power, poweropt-service, perf2-hal, miperf2-hal, uniperf_halservice, thermal HAL
  └─ system_ext init.miui.ext.rc: system_perf_init, mqsasd (socket miuibpfservice), inject_mgr, estabilidad
  └─ zygote → system_server: PowerManagerService, BatteryStats, DeviceIdle; ActivityManager crea/puebla cpusets/cpuctl
  └─ Android framework/HAL → IPower/IPerf/perfmgr/msm_performance/thermal en runtime
  └─ /system_ext/xbin/system_perf_init y servicios Xiaomi → ajustes de perfil/rendimiento (sin fuente; [?])
```

---

## 5. Qué parámetros necesitan inicialización desde userspace y cuáles son autónomos

| Autónomo (kernel/firmware) | Requiere escritura de arranque (script/init de la ROM) | Requiere runtime de HAL/framework Android |
|----------------------------|--------------------------------------------------------|-------------------------------------------|
| Carga de módulos y probe de drivers (EPSS, PSCI, genpd, kgsl, bus_dcvs, memlat, qcom_lpm, sched-walt). | `scaling_governor=walt` en policy0/2/5/7 (si no, queda el default `performance` del cmdline o `schedutil` del else). | `perf2-hal`/`libqti-perfd`: boosts de launch/app/juego y cambios de `cpu_min/max_freq`, `sched_boost`, `sched_user_hint`, pipeline, `uclamp`, cpuset. |
| Energy Model/EAS (EM del DT + OPP LUT), `sched_pelt_multiplier=4`, `irqaffinity=0-1`. | Todos los `/proc/sys/walt/*` del script (up/down 95/85, pipeline_cpus 152, smart_freq levels, input boost 1075200/40 ms, powerkey boost, histéresis, etc.). | `mi_thermald`: `thermal_message/*`, `brightness_clone`, cooling devices, límites de carga; `miperf2`/`uniperf`: hints Xiaomi→IPerf. |
| `qcom_lpm`/`psci_idle`/`qcom-cluster-lpm` en sí (driver+gobernador). | `sleep_disabled=N` (sin esto, default `true` ⇒ solo WFI/estado somero) y `mem_sleep=s2idle`. | `perfmgr` (parámetros de módulo y escritura de nodos), `poweropt-service` (features por escenario). |
| DVFS de bus/DDR/L3/LLCC y memlat (driver+firmware), thermal zones/cooling devices base, KGSL/TZ. | `scaling_min_freq` por política, `sched_util_clamp_min_rt_default=0`, `core_ctl` params, cpuset background/system-background, bus_dcvs bwmon/memlat/DDRQOS, `sched_boost=0` tras early-init. | Framework: cpusets `top-app/foreground`, `ProcessManager/greezer`, Doze; DisplayManager/refresh; `system_perf_init`/`mqsasd`. |
| Sensores térmicos/PMIC/BCL y límites hardware. | `uclamp` inicial de cgroups (`nnapi-hal`, `top-app/foreground/background`, `camera-daemon/limit-level3`). | `SchedBoostService`, `GameManagerService`, `poweropt` callbacks. |

**Conclusión para Arch Linux ARM:** el script `init.kernel.post_boot-tuna_default_2_3_2_1.sh` + unas pocas líneas de `init.qti.kernel.rc`/`init.rc` son la **especificación exacta** de lo que el arranque Android escribe para dejar WALT, gobernador, idle profundo, cpusets y bus_dcvs funcionales. Ese es el conjunto mínimo reproducible desde userspace Linux (con root) sin reimplementar gobernadores. Todo lo demás (boosts, perfiles, térmica Xiaomi, Doze) es runtime Android/HAL y se pierde si no se sustituye.
