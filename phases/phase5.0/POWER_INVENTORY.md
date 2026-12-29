# Phase 5.0 — Checkpoint 5.1 — Hardware power-management inventory

- **Device:** Xiaomi Pad 8 (`yupei_global`), SoC `SM8735` ("Yupei based on SM8735")
- **Kernel:** `6.6.118-4k #20 SMP PREEMPT` (Phase 3 accepted kernel/KMI; `Module.symvers` baseline `5fb33787…f82808c`)
- **Userspace:** Debian 13, GNOME native Wayland, systemd `running`, 0 failed units
- **Inventory capture:** `evidence/inventory.txt`, `evidence/proc_modules.txt`, `evidence/clk_summary.txt`, `evidence/regulator_summary.txt`, `evidence/interconnect_summary.txt`, `evidence/wakeup_sources.txt`, `evidence/interrupts.txt`, `evidence/thermal_zones.txt`, `evidence/thermal_cooling.txt`, `evidence/kgsl_clock_stats.txt`
- **Capture context:** booted rootfs was the latest `/tmp/opencode/phase4/http/rootfs.tar.gz` (SHA-256 `d25ce048…c3a`, Phase 4.5 **v22**), not the v15 artifact referenced in the Phase 5 brief. v15's `.sha256`/`.stat` exist in `phases/phase4.0/checkpoint-4.5/`, but the v15 tar itself was overwritten by v22 and is **not currently present** on the host; this mismatch is recorded as an open issue (see `POWER_BASELINE.md`).
- **Runtime telemetry note:** battery fuel-gauge telemetry was not available in the unmodified Phase 4 boot because the ADSP remoteproc and the stock Xiaomi MCA battery-gauge modules were not started/loaded. During this checkpoint the stock vendor modules were loaded from `/opt/yupei/mods/vendor_dlkm` (no kernel modification, no partitions written) and the ADSP firmware was booted from the read-only vendor firmware partition to expose `xm_power/fg_master`. This is documented in `POWER_BASELINE.md`; it is reversible and was not baked into any rootfs yet.

Legend for capability status:

- **FUNCTIONAL** — exposed by the running kernel/modules and verified with real reads/counters.
- **AVAILABLE-IDLE** — interface exists in the running kernel but is unused/zero/not started.
- **MODULE-PRESENT-NOT-LOADED** — stock vendor `.ko` exists under `/opt/yupei/mods`, not loaded by the Phase 4 filtered loader.
- **FIRMWARE** — managed below Linux by PSCI/EPSS/TZ/ADSP/CPUSS firmware; kernel only sees summaries or exits.
- **MISSING** — no interface in this kernel/build/sysfs.
- **BLOCKED** — cannot be used without a dependency, permission or hardware precondition.
- **UNVERIFIED** — exists but not functionally validated yet.

---

## 1. CPU

### 1.1 Topology, frequency domains and governors

Observed (read-only, `/sys/devices/system/cpu`, `/proc/cpuinfo`):

| CPU | Cluster | capacity | `cpuinfo` part | Policy | Max freq (kHz) | `scaling_cur_freq` while idle |
|---|---|---|---|---|---|---|
| cpu0, cpu1 | cluster 0 (2×) | 569 | `0xd81` (Cortex-A720 class) | `policy0` | 2 016 000 | 2 016 000 |
| cpu2, cpu3, cpu4 | cluster 1 (3×) | 852 | `0xd81` | `policy2` | 3 014 400 | 3 014 400 |
| cpu5, cpu6 | cluster 2 (2×) | 792 | `0xd81` | `policy5` | 2 803 200 | 2 803 200 |
| cpu7 | cluster 3 (1×) | 1024 | `0xd81`? (prime X4 class) | `policy7` | 3 206 400 | 3 206 400 |

- Frequency driver: `qcom-cpufreq-hw` (vendor module `qcom_cpufreq_hw`, loaded). Policies `policy0/2/5/7`; `affected_cpus` 0-1 / 2-4 / 5-6 / 7.
- Available governors on every policy: `walt conservative powersave performance schedutil`. The kernel command line sets `cpufreq.default_governor=performance`; **all four policies are currently `performance` and pinned at maximum frequency even at 0.3 % CPU utilisation**. `time_in_state` shows 100 % of time at `max_freq` on all four policies since boot.
- WALT scheduler and governor are present: `sched_walt` loaded (`/proc/sys/walt/*` readable, values captured in `inventory.txt`), `walt` listed among cpufreq governors. Relevant tunables observed: `sched_upmigrate=95`, `sched_downmigrate=85`, `sched_group_*`, `sched_pipeline=1`, `sched_ravg_window_nr_ticks=4`, `sched_em_inflate_pct=100`, `sched_multi_task_util_*`, `sys_miui_power_enhance=0`, etc. These are the vendor defaults in Debian; Android's post-boot script is not run.
- `qcom_cpufreq_thermal` loaded.

### 1.2 CPUIdle

Observed driver/governor: `psci_idle` / `menu` (available: `menu teo`), config `CONFIG_CPU_IDLE=y`, `CONFIG_CPU_IDLE_GOV_MENU=y`, `CONFIG_CPU_IDLE_GOV_TEO=y`, `CONFIG_ARM_PSCI_CPUIDLE=y`, `CONFIG_ARM_PSCI_CPUIDLE_DOMAIN=y`.

Every CPU exposes 3 enabled states:

| CPU(s) | State 0 | State 1 | State 2 |
|---|---|---|---|
| cpu0/cpu1 | `WFI` lat 1 µs, res 1 µs | `gold-cluster0-c` lat 1500 µs, res 4011 µs | `gold-cluster0-c` lat 1600 µs, res 7951 µs |
| cpu2/3/4 | `WFI` | `gold-cluster1-c` lat 1500, res 4011 | `gold-cluster1-c` lat 1600, res 7951 |
| cpu5/cpu6 | `WFI` | `gold-cluster2-c` lat 1500, res 4011 | `gold-cluster2-c` lat 1600, res 7951 |
| cpu7 | `WFI` | `gold-plus-c3` lat 1650, res 6230 | `gold-plus-clust` lat 1850, res 7480 |

- All states `disable=0`. `power` attribute is `4294967295`/0 (no meaningful energy model power value in sysfs).
- Cumulative counters show substantial deeper-state residency (see `inventory.txt`); e.g. cpu0 state2 `time=15 015 538 476` µs vs state0 342 763 428 µs. cpu7 state2 9 864 390 181 µs.
- **`qcom_lpm.ko` is present in `/opt/yupei/mods/vendor_dlkm/qcom_lpm.ko` but is NOT loaded** (no `qcom_lpm` in `/proc/modules`, no `/sys/devices/system/cpu/qcom_lpm`). Likewise `qcom_cpuss_sleep_stats.ko`, `qcom_cpuss_sleep_stats_v4.ko`, `adsp_sleepmon.ko` are present and not loaded. `qcom_lpm` is the vendor driver that supplies Android's deeper `qcom-cpu-lpm`/cluster prediction and `sleep_disabled` controls; whether it is compatible with this Phase 3 kernel and safe to load is **UNVERIFIED** and belongs to Checkpoint 5.3/5.6.
- `smp2p_sleepstate` is loaded (used by the sleep-state framework); `CREATE_TRACE_POINTS`/tracefs available (`/sys/kernel/tracing`).

### 1.3 Energy model, PM QoS and scheduler activity

- Energy model debugfs exists (`/sys/kernel/debug/energy_model/cpu0..cpu7/ps:*`) with per-cluster OPP entries (e.g. `cpu7/ps:3206400` … `cpu0/ps:…`). Values are not decoded into energy cost yet (UNVERIFIED in this checkpoint).
- The only PM QoS path found was `/sys/kernel/debug/a600000.ssusb/pm_qos_latency` (USB controller latency QoS); no generic `/sys/kernel/debug/pm_qos` is exposed.
- WALT debugfs: `/sys/kernel/debug/walt/{debug_counters,walt_features}` exists.
- Scheduler/IRQ activity: see `interrupts.txt` and `wakeup_sources.txt`; `arch_timer` (IRQ 11) dominates total interrupts; `apps_rsc-drv-2` (IRQ 21), `ipcc_0`, `gunyah_rm_*`, WLAN/PMIC sources are the next notable ones. Exact deltas are produced by `yupei-power-report`.

---

## 2. SoC-level power infrastructure

| Capability | Interface observed | Status | Notes |
|---|---|---|---|
| PSCI | `/sys/kernel/debug/psci`: `PSCIv1.1`, SMC v1.3, OSI supported, Extended StateID, `CPU_DEFAULT_SUSPEND`, `SYSTEM_SUSPEND`, `SET_SUSPEND_MODE`, `SYSTEM_RESET2` | FUNCTIONAL / FIRMWARE | PSCI advertises system suspend support; not yet exercised. |
| System sleep states | `/sys/power/state = "freeze mem disk"`, `/sys/power/mem_sleep = "s2idle [deep]"` | FUNCTIONAL (advertised) / UNVERIFIED | Default `mem_sleep` selects `deep`; `/sys/power/suspend_stats` (file `suspend_stats` via debugfs) is all zeros (`success: 0 fail: 0`). `disk` = hibernation (`CONFIG_HIBERNATION=y`), out of Phase 5 scope. |
| Deep suspend counters | `/sys/kernel/debug/suspend_stats` | AVAILABLE-IDLE | All counts 0; no suspend tested yet. |
| RPMh | `qcom_rpmh`, `clk_rpmh`, `qcom_aoss`, `icc_rpmh` modules loaded; no `/sys/kernel/debug/rpmh*` or `rpm_resource` debugfs | PARTIAL | RPMh driver works for clocks/interconnects/regulators; **per-RPMh-sleep-state debug counters are not exposed** by this kernel config. |
| AOSS | `qcom_aoss` loaded; debugfs `aoss_send_message` exists | FUNCTIONAL (driver) / debug stats MISSING | AOSS mail/message interface present; no AOSS sleep residency stats in debugfs. |
| Power domains / GDSCs | `/sys/kernel/debug/pm_genpd/pm_genpd_summary` | FUNCTIONAL | Domains listed: `cluster-pd`, `cpu-pd0..7`, `gpu_cc_cx_gdsc`, `gpu_cc_cx_gmu_gdsc`, `gpu_cc_cx_smmu_gdsc`, `gx_clkctl_gx_gdsc`, `disp_cc_mdss_core_gdsc`, `disp_cc_mdss_core_int2_gdsc`. At idle capture most CPU/GPU/display domains were `off-0` or `suspended`; `cpu-pd0/3/7` were `on`. |
| Interconnect / bandwidth | `/sys/kernel/debug/interconnect/interconnect_summary` (45 KB), `icc_rpmh`, `icc_bcm_voter`, `qnoc_tuna`/`qnoc_sun`/`qnoc_kera` modules | FUNCTIONAL | Full client votes captured in `evidence/interconnect_summary.txt`. |
| Clocks | `/sys/kernel/debug/clk/clk_summary` (96 KB) | FUNCTIONAL | Full clock tree, enable counts and rates captured in `evidence/clk_summary.txt`. |
| Regulators | `/sys/kernel/debug/regulator/regulator_summary` (14 KB), `rpmh_regulator`, `gdsc_regulator` | FUNCTIONAL | Full regulator tree captured in `evidence/regulator_summary.txt`. |
| SoC sleep stats (`subsystem_sleep_state`) | `/sys/class/power_debug/subsystem_sleep_state` | PARTIAL | Only `apss` (Count 0 in this capture) and `adsp` (Count 32 at first capture; then 143 after ADSP was started) plus `adsp_island` are exposed. Kernel explicitly prints `subsystem {modem,wpss,adsp,cdsp,slpi,gpu,display,slpi_island} stats is not support`; `aosd/cxsd/ddr stats is NULL`. |
| `/sys/kernel/debug/sleep_time` | exists | AVAILABLE-IDLE | Header only (`time (secs) count`), no rows emitted during capture. |
| `power_debug` misc | `/sys/class/power_debug/{cxvt_state,ddrvt_state,debug_suspend,llcvt_state,power_mode,subsystem_sleep_state,temp_aware,wakeup_device_list}` | PARTIAL | `power_mode=0`, `debug_suspend=0x3`, `temp_aware=10`; `cxvt_state`/`ddrvt_state`/`llcvt_state` empty; `wakeup_device_list` empty. |
| BCL | `bcl_pmic5` loaded; `/sys/kernel/debug/bcl_stats/bcl_0x4700_{0,1}/{bpm,lvl0,lvl1,lvl2}_stats` | FUNCTIONAL (readable) | BPM stats all zero in capture; no BCL mitigation events. |
| Remote processors | `/sys/class/remoteproc/remoteproc0..2` | PARTIAL | Initial boot: `remoteproc0` ADSP **offline** (firmware load failed, `adsp.mdt` not found in `/lib/firmware`), `remoteproc1` CDSP offline (same), `remoteproc2` WPSS running (`wcn7750/wpss.mdt`). After adding `/lib/firmware` symlinks to `/vendor/firmware_mnt/image/adsp*`, ADSP boots `running`; CDSP remains offline (not needed for Wi-Fi/BT; may matter for sensors/audio/camera). |
| Remote processor power influences | `qcom_q6v5_pas`, `qcom_sysmon`, `qcom_pil_info`, `qcom_ramdump`, `smem_mailbox`, `smp2p` | FUNCTIONAL | `qnoc-tuna` logs `sync_state() pending due to 32300000.remoteproc-cdsp` and `3000000.remoteproc-adsp`; interconnect/regulator sync_state waits on these remoteprocs. Starting ADSP resolves the ADSP part; CDSP offline remains a platform-level blocker to verify in 5.6. |
| ADSP/DSP sleep monitor | `adsp_sleepmon.ko` present, not loaded | MODULE-PRESENT-NOT-LOADED | Stock Android `adsp-sleepmon` device exists (`soc:adsp-sleepmon`). Potential source of ADSP sleep stats. |

---

## 3. Device runtime power management

### 3.1 Battery, charger and fuel gauge (important dependency finding)

| Interface | Status | Observed |
|---|---|---|
| `/sys/class/power_supply/*` | PARTIAL | Unmodified Phase 4 boot had **no battery power_supply at all**; `xiaomi_power` logged every 30 s `pm_get_batt_current_now: get battery power supply failed`. The only standard supply is UCSI `ucsi-source-psy-…:qcom,ucsi1` (`type=USB`, `online=1`, `voltage_now=5000000` µV) once pmic-glink is up. |
| `/sys/class/xm_power/fg_master/*` | FUNCTIONAL only after ADSP + `mca_qcom_battery_gauge` | After booting ADSP and loading the stock gauge module closure: `vbatt=4072` (mV), `ibatt=700000` (µA), `rsoc=93` (%), `temp=340` (0.1 °C = 34.0 °C), `rm=8941000` (µAh), `design_capacity=9405` (mAh), `soh=100`, `cyclecount=132`, `charge_counter` etc. `xm_power/fg_master/uevent` empty. Each `fg_master` read reaches the gauge show handler (`qbg_sysfs_show` in dmesg), so polling must stay slow (5 s or more; static fields read once). |
| `/sys/class/power_supply/battery` | AVAILABLE-IDLE / WRONG VALUES | After loading `mca_business_battery_comp.ko` the class node appears but reports zeros/`Unknown` (needs the full charger/strategy stack for propagation); without it the node is absent. Do not rely on it in Phase 5 until the vendor charge stack is evaluated. |
| `mca_*` battery/charger modules | MODULE-PRESENT-NOT-LOADED | `/opt/yupei/mods/vendor_dlkm/` contains the stock set: `mca_qcom_battery_gauge`, `mca_business_battery_comp`, `mca_business_charger_comp`, `mca_strategy_fg_comp`, `mca_smart_charge`, `mca_soc_limit`, `mca_qcom_sysfs`, `mca_qcom_subpmic_proxy`, `mca_qcom_smem`, `mca_onewire_auth_core`, `mca_adsp_glink`, `mca_hwid`, `mca_platform_fg_ic_ops`, `charger_partition`, etc. Phase 4 filtered loader does not load them. Loading just the gauge closure + booting ADSP restores telemetry; full charger stack is UNVERIFIED. |
| `xm_power/cp_master/*` | AVAILABLE-IDLE | `cp_*` attributes all 0 on this boot (no charger pump/CP driver bound). |
| `mi_power_device` | UNVERIFIED | `/sys/class/power_debug/mi_power_device` char device (major 500:1) exists via `mi_power.ko`; ioctl ABI not documented/inspected. |
| `bcl_stats` | FUNCTIONAL | All BPM stats 0 during capture. |
| `thermal_zone` `vbat` | FUNCTIONAL | `vbat` thermal zone reads ~4035–4094 (mV-equivalent thermal ADC, not °C). |

**Battery sign/units:** `fg_master/ibatt` is in µA and positive while the battery is supplying the system (discharging); `vbatt` is in mV. `power_mW = vbatt[mV] × ibatt[µA] / 1e6` gives ~2.6 W in the measured idle state, consistent with a connected USB-NCM data link not charging the battery. The Arch `battery-guard` notes MCA's `power_supply/battery/current_now` is negative while charging; the charging branch still needs explicit validation in 5.2/5.5 once the charger stack is evaluated.

### 3.2 GPU / KGSL (Adreno 825)

- `msm_kgsl` loaded; `/sys/class/kgsl/kgsl-3d0`: `gpu_model=Adreno825`, `devfreq` governor `msm-adreno-tz` (only governor available), frequencies 264 MHz … 1150 MHz (11 pwrlevels), `gpu_busy_percentage` readable (0 % during idle, 5 % in one busy sample), `gpu_clock_stats` lifetime ms per frequency, `reset_count`, `idle_timer=80`, `force_clk_on=0`, `force_bus_on=0`, `force_rail_on=0`, `thermal_pwrlevel=0`, `min_pwrlevel=10`, `max_pwrlevel=0`.
- **`/sys/class/kgsl/kgsl-3d0/power/runtime_status` is `unsupported`** (KGSL uses its own power-on/off and devfreq, not generic runtime PM). GPU runtime PM must be measured via `gpu_busy_percentage`, devfreq frequency, GMU/GDSC genpd states (`gpu_cc_cx_*`, `gx_clkctl_gx_gdsc` mostly off/suspended at idle) and KGSL clock stats, not via generic runtime PM.
- `msm_mmrm`, `msm_performance`, `perfmgr` loaded (vendor scheduling/thermal/perf hooks).

### 3.3 Display / DRM / backlight

- DRM connectors: `card0-DSI-1` connected/enabled (`3200x2136x120vid`, preferred 120 Hz; modes 120/144/90/60/50/48/30 Hz), `card0-DP-1` disconnected, Virtual-1/2 disconnected.
- Active CRTC state read from `/sys/kernel/debug/dri/0/state`: `crtc-0` active with mode `3200x2136x120vid`, refresh 120 Hz during the baseline capture.
- Backlight: `/sys/class/backlight/panel0-backlight` (`type=raw`, `max_brightness=4095`, `brightness=307`, `bl_power=0`, `actual_brightness=0`). `panel0-backlight` is also a thermal cooling device (`max=255`).
- `/sys/kernel/debug/dri/0/DSI-1/{num_bl_frames,output_bpc,vrr_range,tx_cmd,force}` exist; `vrr_range` reports Min 0/Max 0 and panel capabilities blob says `min_fps=30 max_fps=144`, `dyn bitclk support=false`. `msm_drm` is loaded; `sde_cesta` genpd is suspended at idle.
- GNOME Shell/Mutter runs native Wayland with Turnip/Zink; continuous rendering/refresh-rate behavior is not measured yet (Checkpoint 5.4).

### 3.4 Wi-Fi (WCN7750 / WPSS)

- WPSS remoteproc `running`; `qca_cld3_wcn7750`, `icnss2`, `cnss_nl`, `cnss_prealloc`, `wlan_firmware_service` loaded; `/dev/wlan` and `wlan0`/`p2p0`/`wifi-aware0` exist.
- **At the time of the inventory the interface was `wlan0` operstate `down` and `iw dev wlan0 link` = "Not connected"**. The rootfs/NetworkManager does not persist Wi-Fi credentials across RAM boot, so no AP was associated during the baseline capture. This is an important condition for baseline scenario documentation.
- Debugfs available: `/sys/kernel/debug/icnss/stats`, `/sys/kernel/debug/qca_cld3_wcn7750/{cnss_runtime_pm,ini_config,mws_coex_*,WMI_SOC0_PDEV0/*,wbuff,mem}`, `/sys/kernel/debug/wlan0`; CNSS runtime PM attribute present.
- Power save state, WPSS sleep residency, wakeup sources from WLAN (e.g. `wlan`, `qrtr_ws`, `vdev_delete`, `wlan_fw_rsp_wakelock`) are exposed in `wakeup_sources.txt`; per-interface power-save configuration is UNVERIFIED (no association in this capture).

### 3.5 Bluetooth (WCN7750 Orne, GENI UART) and rfkill

- `hci0` exists, `bluetooth.service`/`yupei-bluetooth.service` handling as in Phase 4.5; `rfkill list` shows `bt_power`, `phy0`, `hci0` all unblocked in this session (the persistent rfkill state and service workaround are inherited from Phase 4.5).
- `/sys/class/tty/ttyHS0/device/power/runtime_status=active`, `control=on` (accepted Phase 4.5 workaround keeps GENI UART powered during init; `bluetooth-up` restores `auto` only on detach/attach semantics — currently `on` because the controller stays up).
- `/sys/kernel/debug/bluetooth/hci0` exposes standard BlueZ debugfs knobs. No BT peripheral paired/connected during capture; BLE/BR-EDR idle behavior and autosuspend after init are UNVERIFIED (Checkpoint 5.5).
- `btpower`, `smp2p`, `smp2p_sleepstate` loaded.

### 3.6 Storage, USB and other peripherals

- **UFS**: `/sys/devices/platform/soc/1d84000.ufshc` runtime_status `suspended` at idle; `ufs_qcom` loaded; `CONFIG_SCSI_UFS_QCOM` in base config is not set (vendor module supplies it). `/sys/kernel/debug/ufshcd0` exists.
- **USB**: `a600000.ssusb` runtime_status `active` (USB NCM gadget/host link active), `dwc3_msm`, `phy_msm_*`, `repeater_qti_pmic_eusb2`, `altmode_glink`, `ucsi_qti_glink` loaded. `pm_qos_latency` only under this device. USB NCM is the control/transport path during all host-driven measurements and holds wakeups (`PowerDet` logs `active wake lock: a600000.ssusb`, `898000.qcom,qup_uart`).
- **Touch**: `nt36532_touch`, `xiaomi_touch` loaded; init-inventory scan did not capture the i2c device runtime status cleanly (names truncated/unsupported); touch functionality is accepted Phase 4.5 baseline, runtime PM is UNVERIFIED.
- **Keyboard/mouse**: `xiaomi_keyboard_driver`, `nanosic_driver` loaded (Phase 4.5 accepted).
- **Audio/ADSP**: `mca_*` only; AudioReach/ADSP userspace is not part of this boot; `remoteproc0` was offline until manually booted for battery telemetry. `qcom_q6v5_pas` is loaded. Audio runtime PM is UNVERIFIED/out of current boot scope.
- **Sensors**: no sensor userspace daemon/remoteproc CDSP running; sensor runtime PM NOT VERIFIED.
- **DMA**: `/sys/class/dma/dma0chan0..9` exist; `bam_dma`, `msm_gpi`, `qcom_dma_heaps` loaded.
- **Thermal**: 49 thermal zones, 44 cooling devices; `qcom_tsens` loaded; `thermal_pause` loaded; `mi_thermald`/vendor thermal userspace is Android-only and not present; kernel thermal trips and cooling devices remain functional.

### 3.7 Wakeup sources and interrupts

- 55 wakeup entries in `/sys/kernel/debug/wakeup_sources`; full table in `evidence/wakeup_sources.txt`. WLAN/PMIC/QRTR sources dominate when radios active; at idle many entries show 0 events.
- `/proc/interrupts` full snapshot in `evidence/interrupts.txt` (189 lines); `arch_timer` IRQ 11 is the largest source by far, followed by `apps_rsc-drv-2` (IRQ 21), `ipcc`/`gunyah`, display and PMIC IRQs. Per-interval deltas are computed by `yupei-power-report`.

---

## 4. Capability summary (Checkpoint 5.1 deliverable)

**Available and functional**

- CPUIdle `psci_idle` with 3 states per CPU (WFI + two cluster/platform states), `menu` governor, readable usage/time counters.
- CPUFreq `qcom-cpufreq-hw`, 4 policies, five governors (`walt`, `schedutil`, `conservative`, `powersave`, `performance`), WALT scheduler/governor interfaces, read-only energy-model debugfs.
- PSCI v1.1 system suspend advertised (`freeze`/`mem`), default `mem_sleep=[deep]`; `/sys/power` writable by root.
- PSCI/OSI, `qcom_rpmh`/`clk_rpmh`/`qcom_aoss`/`icc_rpmh`/clocks/regulators/genpd/interconnect debugfs summaries.
- KGSL/Adreno825 devfreq + `gpu_busy_percentage` + clock stats; DRM/DSI 120 Hz active mode + backlight; UFS runtime suspend; USB active; Wi-Fi/BT drivers loaded; thermal zones/cooling devices; wakeup sources and interrupts.
- `xm_power/fg_master` battery telemetry only after ADSP + stock gauge modules are started (documented workaround).

**Available but inactive / not yet exercised**

- System suspend/resume (`suspend_stats` all 0), `mem_sleep=deep`, `freeze`.
- `sleep_time` (header only), `subsystem_sleep_state` other than apss/adsp, BCL stats, RPMh/AOSS sleep stats.
- Wi-Fi association/idle power save (interface down in this capture), Bluetooth idle/autosuspend and peripherals, touch runtime PM, sensor/audio runtime PM.
- `qcom_lpm` and `qcom_cpuss_sleep_stats_v4` vendor modules (present on disk, not loaded).

**Missing / not exposed**

- `/sys/kernel/debug/rpmh*` or RPMh sleep-state counters.
- Qualcomm platform `soctime`/`soc_sleep_stats` equivalent in debugfs (only partial `subsystem_sleep_state`).
- Generic GPU runtime PM (`kgsl-3d0/power/runtime_status=unsupported`).
- Standard, populated `/sys/class/power_supply/battery` in the Phase 4 boot (only zeroed stub if the battery-comp module is loaded on top).
- PM QoS generic debugfs (`pm_qos`), QoS client listing.
- AOSP power HAL / vendor `perfmgr` userspace policy (Android-only; kernel modules `perfmgr`/`msm_performance` exist but no userspace opens them).

**Blocked / dependencies**

- Battery telemetry requires ADSP remoteproc running + stock gauge modules; without them `xiaomi_power` polls a missing power supply and fg_master is absent.
- ADSP requires `/lib/firmware/{adsp*,adsp_dtb*}` symlinks to `/vendor/firmware_mnt/image` (stock layout; Phase 4 rootfs only symlinked `wcn7750`). CDSP remains offline and holds interconnect sync_state votes.
- Deeper SoC-wide platform sleep currently cannot be verified from the running interfaces alone: subsystem stats for modem/wpss/cdsp/slpi/gpu/display are reported unsupported by `subsystem_sleep_state`; RPMh sleep stats are absent; `apss` counter is 0 while awake.

**Unverified**

- `qcom_lpm` compatibility/benefit and whether loading it changes `cpuidle` driver/states or blocks.
- `qcom_cpuss_sleep_stats_v4`/`adsp_sleepmon` outputs.
- Battery charging sign and full charge stack (`mca_business_charger_comp`/strategy modules).
- Whether the final accepted baseline should be v15 (brief) or v22 (current repo/HTTP server); v15 tar is missing on disk.
