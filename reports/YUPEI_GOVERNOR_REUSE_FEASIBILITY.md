# YUPEI_GOVERNOR_REUSE_FEASIBILITY — Reutilización en Arch Linux ARM sin framework Android

**Objetivo de esta etapa:** exclusivamente investigación y comprensión; **no se desarrolla ningún governor ni daemon nuevo**. Este documento resume, para cada mecanismo ya existente en `yupei` (Snapdragon 8s Gen 4, kernel 6.6.118 vendor), qué parte es reutilizable en un userspace Linux convencional (Arch Linux ARM) manteniendo el kernel/firmware/drivers de Qualcomm/Xiaomi, qué se pierde al eliminar Android, qué depende de Binder/Android y qué habría que verificar con root.

**Evidencia:** `YUPEI_WALT_INTERNALS.md`, `YUPEI_CPU_LPM_INTERNALS.md`, `YUPEI_CPUFREQ_HW_INTERNALS.md`, `YUPEI_GPU_MEMORY_DVFS.md`, `YUPEI_ANDROID_POWER_DEPENDENCIES.md`, `HYPEROS_POWER_ARCHITECTURE.md`; fuentes `MiCode/Xiaomi_Kernel_OpenSource:yupei-w-oss` (6.6.57), `xiaomi-onyx-dev/android_kernel_xiaomi_sm8735:seventeen` (6.6.144), observación directa en el dispositivo (`[OBS]`). Los niveles de evidencia y las incógnitas (`[?]`) se mantienen.

---

## 1. Resumen ejecutivo

- **La mayor parte de la inteligencia energética de bajo nivel vive en el kernel vendor + firmware, no en Android.** WALT, `qcom-cpu-lpm`/`qcom-cluster-lpm`, `qcom-cpufreq-hw` (EPSS/OSM), `msm_adreno_tz`, `gpubw_mon`, `bus_dcvs`/`memlat`/`bwmon` y `cpuidle-psci` son código kernel GPL o firmware; siguen operando si se arranca el kernel de Xiaomi con un userspace Linux y sin Binder.
- **La capa que se pierde es la de políticas dinámicas:** `PowerManagerService` + `vendor.power` (`powerhint.xml`), `perf2-hal` (`perf/*.xml`), `miperf2`, `uniperf`, `poweropt-service`, `mi_thermald`, `SchedBoostService`, `greezer`/`ProcessManager`, y el framework de Doze/display. Todos dependen de Android/Binder/propiedades/XML y de servicios propietarios.
- **Ruta más viable:** conservar el **kernel vendor** (o un kernel basado en él con los mismos drivers+DT+firmware) y aportar desde Arch Linux ARM únicamente los ajustes de arranque/runtime en las interfaces sysfs/procfs existentes (`scaling_max_freq`, `sleep_disabled`, `sched_boost`, `input_boost`, cgroups, cooling devices), sin reimplementar gobernadores. La alternativa mainline (portar WALT/LPM/EPSS/DCVS/TZ) es mucho más costosa y pierde firmware propietario (TZ GPU, CPUCp, EPSS/CPR).
- **Lo que no se puede conservar sin Android** (salvo reimplementación equivalente en userspace, fuera del alcance de esta etapa): perfiles automáticos por app/escenario, boosts de lanzamiento/juego/cámara/vídeo, política térmica Xiaomi (`mi_thermald` + `thermal-map.conf`), gestión de carga Xiaomi (`xm_power`), doze/ahorro adaptativo del framework, y la selección de modo de refresco/brillo ligada a térmica y apps.

---

## 2. Matriz por mecanismo

Leyenda: **K** = kernel vendor; **F** = firmware/DT; **A** = userspace Android/Xiaomi (Binder/XML/propiedades); **R** = reutilizable tal cual en Arch con kernel vendor; **P** = parcial (requiere aportar parámetros o un script de arranque); **N** = no reutilizable sin reescribir/reimplementar; **?** = requiere root para confirmar.

| Mecanismo | Dónde reside | Funciona sin Android | Qué se pierde sin Android | Reutilización en Arch Linux ARM |
|-----------|--------------|----------------------|---------------------------|---------------------------------|
| **WALT** (`walt.c`, `walt_cfs.c`, `walt_lb.c`, `pipeline.c`, `smart_freq.c`, `boost.c`, `input-boost.c`, `core_ctl.c`, `walt_halt.c`, `penalty.c`) | K (+ parches Xiaomi en `yupei-w-oss`) | **Sí** (defaults de `walt_config.c`: ventana 16 ms, `MAX_RECENT_AVG`, up/down 100/95, input boost 40 ms, etc.) | Ajuste runtime por HAL/perfmgr: `sched_boost`, `sched_pipeline*`, `eff`/`smart_freq`, `sys_miui_power_enhance`, `sched_upmigrate/downmigrate`, `sched_coloc_*`, `uclamp` de cgroups, boosts de app/juego | **R/P**: el código va en el kernel; un script/udev puede escribir los `/proc/sys/walt/*` deseados en boot. Sin eso quedan los defaults. |
| **`walt` governor cpufreq** (`cpufreq_walt.c`, `get_next_freq`, `walt_map_util_freq`) | K | **Sí** | Nada esencial; sólo pierde `tunables` (`boost`, `hispeed_*`, `rtg_boost_freq`, `adaptive_*`, `zone_util`) si nadie los escribe; `target_loads` existe en `yupei` 6.6.57, eliminado en `onyx` 6.6.144 | **R**: gobernador activo por defecto vía DT/`cpufreq.default_governor` (cmdline pide `performance` pero init cambió a `walt`; en Arch hay que seleccionar `walt` explícitamente en boot). |
| **Energy Model / EAS / UCLAMP** | K + F (EM registrado por driver/DT) | **Sí** (`sched_energy_aware` depende de EM poblado y `CONFIG_ENERGY_MODEL`) | No hay pérdida de EM en sí; se pierden políticas de uclamp por cgroup que Android configura | **R** con kernel vendor+DT; en mainline habría que aportar EM calibrado (medido) y DT. `uclamp` por cgroup disponible vía cgroup v1/v2 si se monta. |
| **`qcom-cpu-lpm` + `qcom-cluster-lpm` + `psci_idle`** | K + F (PSCI/EL3, DT idle-states/genpd) | **Sí**, pero **`sleep_disabled` arranca en `true`** en el código: si nadie lo cambia, sólo WFI/estados someros | El write de `sleep_disabled=0`/`prediction_disabled` que hacía init/HAL; PM QoS de audio/display/DMA desde Android | **R/P**: governor y driver en kernel; en Arch basta escribir `0` en el sysfs del governor en arranque (interfaz `qcom-lpm-sysfs.c`). Sin ese paso, no hay power collapse. Verificar nombres/ruta exactos con root. |
| **`qcom-cpufreq-hw` (EPSS/OSM, LUT, voltajes, LMH)** | K + F (EPSS/OSM/CPR, RPMh/PMIC, LUT firmware) | **Sí** | Los caps/limites dinámicos que ponían `perfmgr`, thermal HAL y `poweropt` (sin ellos, `scaling_max_freq` queda en el máximo de `cpuinfo` si nada lo toca) | **R**: driver, OPPs, voltajes hardware y LMH térmico se conservan íntegros con kernel vendor. Se pueden escribir límites desde Arch si se desea, pero no se reimplementa el DVFS. |
| **`governor_msm_adreno_tz` + KGSL** | K + F (TZ/QSEE vía SCM para nivel GPU) | **Sí**, si TZ/QSEE sigue presente (mismo firmware/bootloader) | Ajustes de `min/max_pwrlevel`, `force_clk_on`, `thermal_pwrlevel`, boosts de GPU desde `powerhint`/perf2/juego | **R** con kernel vendor: el gobernador y KGSL funcionan sin Android; sysfs `/sys/class/kgsl/kgsl-3d0/*` quedaría accesible a root en Arch. |
| **`governor_gpubw_mon` + `bus_dcvs`/`memlat`/`bwmon`/DDRQOS/L3/LLCC** | K + F (CPUCp/SCMI/RPMh, dynpf/c1dcvs, interconnect) | **Sí** (votos de clientes kernel: GPU, CPU, display si el driver está) | Votos de clientes Android/Xiaomi (cámara/vídeo/NPU, perfiles de juego) y algún tuning de parámetros por sysfs | **R/P**: drivers y gobernadores en kernel; en Arch los nodos `/sys/devices/system/cpu/bus_dcvs/*` y devfreq siguen; parte de la agregación final es firmware CPUCp. |
| **Térmica kernel (zonas, cooling devices, cpufreq/devfreq cooling, BCL)** | K + F (PMIC/ADC/TSENS) | **Sí** (protección hardware y cooling devices existen) | La **política** de `mi_thermald`/`thermal-map.conf`/`thermald-devices.conf` (reducción de FPS, backlight, carga, límites por nivel térmico) | **P**: sensores y cooling devices reutilizables; la política Xiaomi no (binario/root, config ofuscada). En Arch sin `mi_thermald` habría que ajustar trip points/cooling a mano o con reglas propias. |
| **`vendor.power` + `powerhint.xml`** | K (perfmgr/msm_performance) + A | No como servicio; sus efectos en kernel sí existen pero sin quien los active | Todos los PowerHints por escenario (vídeo, VR, cámara, lanzamiento, juego), el mapeo ID→recursos | **N** el servicio (Binder/AIDL, XML y binario propietario); **P** los nodos kernel subyacentes si se identifican con root. |
| **`perf2-hal` + `perf/*.xml`** | A (root) + K (`msm_performance`, `perfmgr`, sched_boost, cpufreq/GPU limits) | No | Boosts de app launch, `SCHEDBOOST`, `CPUBOOST_*`, GPU/LLCC, transiciones cgroup/timerslack por propiedades | **N** el binario/AIDL; **R/P** las transiciones `vendor.change.cgroup` se pueden reproducir con reglas de udev/init propias en Arch, y los sysfs subyacentes con root. |
| **`miperf2`, `uniperf`, `poweropt-service`, `SchedBoostService`, `greezer`, `ProcessManager`, `GameManagerService`** | A (binarios propietarios root/system) | No | Optimizaciones Xiaomi por app/escenario, congelación/prioridad de procesos, game mode, ahorro en offscreen/PSM/cámara/vídeo | **N** sin Android/Binder/binarios; sólo se puede replicar la parte sysfs que toquen (a identificar con `strace`/root). |
| **`mi_thermald` + `xm_power` (carga/batería)** | A root + K (`mca_*`, `bq27z561`, etc.) | El kernel sigue gestionando carga básica; `mi_thermald` no | Política térmica y de carga Xiaomi, límites de corriente, wireless, backlight-clone, FPS por nivel | **N** el daemon; **P** nodos `thermal_message/*` y `xm_power/*` si se accede con root y se decide política propia. |
| **Framework Doze/DeviceIdle/BatterySaver y DisplayManager (refresh/brightness)** | A | No | Doze, App Standby, ahorro adaptativo, modo de refresco dinámico por app/térmica, brillo automático, `display-fps` cooling | **N** el framework; en Arch se sustituye por suspend del kernel + gestión de frecuencia/brillo propia. `thermallevel_to_fps.xml` es sólo una tabla de referencia. |

---

## 3. ¿Qué se puede prometer con cada estrategia de integración?

### Estrategia A — Kernel vendor Xiaomi + userspace Arch Linux ARM (recomendada)

- **Se conserva:** todo lo marcado **R** y **P** en la tabla: WALT, `walt` governor, EAS/EM, `qcom-cpu-lpm`/`qcom-cluster-lpm`+PSCI, `qcom-cpufreq-hw`/EPSS/LMH, KGSL+`msm_adreno_tz`+`gpubw_mon`, `bus_dcvs`/`memlat`/`bwmon`, térmica kernel, sensores.
- **Hay que aportar desde Arch (sin reimplementar gobernadores):**
  1. En arranque temprano, escribir en los nodos que antes tocaba init/HAL: gobernador `walt` en las 4 políticas, `sleep_disabled=0` (y `prediction_disabled=0` si procede) en el sysfs de `qcom-cpu-lpm`, parámetros `/proc/sys/walt/*` deseados (valores confirmados con root), cpusets/cpuctl/pesos/uclamp y timer slack para procesos.
  2. Política de perfiles simple (escritura de `scaling_min/max_freq`, `sched_boost`, `input_boost`, `kgsl` pwrlevels) según eventos de userspace (login, juego, suspensión). No es un governor nuevo: es configuración de interfaces existentes.
  3. Suspensión: systemd/logind + `echo mem > /sys/power/state` (con `mem_sleep`/`suspend_stats` verificados con root), y reanudación de los nodos de arranque, porque no hay PowerManagerService que lo haga.
  4. Térmica: sin `mi_thermald`, los cooling devices del kernel y los trip points DT siguen protegiendo; para reproducir la política Xiaomi (bajar FPS/backlight/frecuencia por niveles) se necesitaría configuración adicional (fuera del alcance de esta etapa).
- **Se pierde:** perfiles automáticos Qualcomm/Xiaomi, PowerHints por escenario, `mi_thermald`, `xm_power`, Doze/display inteligente. El consumo en reposo y en cargas típicas puede parecerse bastante si se configuran bien WALT/LPM/limits, pero **no será idéntico** sin la capa de políticas; no se ha medido aún (requiere instrumentación).

### Estrategia B — Kernel mainline/LTS + portar drivers/gobernadores

- WALT es un parche grande y no upstream (vendor hooks GKI, `android_vendor_data1`, `sched.h` modificado, `pipeline`, `smart_freq`, `walt_halt`); portarlo a 6.6 LTS es posible (el código es GPL y está en `yupei-w-oss`/`onyx`), pero costoso y frágil (difiere entre 6.6.57 y 6.6.144; el dispositivo usa 6.6.118).
- `qcom-cpufreq-hw`, `qcom-cpu-lpm`/`qcom-cluster-lpm`, `dcvs`/`memlat`/`bwmon`, `governor_msm_adreno_tz`/`gpubw_mon` están en árboles vendor; algunos tienen versiones upstream parciales (`cpuidle-psci`, `cpufreq` EPSS no upstream para SM8735, `devfreq` sí). Habría que portar DT (idle-states, OPP/EM, genpd `qcom,lpm-cluster-dev`, interconnect, cooling, kgsl node) y firmware dependencies (EPSS/CPR, PSCI, TZ/QSEE, CPUCp) — TZ/CPUCp no son reemplazables en mainline.
- **Se pierde** `msm_adreno_tz` (depende de llamadas SCM a TZ con ABI propietario) y el firmware CPUCp (`dynpf`/`c1dcvs`); habría que usar gobernadores alternativos (simple_ondemand / propios fuera de alcance) y EM calibrado por medición. Es la opción más “pura” pero mucho más trabajo y menor fidelidad inicial.

### Estrategia C — Híbrida

- Kernel vendor de Xiaomi para todo lo que dependa de firmware/ABI (EPSS, PSCI, KGSL/TZ, CPUCp/DCVS) y portar a mainline sólo piezas sin firmware si se quiere actualizar a largo plazo. En la práctica, para “aprovechar al máximo la ingeniería energética ya desarrollada”, **A** es la que conserva más funcionalidad con menos riesgo.

---

## 4. Interfaz de configuración disponible desde un userspace Linux (kernel vendor)

| Área | Nodos/interfaces a usar (observados o de código) | Estado sin root en el dispositivo |
|------|--------------------------------------------------|-----------------------------------|
| cpufreq | `/sys/devices/system/cpu/cpufreq/policy{0,2,5,7}/{scaling_governor,scaling_min_freq,scaling_max_freq,scaling_cur_freq,stats/*}` | Legibles; escritura requiere root (en Arch con kernel propio, root del sistema) |
| WALT | `/proc/sys/walt/*` (~90 nodos: `sched_boost`, `sched_upmigrate/downmigrate`, `input_boost/*`, `sched_pipeline*`, `sched_em_inflate_*`, `sched_coloc_*`, `sched_util_busy_hyst_*`, `sys_miui_power_enhance`, `sched_user_hint`, ...) | Listados, lectura denegada a `shell`; con root accesibles |
| UCLAMP/cgroups | `/dev/cpuctl/*/{cpu.shares,cpu.uclamp.min,cpu.uclamp.max,cpu.uclamp.latency_sensitive,cpu.idle}`, `/dev/cpuset/*/cpus` | Legibles; escritura requiere root |
| cpuidle | sysfs de `qcom-cpu-lpm` (`sleep_disabled`, `prediction_disabled`, por clúster/estado — `qcom-lpm-sysfs.c`), `/sys/devices/system/cpu/cpuidle/*`, `/sys/devices/system/cpu/cpu*/cpuidle/state*/disable` | `current_governor` legible; nodos de control restrictos/**?** ruta exacta a confirmar con root |
| CPU idle stats | `/sys/devices/system/cpu/cpu*/cpuidle/state*/{usage,time,disable}` | Legibles |
| suspensión | `/sys/power/{state,mem_sleep,wakeup_count,wake_lock,wake_unlock,suspend_stats}` | Denegados a `shell`; con root disponibles |
| GPU | `/sys/class/kgsl/kgsl-3d0/*`, `/sys/kernel/gpu/*` | Denegados a `shell`; con root disponibles |
| devfreq/bus | `/sys/class/devfreq/*`, `/sys/devices/system/cpu/bus_dcvs/{DDR,L3,LLCC,DDRQOS}/*`, `/sys/devices/system/cpu/bus_dcvs/memlat_settings/*` | Parcialmente legibles; `cur_freq` DDR/devfreq denegados |
| térmica | `/sys/class/thermal/thermal_zone*`, `cooling_device*`, `/sys/class/thermal/thermal_message/*`, `/sys/class/xm_power/*` | Zonas/cooling legibles; control y xm_power restringidos/**?** |
| propiedades/cgroup de perf2 | `vendor.change.cgroup={fg,bg,def}`, `vendor.change.cgroup.for.pid` → cpuset/cpuctl/blkio + `timerslack_ns` | Definido en `.rc`; sin `perf2-hal` habría que escribir directamente los cgroups/timerslack |

---

## 5. Incógnitas que bloquean decisiones finas (requieren root)

1. Valores reales de `/proc/sys/walt/*` en el dispositivo 6.6.118 (¿Xiaomi aplica defaults de `yupei-w-oss` o los modifica init/perfmgr? ¿Qué bits de `sys_miui_power_enhance` están activos?).
2. `sleep_disabled`/`prediction_disabled` reales de `qcom-cpu-lpm` y ruta sysfs exacta (`qcom_lpm/parameters` o `/sys/devices/system/cpu/cpuidle/...`).
3. Nodos exactos que escribe cada servicio (`strace` de `vendor.power`, `perf2-hal`, `poweropt`, `miperf2`, `uniperf`, `mi_thermald`) y valores de `msm_performance`/`perfmgr`.
4. OPPs/EM/DT: `operating-points-v2`, `idle-states`, `domain-idle-states`, `qcom,lpm-cluster-dev`, `qcom,per-core-dcvs`, `icc_scaling_enabled`, `compatible` EPSS.
5. GPU: gobernador activo exacto, `pwrlevels`, `gpu_freq_table`, `idle_timer`, estado de runtime PM; si `gpubw_mon` está asociado a un devfreq de bus.
6. DDR/L3/LLCC: `cur_freq` DDR, votantes y `memlat_settings` reales, `bwmon`/`memlat` activos y curvas.
7. Suspensión: `mem_sleep`, `suspend_stats`, `wakeup_sources`; si el sistema alcanza suspend-to-RAM y qué wakelocks lo impiden.
8. Térmica: trip points y políticas por zona, contenido descifrado/real de `thermal-map.conf`, nodos `thermal_message/*` y `xm_power/*`.

---

## 6. Conclusión operativa (sin implementar nada aún)

- **Reutilizable sin reimplementar:** kernel vendor completo (WALT + `walt` governor, `qcom-cpu-lpm`/`qcom-cluster-lpm`/`psci_idle`, `qcom-cpufreq-hw`/EPSS/LMH, KGSL + `msm_adreno_tz`, `gpubw_mon`, `bus_dcvs`/`memlat`/`bwmon`, térmica kernel). Es la vía para “conservar las ventajas ya desarrolladas”.
- **Configurable desde Arch Linux ARM con root** (sin nuevos governors/daemons, sólo escritura en interfaces existentes): gobernador activo, parámetros WALT, `sleep_disabled`, cpusets/cpuctl/uclamp, límites cpufreq, `sched_boost`/input boost, pwrlevels GPU, suspensión y cooling devices.
- **No reutilizable sin Android/reimplementación:** `vendor.power`+`powerhint.xml`, `perf2-hal`+`perf/*.xml`, `miperf2`, `uniperf`, `poweropt`, `mi_thermald`+`thermal-map.conf`, `xm_power`, `SchedBoostService`/`greezer`/`ProcessManager`, Doze y display adaptativo. Son la capa de perfiles y la que explica gran parte del ajuste fino de eficiencia de HyperOS.
- **Siguiente paso natural (cuando haya root):** ejecutar el plan de verificación de §5 en los cinco documentos de detalle y volcar los valores reales de arranque y runtime; con esa información se podrá decidir qué parámetros fijar en el arranque de Arch Linux ARM sin tocar el kernel vendor.
