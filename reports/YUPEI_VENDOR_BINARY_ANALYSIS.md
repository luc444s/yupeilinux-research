# YUPEI_VENDOR_BINARY_ANALYSIS — Análisis offline de la ROM Global OS4.0.2.0.XPZMIXM

**Dispositivo:** Xiaomi Pad 8 `yupei` (SM8735P / `sun` / board `tunap` / GPU Adreno 825).
**Trabajo:** exclusivamente offline y en modo lectura sobre la ROM oficial descargada. No se flasheó, desbloqueó ni modificó la tablet. El dispositivo solo se usó antes para observaciones runtime (`HYPEROS_POWER_ARCHITECTURE.md`, informes `YUPEI_*`).  
**Etiquetas:** **[ROM]** = evidencia directa del paquete/particiones extraídas; **[ELF]** = análisis estático (`readelf`, `strings`, `objdump`/`nm`, sin ejecutar); **[XML]** = configuración leída; **[INF]** = inferencia; **[?]** = pendiente de runtime/root.

---

## 1. Localización, procedencia y verificación de la ROM

### 1.1 Paquete descargado **[ROM]**

| Campo | Valor |
|-------|-------|
| Versión | `OS4.0.2.0.XPZMIXM` (HyperOS 4, Android 17, Global Stable) |
| Fecha de build | 2026-11-18/19 (archivos internos del 18-11-2026; fingerprint de build `...CP2A.260605.016/OS4.0.2.0.XPZMIXM:user/release-keys`) |
| Fastboot ROM | `yupei_global_images_OS4.0.2.0.XPZMIXM_20261119.0000.00_17.0_global_29d49dac5e.tgz` |
| URL usada | `https://bn.d.miui.com/OS4.0.2.0.XPZMIXM/yupei_global_images_OS4.0.2.0.XPZMIXM_20261119.0000.00_17.0_global_29d49dac5e.tgz` (mirror oficial `cdnorg.d.miui.com` con el mismo objeto; `bigota`/`hugeota` devolvieron 403 a HEAD) |
| Tamaño | **10.741.789.865 bytes** |
| MD5 calculado | **`29d49dac5eb3c6cf5d75556167318712`** — coincide con el prefijo `29d49dac5e` del nombre oficial y con la ficha de MiFirm |
| Recovery ROM (referencia, no descargada) | `yupei_global-ota_full-OS4.0.2.0.XPZMIXM-user-17.0-0181c8ee9f.zip`, 8.828.365.652 bytes, MD5 `0181c8ee9fecf67a3460f1ee43838099` |
| Verificación extra | `tar -tzf` completo (108 entradas), `crclist.txt` presente (41 particiones con CRC), `flash_all.sh` con comprobación `getvar product = yupei` y anti-rollback |

**Limitación de autenticidad:** no se verificó la firma criptográfica de Xiaomi de la ROM (requiere claves públicas de Xiaomi/hash publicado); sí se verificó MD5 contra el nombre y la ficha pública, tamaño exacto, estructura interna y coherencia de fingerprint/versión. La descarga proviene de los CDN oficiales `miui.com`.

### 1.2 Estructura del paquete **[ROM]**

- `yupei_global_images_OS4.0.2.0.XPZMIXM_17.0/images/` contiene: `super.img` (10.136.776.704 bytes, **Android sparse v1.0**, 3.407.872 bloques de 4096), `boot.img` (100.663.296), `init_boot.img` (8.388.608), `vendor_boot.img` (100.663.296), `dtbo.img` (18.874.368), `vbmeta*.img`, firmware de arranque (`xbl*`, `abl.elf`, `tz.mbn`, `aop*`, `hypvm*`, `uefi*`, `cpucp.elf`, `cpucp_dtbs.elf`, `NON-HLOS.bin`, `dspso.bin`, etc.), `rawprogram*.xml`, `patch*.xml`, `crclist.txt`, `sparsecrclist.txt`.
- `super.img` se convirtió con `simg2img` a raw (13,95 GB) y se desempaquetó con `lpunpack` en `~/yupeilinux/rom/super_parts/`:
  `mi_ext_a.img` 983.662.592 B, `mi_product_a.img` 348.160 B, `odm_a.img` 1.163.341.824 B, `product_a.img` 5.649.481.728 B, `system_a.img` 751.783.936 B, `system_dlkm_a.img` 15.294.464 B, `system_ext_a.img` 758.218.752 B, `vendor_a.img` 1.677.664.256 B, `vendor_dlkm_a.img` 57.978.880 B; particiones `_b` vacías (dispositivo A/B con super dinámico, slot activo `_a`).
- Todas las imágenes de partición son **EROFS** (LZ4_0PADDING). Se extrajeron con `fsck.erofs` compilado desde `erofs-utils` (v1.9.4) en Termux a `~/yupeilinux/rom/fs/{vendor_a,odm,vendor_dlkm,system,system_ext,system_dlkm,product}`. El `extract.erofs` precompilado de terceros se colgaba en Termux; se descartó.
- Ramdisk de `vendor_boot.img`: cabecera `VNDRBOOT` v4, `vendor_ramdisk_size=37.805.849`, comprimido LZ4 legacy → CPIO de 89.268.992 B extraído en `~/yupeilinux/rom/ramdisk/` (`lib/modules/*.ko`, `first_stage_ramdisk/fstab.qcom`). Contiene **455 módulos .ko**.
- `dtbo.img`: tabla DTBO v1 (`0xd7b7ab1e`), 1 entrada de 637.266 B → `dtbo_0_0.dtb` (overlay de placa **"Qualcomm Technologies, Inc. Yupei based on SM8735"**, compatible `qcom,tuna-mtp`, `qcom,tunap-mtp`).
- `vendor_boot.img` contiene **3 DTB base** embebidos: `dtb0` Tuna SoC (`qcom,tuna`, msm-id 0x28f), `dtb1` Tuna 7 (`0x2a9`), `dtb2` **TunaP SoC** (`qcom,tunap`, msm-id `0x2b6`, `model = "Qualcomm Technologies, Inc. TunaP SoC"`). Yupei (SM8735) usa `tunap` + overlay `dtbo`.

### 1.3 Hallazgo crítico de versiones (kernel vs módulos)

- El kernel dentro de `boot.img` es **`6.6.118-android15-8-g0908354dac1b-ab16143355-4k`** (coincide exactamente con el observado en runtime en la tablet).
- **Todos los `.ko`** examinados en `vendor_boot` ramdisk y `vendor_dlkm` (`sched-walt.ko`, `perfmgr.ko`, `qcom_lpm.ko`, `qcom-cpufreq-hw.ko`, `msm_performance.ko`, `msm_kgsl.ko`, ...) llevan `vermagic=6.6.57-android15-8-gac38060c57b2-4k SMP preempt mod_unload modversions aarch64` — **6.6.57**, que coincide con la base del árbol público `yupei-w-oss` (6.6.57).
- El kernel runtime del dispositivo tiene `CONFIG_MODVERSIONS=y`, `CONFIG_MODULE_SIG=y` (no `SIG_FORCE`), `# CONFIG_MODULE_FORCE_LOAD is not set`. Con esos flags un módulo con vermagic 6.6.57 no debería cargar en un kernel 6.6.118 (`vermagic` es comparación de cadena estricta), y sin embargo el dispositivo muestra `/sys/module/sched_walt`, `qcom_lpm`, `perfmgr` cargados. **[?]** Explicaciones posibles: (a) los módulos reales cargados en la tablet son otros (OTA parcial / partición vendor_dlkm distinta de la del paquete fastboot); (b) el kernel 6.6.118 de Xiaomi relaja la comprobación de vermagic mediante parche no público; (c) error de empaquetado de Xiaomi en este fastboot. **Verificación con root:** `cat /sys/module/sched_walt/srcversion` (no existe), `cat /proc/version`, `modinfo` no está; mejor `strings /vendor_dlkm/lib/modules/sched-walt.ko | grep vermagic` desde root y `dmesg | grep -i vermagic`. Hasta entonces, el análisis de módulos se hace sobre los `.ko` de esta ROM (6.6.57) y el código público `yupei-w-oss` (6.6.57) es la referencia más fiel.

---

## 2. Inventario y análisis ELF de los servicios objetivo

Copias en `~/yupeilinux/analysis/bins/`; `readelf -h -d -s` y `strings -a -n 5` en `~/yupeilinux/analysis/elf/`. Todos son **ELF64 AArch64**, PIE/DSO, enlazados con `/system/bin/linker64` de Android (bionic), **stripped excepto `.dynsym`** (sin nombres de funciones estáticas). `readelf -s` sí expone símbolos dinámicos/exportados (C++ mangled, AIDL, JNI); el desensamblado se hizo/verificó con `objdump -d` sobre direcciones de símbolos clave. **Ghidra no está instalado en Termux** (requiere JVM/headless); no se ejecutó. Los binarios quedan preparados para importarlos en Ghidra en un PC.

| Binario | Tamaño | Tipo | NEEDED principales | Símbolos AIDL/servicio |
|---------|-------:|------|--------------------|------------------------|
| `bin/hw/android.hardware.power-service` | 102.776 | PIE | `libxml2`, `libbinder_ndk`, `android.hardware.power-V5-ndk`, `liblog`, `libcutils`, `libbase`, `libutils`, `libfmq` | `aidl::android::hardware::power::BnPower`, `BnPowerHintSession` (111 FUNC dinámicos) |
| `bin/hw/vendor.qti.hardware.perf2-hal-service` | 153.048 | PIE | `vendor.qti.hardware.perf2-V1-ndk`, `libqti-perfd`, `libqti-perfd-client`, `libperfconfig`, `libq-perflog`, `android.hardware.thermal-V1-ndk`, `libqti-scenariod`, `libqti-s3tf`, `libbinder_ndk` | `BnPerf`, `PerflocksDBridge`, `PerfConfigDataStore`, `TargetConfig`, `perf_lock_acq`, `perf_get_prop_extn` (152 FUNC) |
| `bin/hw/vendor.xiaomi.hardware.miperf2-service` | 86.624 | PIE | `vendor.xiaomi.hardware.miperf2-V1-ndk`, `libqti-perfd-client`, `libsqlite`, `libtinyxml2`, `libcrypto`, `libssl`, `libbinder`, `libbinder_ndk`, `framework-permission-aidl-cpp` | `BnMiPerf` (121 FUNC) |
| `bin/hw/vendor.xiaomi.hardware.uniperf-service` | 52.848 | PIE | `vendor.xiaomi.hardware.uniperf-V1-ndk`, `libuniperf_{controller,config,utils,log}`, `libjsoncpp`, `libbinder_ndk` | `BnUniperf`, `PlatformInterface::{Perflockacq,Perflockrel,Perfhint,Perfgetprop,Perfgetfeedbackextn}`, `UniPerfHintMapsConfig` (90 FUNC) |
| `bin/poweropt-service` | 52.488 | PIE | `libpowercore`, `libpowercallback`, `vendor.qti.hardware.perf2-V1-ndk`, `vendor.qti.hardware.power.powermodule-V1-ndk`, `libtinyxml2`, `libbinder`, `libbinder_ndk`, `libhardware_legacy` | `PowerCore::PwrMain/trigger/sendEvent/hintFilter`, `BnPowerModule`, `BnPerfCallback` (68 FUNC) |
| `bin/mi_thermald` | 876.656 | PIE | `libcrypto`, `libssl`, `liblog`, `libcutils`, `libc++` | sin AIDL (daemon nativo; `getopt`); 111 FUNC dinámicos |

**Librerías clave (vendor/lib64):**

| Librería | Tamaño | Papel **[ELF/XML/INF]** |
|----------|-------:|-------------------------|
| `libpower.so` | ~0.5 MB (sin NEEDED relevantes) | HAL `vendor.power` Qualcomm capa superior: `PowerCore`, parser/entrega de hints |
| `libpowercore.so` | ~? | `PowerCore`, `PowerOptFeature`, `PowerOptXMLParser`; lee `/vendor/etc/pwr/PowerFeatureConfig.xml`, propiedad `vendor.poweropt.debug` |
| `libpowercallback.so` | — | callback hacia `vendor.qti.hardware.perf2` y `powermodule` |
| `libperfconfig.so` | — | lee `/vendor/etc/perf/{targetconfig,perfconfigstore,qapeconfigstore}.xml`, `/sys/devices/soc0/{soc_id,id}`, `cpu_capacity`, `topology/cluster_id`, `cpufreq/policy%d/related_cpus`, `/proc/meminfo`, DSI modes |
| `libqti-perfd.so` | grande (758 FUNC) | **núcleo real de PowerHints/PerfLocks**: parsea `powerhint.xml`, `commonresourceconfigs.xml`, `targetresourceconfigs.xml`, mapea opcode→nodo sysfs y escribe valores; usa `/proc/sys/walt/*`, `/sys/kernel/msm_performance`, `/sys/.../core_ctl`, kgsl, cpuset, memcg, `/dev/socket/msm_irqbalance`, `/proc/perflock_records`, etc. |
| `libqti-perfd-client.so` | — | cliente AIDL `vendor.qti.hardware.perf2` para procesos cliente |
| `libuniperf_controller.so` | — | `libuniperf` hacia `/dev/xr_fbt`, `/dev/xr_perf_actuator` (Xiaomi/XR perf actuator), `plat_common` params `sched_relaxed`, `sched_sync` (si existen), y fallback a clientes MTK/Flinger; prop `ro.mi.os.soc.vendor`, `ro.vendor.qos.v1.enable` |
| `libuniperf_config.so` | — | detecta plataforma (`/sys/devices/soc0/soc_id`, `ro.product.device`, `/proc/cpuinfo`) y tablas de frecuencias GPU/CPU/DDR (`/sys/devices/system/cpu/bus_dcvs/DDR/available_frequencies`, `gpu_working_opp_table`, `soc:qcom,cpu0-llcc-ddr-lat/available_frequencies`) |
| `libmemperfd.so` | — | muestreo de memoria/energía: `/proc/stat`, `/proc/uptime`, `backlight`, kgsl, `cpu/possible`, `/sys/power/suspend_stats/`; propiedades `persist.vendor.data.qms.*` |
| `liblmthermallistner.so` | — | conecta a `/dev/socket/qlm_service` (LMH/QMI thermal listener) |
| `vendor.xiaomi.hardware.miperf2-V1-ndk.so`, `uniperf-V1-ndk.so`, `vendor.qti.hardware.perf2-V1-ndk.so` | — | stubs Binder/AIDL `BnMiPerf`, `BnUniperf`, `BnPerf`/`IPerfCallback` |

---

## 3. Análisis por servicio (estático)

### 3.1 `vendor.power` (`android.hardware.power-service`, IPower V5)

- **Símbolos:** `BnPower` y `BnPowerHintSession` (AIDL V5: `PowerHint`, `setMode`, `isModeSupported`, `createHintSession`, etc.). La lógica de aplicación de hints no está en el ejecutable (solo 111 FUNC, casi todo AIDL glue): depende de `libpower*`/`libqti-perfd`.
- **Strings/props:** `ro.arch`, `vendor.perf.expensive_rendering`; no hay rutas `/sys` ni `/proc` directas en el ejecutable. **[INF]** Delega en `vendor.qti.hardware.power.powermodule` (AIDL `IPowerModule`) y en `perf2`/`perfmgr`.
- **`libpowercore.so`:** símbolos `PowerCore::PwrMain`, `trigger`, `sendEvent`, `hintFilter`, `PowerOptFeature::sendEvents`, `PowerOptXMLParser` (tinyxml2), ruta `/vendor/etc/pwr/PowerFeatureConfig.xml`, `vendor.poweropt.debug`. Cadena de log `"Power hint received %d %x"`, `"hintID:%d, appName:%s"`. **[INF]** `PowerCore` recibe hints del framework/IPower, los filtra y dispara features de `poweropt` (`Game`, `Camera`, `Video`, `OffScreen`, `PSM`).
- **PowerHints:** `powerhint.xml` en `/vendor/etc` es consumido por `libqti-perfd.so` (no por el ejecutable de `vendor.power`): strings `powerhint.xml`, `HintConfigs`, `IgnoreHints`, `hintID`. Ver `YUPEI_POWER_OPCODE_MAP.md`.

### 3.2 `perf2-hal` (`vendor.qti.hardware.perf2-hal-service`, IPerf/default)

- **Símbolos:** `BnPerf`, `PerflocksDBridge` (`Init`, `SubmitPerflocksDRequest`, `SubmitSyncRequest`, `GetQapeProperty`), `PerfConfigDataStore` (`ConfigStoreInit`, `GetProperty`), `TargetConfig::InitializeTargetConfig`, `PerfThreadPool`; exporta `perf_lock_acq` / `perf_get_prop_extn`, importa `android.hardware.thermal.IThermal::fromBinder`.
- **Props:** `vendor.qape.enable.s3tf`, `ro.vendor.perf.qape.max_boost_count`, `ro.vendor.perf.qape.boost_duration`, `ro.vendor.perf.qape.max_pipeline_number`, `vendor.disable.perf.hal`, `vendor.qti.hardware.perf2-service`, `ro.arch`.
- **Rutas sysfs/procfs observadas en sus strings:** `/sys/class/kgsl/kgsl-3d0/devfreq/cur_freq`, `/sys/class/kgsl/kgsl-3d0/devfreq/max_freq`, `/sys/class/kgsl/kgsl-3d0/gpubusy`, `/sys/class/power_supply/battery/current_now`, `/sys/devices/system/cpu/cpu%d/cpu_capacity`, `/sys/devices/system/cpu/cpu%d/cpufreq/scaling_cur_freq`, `/sys/devices/system/cpu/cpufreq/policy%d/scaling_available_frequencies`, `/sys/devices/system/cpu/possible`, `/sys/kernel/debug/clk/gpucc_gfx3d_clk/{clk_rate,rate}`, `/vendor/etc/perf/qapegameconfig.txt`, `/vendor/lib64/libqape_oem_ext.so`.
- **Lógica:** `PerflocksDBridge` construye `mpctl_msg_t` y llama a `libqti-perfd` (`SubmitPerflocksDRequest` → `perf_lock_acq`), que aplica los boosts de `perfboostsconfig.xml`/selección a los nodos mapeados en `commonresourceconfigs.xml`/`targetresourceconfigs.xml`. Usa también HAL térmica AIDL (lee temperatura para `thermal-boost`/`thermalbreak`). El `.rc` añade las escrituras directas a cpuset/cpuctl/blkio y `timerslack_ns` por propiedades `vendor.change.cgroup.*`.

### 3.3 `miperf2-hal` (`vendor.xiaomi.hardware.miperf2-service`)

- **Símbolos:** `BnMiPerf` (AIDL Xiaomi V1); NEEDED `libqti-perfd-client` (cliente `IPerf`), `libsqlite`, `libtinyxml2`, crypto/ssl.
- **Rutas/props:** `/data/vendor/miperf/{miperf_activity_cfg.xml,miperf_decrypt.txt,miperflock_activity_cfg.xml}`, `/vendor/etc/thermal-map.conf`; `miperf_decrypt.txt file is removed!`, `thermal-class0.conf`, `thermal-per-class0.conf`, `thermal-per-video.conf`, `thermal-video.conf`, `thermalopenssl.h`, `ro.vendor.extension_library`.
- **[INF]** Lee configuraciones cifradas (`thermal-map.conf`/`miperf_decrypt.txt` en `/data/vendor/miperf`), mapea apps/actividades a boosts (`miperf_*_cfg.xml`) y llama a `libqti-perfd-client` (`perf_hint`/`perf_lock` AIDL `IPerf`) para aplicarlos; también consulta thermal-map. No escribe sysfs directamente (cadena observada: sin `/sys` ni `/proc`).

### 3.4 `uniperf_halservice` (`vendor.xiaomi.hardware.uniperf-service`)

- **Símbolos:** `BnUniperf`; `PlatformInterface::{Perflockacq,Perflockrel,Perfhint,Perfgetprop,Perfgetfeedbackextn}`; `UniPerfHintMapsConfig::{Init,ConvertToPlatformHint}`. NEEDED `libuniperf_controller`, `libuniperf_config`, `libuniperf_utils`, `libuniperf_log`, `libjsoncpp`.
- **Rutas/props:** `libuniperf_controller` referencia `/dev/xr_fbt`, `/dev/xr_perf_actuator`, `/sys/module/plat_common/parameters/sched_relaxed`, `.../sched_sync`, `ro.mi.os.soc.vendor`, `ro.vendor.qos.v1.enable`; `libuniperf_config` lee `/proc/cpuinfo`, `/proc/gpufreqv2/gpu_working_opp_table`, `bus_dcvs/DDR/available_frequencies`, `soc:qcom,cpu0-llcc-ddr-lat/available_frequencies`, `soc_id`, `ro.hardware`, `ro.product.device`, `vendor.gpu.available_frequencies`.
- **Config:** `/odm/etc/UniperfHintMapsConfig.xml` traduce `hintid`/`hinttype` Xiaomi a plataformas `qcom`/`xring`/`mtk`; para `qcom` el hint `0x00001081` con `hinttype` se envía a `IPerf` (`perf_hint` de Qualcomm). **[INF]** Uniperf es una capa de abstracción Xiaomi que convierte sus propios hints (tipo 1 launch, 3 juego, 10, 103…) en `perf_hint`/`perf_lock` de Qualcomm o en `/dev/xr_*` cuando existe el actuador Xiaomi; en `yupei` (QCOM) acaba en `perf2-hal`/`libqti-perfd`.

### 3.5 `poweropt-service`

- **Símbolos:** `PowerCore::PwrMain`, `sendEvent`, `trigger`, `hintFilter`; registra `BnPowerModule` y `BnPerfCallback` (AIDL Qualcomm). NEEDED `libpowercore`, `libbinder`, `libbinder_ndk`, `libhardware_legacy`, `libtinyxml2`, `vendor.qti.hardware.perf2-V1-ndk`, `vendor.qti.hardware.power.powermodule-V1-ndk`.
- **Config:** `/vendor/etc/pwr/PowerFeatureConfig.xml` y un XML por feature (`GamePowerOptFeature.xml`, `CameraPowerOptFeature.xml`, `VideoPowerOptFeature.xml`, `OffScreenPowerOptFeature.xml`, `PSMPowerOptFeature.xml`) con “componentes” (nombre de librería por feature: `libgamepoweroptfeature.so`, `libcamerapoweroptfeature.so`, `liboffscreenpoweroptfeature.so`). No contiene rutas `/sys` directas; los features cargados dinámicamente (`lib*poweroptfeature.so`) harían el trabajo. `vendor.poweropt.debug` activa log.
- **[INF]** `poweropt-service` actúa como `IPowerModule` Qualcomm (callback de `vendor.power`): recibe eventos de escenario y los traduce en llamadas a `IPerf`/perflocks de perf2 y/o a esos features.

### 3.6 `mi_thermald`

- **Símbolos:** binario grande, sin AIDL, enlaza OpenSSL (descifra `thermal-map.conf`/configs).
- **Rutas sysfs/procfs observadas:** `/data/vendor/thermal/{config,config/thermal-map.conf,decrypt.txt,last_thermal.dump,report.dump,thermal.dump,thermal-global-mode,thermal-qos-config,thermal-qos-parameters,thermal-qos-predict-parameters,log/thermal_log_*.csv}`; `/dev/mi_display/disp_feature`; `/sys/class/backlight/panel0-backlight/brightness`; `/sys/class/leds/lcd-backlight/brightness`; `/sys/class/mi_display/disp-DSI-0/brightness_clone`; `/sys/class/power_debug/temp_aware`; `/sys/class/power_supply/battery/{capacity,current_now,temp,voltage_now}`; `/sys/class/qcom-battery/connector_temp`; `/sys/class/thermal/%s/{cur_state,temp,type}`; `/sys/class/thermal/power_save/powersave_mode`; `/sys/class/thermal/thermal_message/*` (lista extensa: `ambient_sensor*`, `atc_enable`, `board_sensor_*`, `boost*`, `charger_*`, `config_daily_track`, `cpu_limits`, `cpu_nolimit_temp`, `display_therm_temp`, `modem_limit`, `temp_state`, etc.).
- **Props:** `persist.vendor.aes_whitebox.encrypt`, `persist.vendor.thermal.{brightness.bcl,performance.boost,shutdown.bcl}`, `persist.vendor.special_cpu.thermal.shutdown.bcl`, `persist.vendor.tracking.dfs`, `ro.boot.hwversion`, `ro.bootmode`, `ro.soc.model`, `vendor.sys.thermal.bcl.boot_completed`, `vendor.sys.thermal.data.path`, `vendor.thermal.predict_temp`.
- **[INF]** `mi_thermald` (root) descifra y aplica `thermal-map.conf`/`thermal-qos-*`, lee todas las zonas térmicas y batería, escribe `thermal_message/*`, `brightness_clone`, y delega actuación final en cooling devices del kernel o en otros servicios; es el gestor térmico efectivo (el `thermal-engine.conf` de Qualcomm está vacío).

---

## 4. Escrituras a sysfs/procfs, ioctls y propiedades

### 4.1 Nodos sysfs/procfs con destino conocido **[XML + ELF]**

- **`/vendor/etc/perf/commonresourceconfigs.xml`** define el mapa completo `Major/Minor → nodo` (resumido en `YUPEI_POWER_OPCODE_MAP.md`): `msm_performance` (`cpu_min_freq`, `cpu_max_freq`), WALT (`/proc/sys/walt/*` vía overrides de `targetresourceconfigs.xml`), `core_ctl`, `scaling_min/max_freq`, `sched_control`, `bus_dcvs` (LLCC/DDR/L3/DDRQOS/memlat), `kgsl-3d0` (min/max_pwrlevel, devfreq, idle_timer, touch_wake, dcvs_tuning), cpusets/cpuctl (`top-app`, `foreground`, `background`, `audio-app`), uclamp, `dynpf`, input boost, `qcom,cpubw`/`llccbw`/`gpu` devfreq, etc.
- **`libqti-perfd.so`** contiene además rutas explícitas: `/dev/cpuset%s/cgroup.procs`, `/dev/cpuset/foreground/boost/cpus`, `/dev/cpuset/foreground/cgroup.procs`, `/dev/cpuset/system-background/cgroup.procs`, `/proc/%d/cpuset`, `/proc/perflock_records`, `/proc/sys/walt/sys_miui_power_enhance`, `/proc/sys/walt/sched_lib_name`, `/proc/sys/walt/sched_lib_mask_force`, `/proc/sys/walt/sched_lib_task`, `/proc/sys/walt/sched_storage_boost_disable`, `/proc/sys/kernel/sched_lib_*`, `/sys/devices/system/cpu/cpu%d/core_ctl/{min_cpus,max_cpus}`, `/sys/block/sda/queue/scheduler`, `/dev/socket/msm_irqbalance`, `/dev/memcg/camera/.../memory.swappiness`, `/proc/kcompactd_pid`, `/proc/kswapd_pid`, `/proc/sfre_pid`, `/proc/sfui_pid`, `/proc/%u/cmdline`, `/proc/sys/vm/stat_interval`.
- **Otros config XML** (`targetresourceconfigs.xml`, `targetsysnodesconfigs.xml`, `commonsysnodesconfigs.xml`, `targetconfig.xml`) sobrescriben nodos por target (`sun`/`tuna`/`kera`). En `yupei` (target `sun`/`tuna`? ver mapa) se aplican los `Target="sun"` y los comunes.

### 4.2 ioctls / Binder / sockets

- [ELF] El único mecanismo de servicio es **Binder/AIDL** (`libbinder_ndk`, `BnPower`, `BnPerf`, `BnMiPerf`, `BnUniperf`, `BnPowerModule`, `BnPerfCallback`). `poweropt-service` y `perf2-hal` también enlazan `libbinder`/`libhidlbase`/`libhwbinder` (legacy).
- [ELF] `libqti-perfd.so` abre `/dev/socket/msm_irqbalance` (socket Unix, no ioctl directo), `/dev/cpuset*`, `/dev/memcg/*`, `/proc/*` y nodos sysfs con `open/write`. No se encontraron cadenas `ioctl(...)` específicas de un dispositivo propietario en los binarios analizados; los `ioctl` presentes son los de Binder/ashmem/log de bionic. **[?]** podrían existir ioctls a `/dev/kgsl-3d0` o `/dev/xr_perf_actuator` en librerías no inspeccionadas o por llamada genérica; verificar con `strace` en runtime/root.
- `uniperf` referencia `/dev/xr_fbt` y `/dev/xr_perf_actuator` (actuador Xiaomi/XR) y `plat_common` sysfs; en `yupei` probablemente no existen los `/dev/xr_*` y cae a `IPerf` Qualcomm **[INF]**.
- `mi_thermald` usa sysfs (`open/write`), sockets locales opcionales y OpenSSL para descifrar; no Binder.

### 4.3 Propiedades Android relevantes **[ELF/rc/ROM]**

`vendor.qape.enable.s3tf`, `ro.vendor.perf.qape.{max_boost_count,boost_duration,max_pipeline_number}`, `vendor.disable.perf.hal`, `vendor.poweropt.debug`, `vendor.perf.expensive_rendering`, `ro.mi.os.soc.vendor`, `ro.vendor.qos.v1.enable`, `vendor.change.cgroup.{fg,bg,def}` / `vendor.change.cgroup.for.pid`, `persist.vendor.uniperf.debug.{loglevel,trace}`, `persist.vendor.thermal.*`, `vendor.sys.thermal.*`, `vendor.thermal.predict_temp`, `persist.vendor.aes_whitebox.encrypt`, `ro.vendor.extension_library`, `vendor.qti.hardware.perf2-service`, `miperf_decrypt.txt file is removed!`, propiedades de cgroup de `init.qti.kernel.rc` y `init.target.rc` (ver `YUPEI_BOOT_POWER_SEQUENCE.md`).

---

## 5. Cadena de mando reconstruida

```text
Framework PowerManager/EnergyHint ──AIDL IPower/default──► vendor.power (android.hardware.power-service)
   ├─ powerhint.xml (ID + opcode/valor) ──► libqti-perfd (en vendor.power/perf2) ──► resourceconfigs(node sysfs) ──► kernel
   └─ IPowerModule/default ──► poweropt-service ──► features lib*PowerOptFeature.so + IPerf (perf2)
Framework / Xiaomi apps ──AIDL IPerf/default──► perf2-hal (root) ──► libqti-perfd ──► perfboostsconfig.xml + perfbboostselection.xml
                                                             ├─► /sys/kernel/msm_performance, /proc/sys/walt/*, core_ctl, kgsl, cpuset, uclamp
                                                             ├─► propiedades vendor.change.cgroup.* (cpuset/cpuctl/blkio/timerslack)
                                                             └─► thermal-boost.conf / thermalbreakboostconfig.xml (lee IThermal)
Xiaomi framework ──AIDL IUniperf──► uniperf-service (root) ──► UniperfHintMapsConfig.xml ──► PlatformInterface::Perfhint/Perflock ──► IPower/IPerf (QCOM)
Xiaomi apps/framework ──AIDL IMiPerf──► miperf2-service (root) ──► configs Xiaomi (miperf_*_cfg, thermal-map descifrado) ──► libqti-perfd-client ──► IPerf
mi_thermald (root) ──► thermal_message/*, brightness_clone, power_supply, cooling devices, xm_power, thermal QoS
```

**Conclusión:** ningún binario de los inspeccionados escribe directamente en WALT/cpufreq fuera de la tabla de recursos de `libqti-perfd`; **casi todo el control efectivo pasa por `libqti-perfd.so` + XML de `perf/`** (Qualcomm) y por `mi_thermald`/`miperf2`/`uniperf`/`poweropt` como capas Xiaomi que acaban llamando a `IPerf`/`IPower`. El análisis de las librerías `lib*poweroptfeature.so` y `libqape_oem_ext.so` y la traza runtime (strace) quedan como verificación pendiente con root.
