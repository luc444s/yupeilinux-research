# YUPEI_ANDROID_POWER_DEPENDENCIES — Servicios, HALs, Binder y dependencias reales de Android

**Dispositivo:** Xiaomi Pad 8 `yupei`, HyperOS 4 (fingerprint observado `Xiaomi/yupei_global/yupei:17/CP2A.260605.016/OS4.0.2.0.XPZMIXM:user/release-keys`), kernel 6.6.118, **sin root**.
**Fuentes:** **[OBS]** `service list`, `ps -A`, `dumpsys`, `getprop`, `lshal`, archivos `.rc`, XML de `/vendor/etc`, VINTF, `/proc/modules`, `/proc/interrupts`; **[HYPEROS_POWER_ARCHITECTURE.md]** para inventario previo; **[VENDOR-PUBLIC]** comentarios de cabecera de los XML que citan rutas de código fuente Qualcomm (`vendor/qcom/opensource/power/power.xml`, `vendor/qcom/proprietary/perf-core/...`, `vendor/qcom/proprietary/android-power/...`); **[INF]**; **[?]**.

## 0. Limitación importante sobre análisis estático de binarios

Se intentó con `adb pull` extraer a Termux los ELF y librerías relevantes:
`/vendor/bin/hw/vendor.xiaomi.hardware.uniperf-service`, `/vendor/bin/poweropt-service`, `/vendor/bin/mi_thermald`, `/vendor/lib64/libpower.so`, `/vendor/bin/hw/vendor.xiaomi.hardware.miperf2-service`.
**Todos fallaron con `Permission denied`** (el usuario `shell` no tiene permiso de lectura/stat sobre `/vendor/bin/hw/*` ni `/vendor/lib64` seleccionados; `ls -la` muestra `-?????????`). Por tanto **no se pudieron ejecutar `readelf`, `objdump`, `strings` ni Ghidra sobre los binarios reales**. Lo que sigue se basa en: nombres de servicios/procesos y propietarios (`ps`), `.rc` de init, manifiestos VINTF, XML de configuración legibles, y conocimiento de la estructura pública de los HALs Qualcomm/AOSP (etiquetado como inferencia cuando aplica). Con root, el plan de §6 permitiría el análisis estático real.

---

## 1. Inventario de servicios y procesos observados **[OBS]**

| Servicio / proceso | Binario / .rc | Usuario | Interfaz | Evidencia |
|--------------------|---------------|---------|----------|-----------|
| `android.hardware.power.IPower/default` | `/vendor/bin/hw/android.hardware.power-service`; `android.hardware.power-service.rc` (`class hal`, user `system`, group `system`) | system | AIDL `android.hardware.power` v5 `IPower/default` (VINTF `power.xml`) | service 64, VINTF, rc |
| `vendor.qti.hardware.power.powermodule.IPowerModule/default` | módulo de `vendor.power` (Qualcomm `android-power/power-service`) | system | AIDL `vendor.qti.hardware.power.powermodule` (`IPowerModule/default`) | VINTF `vendor.qti.hardware.power.powermodule.xml` |
| `perf2-hal` (proceso `vendor.qti.hardware.perf2-hal-service`) | `/vendor/bin/hw/vendor.qti.hardware.perf2-hal-service`; rc: `user root`, `group root system readproc oem_2907`, `interface aidl vendor.qti.hardware.perf2` | **root** | AIDL `vendor.qti.hardware.perf2` v? `IPerf/default` | ps 1955, VINTF `vendor.qti.hardware.perf2.xml`, rc |
| `miperf2-hal` | `/vendor/bin/hw/vendor.xiaomi.hardware.miperf2-service`; rc: `user root`, `group system root` | **root** | AIDL Xiaomi (`vendor.xiaomi.hardware.miperf2` presumible) | ps/proc, rc, `/data/vendor/miperf2` |
| `uniperf_halservice` | `/vendor/bin/hw/vendor.xiaomi.hardware.uniperf-service`; rc: `user root`, `group system root`, `capabilities SYS_NICE`, `interface aidl vendor.xiaomi.hardware.uniperf` | **root** | AIDL `vendor.xiaomi.hardware.uniperf` | ps, rc |
| `poweropt-service` | `/vendor/bin/poweropt-service`; rc: `class hal`, `user system`, `group system readproc input` | system | interna (probable AIDL/Binder con `vendor.power`) | ps 1874, rc, `/vendor/etc/pwr/*.xml` |
| `mi_thermald` | `/system/vendor/bin/mi_thermald`; `init.mi_thermald.rc`: arranca en `on charger` y `on boot`, `user root`, `group system`, seclabel `u:r:mi_thermald:s0` | **root** | sockets/propiedades sysfs (`thermal_message`, `xm_power`) | rc, ps (no visible en ps por SELinux/permisos? rc y módulo `mi_thermal_interface`) |
| `android.hardware.thermal-service.qti` | `/vendor/bin/hw/android.hardware.thermal-service.qti` | root | AIDL `android.hardware.thermal` v2 `IThermal/default` | ps 1861, VINTF, rc |
| Sistema Android | `system_server` (PowerManagerService, BatteryStats, DeviceIdle), `SchedBoostService`, `ProcessManager`, `greezer`, `game`, `batterystats`, `batteryproperties`, `displayfeature`, `dpmservice` | system | Binder framework | service list |

- `dumpsys android.hardware.power.IPower/default` devolvió `FAILED_TRANSACTION`; `lshal` no produjo salida útil desde `shell`. `dumpsys power` sí funciona (framework PowerManagerService), `dumpsys thermalservice` funciona (HAL térmica AIDL 3 conectada, `Thermal Status: 0`).
- `perfmgr` no es un proceso de userspace: es un **módulo kernel** (`/sys/module/perfmgr`), probablemente alimentado por `perf2-hal`/`vendor.power` mediante nodos sysfs/ioctl propietarios. Sus parámetros están denegados a `shell` **[OBS]**.
- Propiedades/init: `vendor.change.cgroup={fg,bg,def}` + `vendor.change.cgroup.for.pid=*` en el rc de `perf2-hal` escriben en `/dev/cpuset/*/tasks`, `/dev/cpuctl/*/tasks`, `/dev/blkio/background/tasks` y `/proc/<pid>/timerslack_ns` (50000 ns fg/def, 40000000 ns bg). Esto es una interfaz **property → sysfs** de pleno derecho para cgroups/timer slack, independiente de Binder.

---

## 2. Configuraciones XML y .rc analizadas

### 2.1 `vendor.power` (`powerhint.xml`, 196.885 bytes) **[OBS]**

- Estructura `<HintConfigs><Powerhint><Config Id="0x…" Enable="true" Target="…" Timeout="…" Resources="0xOPCODE, 0xVAL, …"/>`.
- 154 `<Config>`; targets: `sun` (51), `tuna` (60), `sun,tuna` (16), `sun, tuna` (1), `kera` (22). **`yupei` no aparece**; la plataforma es `sun` (`ro.board.platform=sun`), por lo que se aplica el conjunto `sun` (y posiblemente `sun,tuna`). `Target="kera"`/`tuna` son otros SoCs del mismo paquete.
- IDs y comentarios visibles: `0x1203` video encode 30 fps, `0x1206` sustained performance, `0x1207` VR, `0x1301` VR sustained, `0x130A` QVR level cpu1 gpu1 (comentarios: B CPU cluster min ~0.902 GHz/max ~2.092 GHz, L CPU ~0.595/1.286 GHz, P CPU ~0.921/2.112 GHz, GPU min pwrlevel 9 (315 MHz), max pwrlevel 5 (540 MHz), “Min Big CPUs 3 / Min Prime CPUs 1 / Indefinite Duration”).
- `Resources` usa pares **opcode, valor** (p.ej. `0x40800000, 0x386, 0x40804000, 0x82C, 0x40800100, 0x253, 0x40804100, 0x506, ...`). Los opcodes `0x4080xxxx` corresponden al esquema Qualcomm de recursos de PowerHint (por ejemplo `CPUBOOST_MAX_FREQ`, `CPUBOOST_MIN_FREQ`, `GPUBOOST`, `SCHEDBOOST`, `LLCC`, “min CPUs”, etc., con `0x40800000`=clúster/CPU grande, `0x40804000`=prime, `0x40800100`=otro clúster, `0x40804100`=otro; los valores son frecuencias en kHz/hex o niveles). **[INF basada en estructura estándar Qualcomm; no se dispone del mapa de opcodes del binario]**
- Estos `PowerHint` los consume el `IPower` de Qualcomm (`vendor.power`), que los traduce a llamadas al módulo `IPowerModule`/kernel (`msm_performance`, `perfmgr`, `sched_boost`, cpufreq limits, GPU pwrlevel, etc.). Sin el binario no se puede mapear opcode→nodo exacto; el comentario y ejemplo de `0x130A` confirman que los hints incluyen límites de frecuencia CPU por clúster, GPU pwrlevel y número mínimo de CPUs.

### 2.2 `perf2-hal` (`/vendor/etc/perf/*`) **[OBS]**

- `perfboostsconfig.xml` (153 KB, `BoostConfigs/PerfBoost`): comentarios de IDs de boost (app launch boost con `SCHEDBOOST`, `CPUBOOST_MAX_FREQ BIG/PRIME`, `CPUBOOST_MIN_FREQ`, `CPU_LLCC`, etc.) y recursos; `perfboostselection.xml` (14 KB) elige boosts por paquete/actividad; `perfconfigstore.xml` (10 KB), `targetconfig.xml`, `commonresourceconfigs.xml` (36 KB), `targetresourceconfigs.xml` (21 KB), `*sysnodesconfigs.xml` (nodos sysfs asociados a recursos), `thermal-boost.conf`, `thermalbreakboostconfig.xml`, `qape*` (QAPE game engine).
- `perf2-hal` (root) consume estos XML y aplica boosts vía su interfaz AIDL `IPerf/default` y posiblemente `/sys/kernel/msm_performance`/`perfmgr`/`/proc/sys/walt/*`; es el “perf HAL” Qualcomm que el framework y Xiaomi (`miperf2`/`uniperf`) usan.
- El `.rc` ya muestra escritura directa a cpuset/cpuctl/timerslack por propiedades, y define la interfaz AIDL.

### 2.3 `poweropt-service` (`/vendor/etc/pwr/*.xml`) **[OBS]**

- `PowerFeatureConfig.xml`, `GamePowerOptFeature.xml` (15.8 KB), `CameraPowerOptFeature.xml` (4.8 KB), `OffScreenPowerOptFeature.xml` (3.6 KB), `PSMPowerOptFeature.xml` (7.0 KB), `VideoPowerOptFeature.xml`. Definen “componentes” por feature de optimización; `poweropt-service` (system, `readproc input`) aplica reglas de ahorro por escenario. El detalle de componentes está en los XML (legibles en dispositivo; no se volcó su totalidad aquí); su acción concreta sobre nodos sysfs **[?]** sin análisis de binario/traza.

### 2.4 `mi_thermald` y térmica **[OBS]**

- `thermald-devices.conf` (4.188 bytes, legible): dispositivos virtuales de `mi_thermald` con `cooling_name`/`path`/`def_target`/`select_higher`: `gpu` (`cooling_name:gpu`), `battery`, `backlight-clone` (`brightness0-clone`, def 200), `temp_state` (`/sys/class/thermal/thermal_message/temp_state`), `wireless_charge` (`/sys/class/xm_power/charger/charger_thermal/wireless_ctrl_limit`), `mag_wireless_charge`, `thermal_fcc_override` (`wired_chg_curr` def 22000000), `thermal_fcc_override2` (`wired_chg_curr2`), `modem_limit` (`/sys/class/thermal/thermal_message/modem_limit`), etc.
- `thermal-map.conf`: binario/ofuscado (no legible como texto).
- `thermal-engine.conf`: vacío; `init_thermal-engine-v2.rc` comentado. La política efectiva es `mi_thermald` + HAL `android.hardware.thermal` + cooling devices del kernel (`cpufreq-cpu*`, `cpu-cluster*`, `kgsl`, `gpu`, `display-fps`, `panel0-backlight`, `battery`, `cdsp`, `icnss`). `mi_thermald` (root) escribe `thermal_message/*`, posiblemente `scaling_max_freq`/`perfmgr` y `xm_power` (carga).

### 2.5 VINTF (interfaces AIDL declaradas) **[OBS]**

- `power.xml`: `android.hardware.power` v5 `IPower/default`.
- `vendor.qti.hardware.perf2.xml`: `vendor.qti.hardware.perf2` `IPerf/default` (comentario cita `vendor/qcom/proprietary/perf-core/perfservice/binder/vendor.qti.hardware.perf2.xml`).
- `vendor.qti.hardware.power.powermodule.xml`: `vendor.qti.hardware.power.powermodule` `IPowerModule/default` (comentario cita `vendor/qcom/proprietary/android-power/power-service/...`).
- `android.hardware.thermal-service.qti.xml`: `android.hardware.thermal` v2 `IThermal/default`.
- `android.hardware.power-service.rc` no declara `interface aidl` explícito (el servicio se registra por AIDL con nombre `IPower/default`).

---

## 3. Reconstrucción del flujo de control

```text
 [Apps / ActivityManager / WindowManager / SurfaceFlinger / GameManager]
        │  (Binder framework)
        ▼
 PowerManagerService (system_server) ──► android.hardware.power.IPower/default  [vendor.power, system]
        │                                      ├─ powerhint.xml (IDs→recursos opcode/valor)
        │                                      ├─ IPowerModule/default (vendor.qti.hardware.power.powermodule)
        │                                      ├─ ¿sysfs? /dev/cpuctl, /dev/cpuset, /proc/*/timerslack_ns
        │                                      └─ perfmgr / msm_performance / sched_boost / cpufreq limits [INF]
        ├─► SchedBoostService (Xiaomi) ──► ¿perf2 / perfmgr / /proc/sys/walt/sched_boost? [INF/?]
        ├─► ProcessManager / greezer ──► congelación/prioridad de procesos (cgroup freezer, oom, etc.)
        └─► GameManagerService ──► game mode / pwr XML / perf2 boost

 [Perf clients: app launch, framework, Xiaomi services]
        │
        ▼  AIDL vendor.qti.hardware.perf2.IPerf/default  [perf2-hal, root]
        ├─ perfboostsconfig.xml / perfboostselection.xml (CPUBOOST_*, SCHEDBOOST, GPU, LLCC...)
        ├─ escribe /sys/kernel/msm_performance/parameters/*, /sys/module/perfmgr/* (¿?), /proc/sys/walt/* [INF]
        └─ propiedades vendor.change.cgroup (fg/bg/def) → cpuset/cpuctl/timerslack (rc observado)

 [Xiaomi propietario]
   miperf2-hal (root) ──► ¿IPerf / perfmgr / nodos sysfs propietarios? [?]
   uniperf_halservice (root, SYS_NICE) ──► uniperf (políticas Xiaomi por escenario/app) [?]
   poweropt-service (system) ──► PowerFeatureConfig/Game/Camera/OffScreen/PSM/Video XML → nodos sysfs/ HAL [?]
   mi_thermald (root) ──► thermal_message/*, xm_power/charger/*, cooling devices, ¿scaling_max_freq? [INF/OBS parcial]
        │
        ▼
 [Kernel] perfmgr / msm_performance / WALT sysctls / qcom-cpufreq-hw (EPSS) / qcom-cpu-lpm / KGSL+devfreq / bus_dcvs
```

---

## 4. Respuestas directas

### 4.1 ¿Funcionan los governors sin Android?

**Sí, a nivel kernel.** `walt` (gobernador cpufreq), `qcom-cpu-lpm`/`qcom-cluster-lpm` (cpuidle), `qcom-cpufreq-hw`, `msm_adreno_tz`, `gpubw_mon`, `bus_dcvs`/`memlat`/`bwmon` residen en el kernel y se inicializan en boot; siguen funcionando sin `system_server`, sin `vendor.power` y sin Binder. Sin Android:
- WALT usa los defaults de `walt_config.c` y no recibe `sched_boost`/`sched_upmigrate`/pipeline/input boost dinámicos (salvo que un script los escriba).
- `qcom-cpu-lpm` mantiene `sleep_disabled=true` por defecto (todo WFI/estado somero) salvo que algo ponga `0` en su sysfs; `prediction_disabled` y el resto siguen.
- `qcom-cpufreq-hw` aplica los límites que haya en `scaling_min/max_freq`; los caps que ponía `perfmgr`/HAL desaparecen (el máximo efectivo sería el de `cpuinfo` si nada los cambia), y el LMH térmico de hardware sigue activo.
- `msm_adreno_tz` sigue muestreando y llamando a TZ (no depende de Android); `bus_dcvs`/memlat/bwmon siguen votando por sus propios clientes kernel.
- `qcom-cpu-lpm` y los governors no dependen de `/dev/binder`, pero **sí** de firmware/servicios seguros (PSCI, EPSS, TZ/QSEE) y de DT/OPP/EM.

### 4.2 ¿Qué funcionalidades perderíamos al eliminar el framework?

1. **PowerHints por escenario** (`powerhint.xml` vía `vendor.power`): ajustes finos de frecuencia/GPU/CPU mínimos para vídeo, VR, cámara, juegos, lanzamiento de apps.
2. **Boosts y perfiles dinámicos Qualcomm** (`perf2-hal` + `perfboostsconfig.xml` + `msm_performance`/`perfmgr`): app launch boost, `SCHEDBOOST`, `CPUBOOST_MAX/MIN`, GPU/LLCC boost, game mode.
3. **Optimizaciones Xiaomi** (`poweropt-service` con features Game/Camera/Video/OffScreen/PSM; `miperf2`; `uniperf`; `SchedBoostService`; `ProcessManager`/`greezer`; cgroup/timerslack fg/bg ya vía propiedades).
4. **Gestión térmica de plataforma** (`mi_thermald`, `thermal-map.conf`, `thermald-devices.conf`, HAL térmica): perfiles adaptativos, reducción FPS por nivel térmico, control de carga/backlight; aunque el kernel conserva cooling devices y trip points, se pierde la política Xiaomi que los mueve.
5. **Doze/DeviceIdle/App Standby/AutoSuspend** de Android: los ciclos de suspensión y el apagado de pantalla se gestionan desde PowerManager (`dumpsys deviceidle`, `mDozeAfterScreenOff`); en Arch Linux se sustituiría por systemd/logind + suspend del kernel, no por el framework.
6. **Selección de modo de pantalla/refresh y brillo automático** (DisplayManager/SurfaceFlinger, `displayfeature`, `dpmservice`, `display.smomoservice`): se pierde la política de FPS y brillo ligada a térmica/app.
7. **Tuning de WALT/cpuidle** que hacen los servicios/HAL en arranque y runtime (`/proc/sys/walt/*`, `qcom_lpm` sysfs, `sched_boost`, `input_boost`).
8. **Gestión de carga/batería Xiaomi** (`xm_power`, `mca_*`, `mi_charge`, batteryantiaging): carga, límites de corriente/temperatura, `wired_chg_curr`.
9. **Cgroup/timer-slop de perf2 vía propiedades** y clasificación de procesos de foreground/background de ActivityManager (sin AMS, los cgroups Android estándar no se pueblan solos; habría que hacerlo con systemd/udev/daemon propio si se quiere reproducir).

### 4.3 ¿Qué servicios dependen realmente de Binder?

- **Dependen de Binder (AIDL/HIDL):** `android.hardware.power` (`IPower`, `IPowerModule`), `vendor.qti.hardware.perf2` (`IPerf`), `vendor.xiaomi.hardware.uniperf`, presuntamente `miperf2` y `poweropt-service` (interfaces AIDL/Binder con framework u otros HAL), `SchedBoostService`, `ProcessManager`, `greezer`, `GameManagerService`, `batteryproperties`, `batterystats`, `displayfeature`, `dpmservice`, `display.smomoservice`. `android.hardware.thermal` (`IThermal`) es AIDL/Binder para clientes framework, aunque `mi_thermald` en sí (proceso nativo root) comunica con la HAL/thermal_message por sysfs/sockets, no necesariamente Binder.
- **No dependen de Binder para funcionar:** `mi_thermald` (daemon nativo root que lee sysfs termal y escribe nodos; puede usar sockets/HAL), `perfmgr` (módulo kernel), lógica kernel de WALT/cpuidle/cpufreq/devfreq; las transiciones `vendor.change.cgroup` de `perf2-hal.rc` son property triggers de init (no Binder).
- **Matiz:** aunque el binario de `perf2-hal` registre una interfaz Binder/AIDL, su efecto sobre el kernel se ejecuta en el propio proceso root; si nadie invoca la interfaz, no aplica boosts. Un userspace Linux no puede llamar a `IPerf` sin implementar el cliente Binder/AIDL o sin conocer los nodos que escribe. Con root se puede hacer `strace`/`binder` trace para ver qué nodos toca y replicarlo sin Binder.

### 4.4 ¿Qué políticas son autónomas dentro del kernel?

- En EPSS/OSM: aplicación de la OPP y voltaje por hardware (autónomo, aunque el índice lo vote el kernel/gobernador), LMH/throttle hardware y notificación.
- `qcom-cpu-lpm` + `qcom-cluster-lpm`: predicción y selección de idle/suspend de CPU, con defaults propios (`sleep_disabled=true` inicial, predicción activada por defecto salvo `prediction_disabled`); coordinación de clúster vía genpd notifiers.
- WALT: contabilidad, predicción, selección de CPU, migración por energía, boosts `sched_boost` internos, histéresis; aunque sus parámetros pueden ser modificados por userspace, la lógica es kernel.
- Gobiernos devfreq/bus: `msm_adreno_tz` (muestreo y atajo burst; decisión final en TZ firmware), `gpubw_mon` (votos de bus), `bus_dcvs`/`memlat`/`bwmon` (agregación/votos; parte en CPUCp firmware).
- Térmica kernel: trip points/cooling devices (cpufreq cooling, devfreq cooling, cpu-hotplug/pause, battery/BCL); la **selección de política** suele venir de userspace (`mi_thermald`) o de la configuración DT.
- Firmware (no kernel): PSCI/EL3 (idle real), TZ/QSEE (GPU pwrlevel), CPUCp/RPMh (bus/DDR final, dynpf/c1dcvs), CPR/EPSS (voltaje).

### 4.5 ¿Qué parámetros configura Android durante el arranque?

Evidencia directa en el dispositivo (sin root): `.rc` de init (`vendor.power`, `poweropt`, `perf2-hal` con triggers de propiedad, `mi_thermald`, `uniperf`, `miperf2`), carga de XML (`powerhint.xml`, `perf/*.xml`, `pwr/*.xml`, `thermald-devices.conf`, `thermallevel_to_fps.xml`), montaje de cgroups (`/dev/cpuset`, `/dev/cpuctl`, `/dev/blkio`, `/dev/memcg`), creación de nodos/cpusets observados (`top-app`, `foreground`, `background` 0-1,5-6, `system-background` 0-1,5-6, `l-background` 0-1, `misf` 4-7, etc.), y valores de governor `walt`/`qcom-cpu-lpm` probablemente escritos por init/HAL aunque no legibles **[INF]**.
Con root habría que leer `/vendor/etc/init/*.rc` completos (no solo los accesibles), `dmesg`, `logcat` de init, y los `on boot` scripts para listar exactamente qué sysctl/sysfs se escriben en arranque (p.ej. `sched_upmigrate=…`, `sched_ravg_window_nr_ticks=…`, `sleep_disabled=0`, `sched_pipeline_cpus=…`, `input_boost_freq=…`, cpuset/cpuctl).

### 4.6 ¿Qué parámetros modifica Android dinámicamente durante el uso?

Por los nombres de nodos/interfaces y el diseño de los servicios: `sched_boost`, `input_boost_freq/ms`, `sched_user_hint`, `sched_pipeline*`, `sched_upmigrate/downmigrate`, `sched_coloc_*`, `sys_miui_power_enhance`, `uclamp` de cgroups, `cpu.shares`, `scaling_max_freq`/`scaling_min_freq` (cpufreq), `msm_performance/parameters/{cpu_max_freq,cpu_min_freq,inst}`, `kgsl` `min_pwrlevel`/`max_pwrlevel`/`force_clk_on`, cooling states (`kgsl`, `gpu`, `display-fps`, `cpufreq-cpu*`, `panel0-backlight`), `thermal_message/*`, nodos `xm_power/*`, propiedades `vendor.change.cgroup.*`, y decisiones de suspensión (PowerManager). **[INF fuerte a partir de configs/nombres; la verificación exacta requiere traza con root]**.

### 4.7 ¿Podemos reutilizar los drivers y governors sin reimplementarlos?

- **Sí para el kernel:** `qcom-cpufreq-hw`, `qcom-cpu-lpm`, `qcom-cluster-lpm`, WALT (`walt`/`walt_cfs`/`pipeline`/`smart_freq`/`core_ctl`/`input-boost`), `governor_msm_adreno_tz`, `governor_gpubw_mon`, `dcvs.c`/`memlat.c`/`bwmon.c`, `cpuidle-psci` son código GPL en el árbol Xiaomi/Qualcomm y pueden compilarse en un kernel 6.6 (vendor o LTS con parches). Ya están presentes y funcionando en el dispositivo.
- **Condiciones:** firmware/DT (EPSS, PSCI, TZ/QSEE para GPU, CPUCp/SCMI, OPP/EM, interconnects, idle-states) y los módulos vendor correspondientes; para Arch Linux ARM sobre el mismo dispositivo lo más realista es **arrancar el kernel vendor de Xiaomi** (o un kernel basado en él) con un userspace Linux, no reemplazar los gobernadores.
- **No se reutilizan sin más:** los binarios/servicios Android (`vendor.power`, `perf2-hal`, `mi_thermald`, `poweropt`, `miperf2`, `uniperf`) dependen de Binder, propiedades, XML y framework; sin ellos se pierde la capa de perfiles. Los clientes AIDL/Binder tendrían que sustituirse por scripts/daemon propio que escriban los mismos nodos sysfs (identificados con root/strace). `msm_adreno_tz` sí se reutiliza si TZ/QSEE sigue disponible; no es portable a mainline sin TZ.

---

## 5. Verificación con root (plan de análisis estático y dinámico)

1. **Extraer binarios/librerías** (`/vendor/bin/hw/*power*`, `perf2`, `miperf2`, `uniperf`, `/vendor/bin/poweropt-service`, `/vendor/bin/mi_thermald`, `/vendor/lib64/libpower*.so`, `libperf*.so`, `libq-perflog.so`, `libmemperfd.so`): `readelf -d -s -S`, `strings -a`, `objdump -d`, Ghidra; buscar cadenas `/sys/`, `/proc/`, `/dev/`, `walt`, `perfmgr`, `msm_performance`, `sched_`, `cpufreq`, `kgsl`, `thermal`, `xm_power`, nombres de propiedades y de servicios AIDL; símbolos importados (`__android_log_print`, `AServiceManager_addService`, `Binder`, `property_set`, `open/write`).
2. **Trazar syscalls** (`strace -f -e trace=openat,write,ioctl` sobre los procesos root) durante: arranque, desbloqueo, lanzamiento de app, juego, vídeo, cámara, pantalla apagada, carga; correlacionar con `ftrace` de `waltgov_next_freq`, `sched_load_to_gov`, `dcvsh_freq`, `cpu_frequency`, `devfreq`, `kgsl`.
3. **Leer `/vendor/etc/init/*.rc` completos** (incluidos `hw/` y `odm/`) y `dmesg`/`logcat -b all` de arranque: reconstruir todos los `write /sys/...`, `write /proc/sys/...`, `setprop`, `chown/chmod` de nodos energéticos.
4. **Inspeccionar `perfmgr`** (`/sys/module/perfmgr/parameters`, debugfs), `msm_performance`, `qcom_lpm` sysfs, `/proc/sys/walt/*` valores reales.
5. **AIDL:** obtener las interfaces (`dumpsys`, `service list`, `lshal --init-vintf`, `adb shell cmd -l`), generar clientes con `aidl` a partir de los `.aidl` públicos de Qualcomm (`vendor/qcom/opensource/power`, `perf-core`) y probar llamadas a `IPower`/`IPerf`/`IPowerModule` desde Linux/Android para observar efectos.

---

## 6. Conclusión

La pila energética de `yupei` tiene dos capas bien diferenciadas: (a) **kernel + firmware** (WALT, cpuidle LPM, EPSS, KGSL/TZ, DCVS/bus, térmica kernel), autónoma y reutilizable; (b) **userspace Android/Xiaomi** (PowerManager, `vendor.power`+`powerhint.xml`, `perf2-hal`+`perf/*.xml`, `miperf2`, `uniperf`, `poweropt`, `mi_thermald`, `SchedBoostService`, `greezer`, etc.), que es la que aporta los perfiles dinámicos y el ajuste fino, y la que se pierde al eliminar el framework. El análisis estático de los binarios está bloqueado sin root (`Permission denied` en `/vendor/bin/hw` y librerías), pero la configuración legible y los `.rc`/VINTF ya permiten reconstruir el mapa de servicios, interfaces y buena parte de los nodos que tocan.
