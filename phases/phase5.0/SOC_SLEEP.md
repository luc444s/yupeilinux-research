# Phase 5.0 — Checkpoint 5.6 — SoC deep idle and platform power collapse

**Device:** Xiaomi Pad 8 (`yupei_global`, SM8735) · Phase 3 kernel `6.6.118-4k #20` (KMI untouched) · accepted Phase 4.5 **v22** rootfs (archived immutable) · fastboot boot only.
**Captured:** 2026-12-18 (device RTC `2026-04-13/14` UTC; host date 2026-12-18). Durations are from `time.monotonic()`; device clock is unsynchronized.
**Important distinction used throughout:** CPUIdle residency (per-CPU/cluster idle states selected by the Linux governor), subsystem runtime PM (Linux device runtime status), and **SoC/APSS platform sleep/power collapse** (RPMh/APSS/DDR low-power residency, which requires firmware/hardware counters and, for APSS deep sleep, system suspend) are reported separately and **never conflated**.

## 1. Scope, constraints and baseline preservation

- The archived v22 artifact (`d25ce048fabc5add1683650c9d7e1df95d765a85f840a448aeb1011f092ccf3a`, 636 711 832 bytes, `/mnt/no-tocar/yupei-archive-20261217/phase5.0/baseline/`) was not modified; no kernel/KMI, rootfs partition, firmware or device-tree change was made.
- All hardware/software controls used in experiments were **runtime-only and individually reversible** (sysfs writes, `rfkill`, `nmcli radio`, Mutter DPMS blank/unblank, runtime module load/unload, temporary `/lib/firmware` symlinks, temporary USB gadget UDC unbind, temporary firmware `echo start/stop > remoteproc/state`).
- No system suspend was attempted (Checkpoint 5.7). `/sys/kernel/debug/suspend_stats` remained all-zero; `/sys/power/mem_sleep` was never written in this checkpoint.
- Display blanking uses the validated Mutter `DisplayConfig.PowerSaveMode=3` path (`scripts/yupei-display.py blank`), not raw DRM ioctls; unblank restores `PowerSaveMode=0`, `bl_power=0`, 120 Hz.
- Accepted Bluetooth GENI UART workaround preserved: while attached `ttyHS0/device/power/control=on`; clean `rfkill block bluetooth` detaches and the `bluetooth-up` service then sets `control=auto`. UART `control=auto` is never forced while the HCI controller is attached.
- ADSP (`remoteproc0`) stays running because `xm_power/fg_master` battery telemetry depends on it; the minimal stock gauge closure (`scripts/bootstrap_telemetry.sh`) is unchanged.

### 1.1 Measurement tooling

- `scripts/yupei-power-report` updated to **v1.1** (schema `yupei-power-report/1`): unchanged battery/cpuidle/cpufreq/GPU/display/RPM/IRQ/wakeup/thermal sampling, plus:
  - `qcom_stats` debugfs parsing (`/sys/kernel/debug/qcom_stats/*`, RPMh subsystem sleep counters + raw `ddr_stats`), included per interval with deltas and summary aggregation;
  - `pm_qos` snapshot (per-CPU `pm_qos_resume_latency_us`, USB controller debugfs QoS latency/state);
  - complete `subsystem_sleep_state` parsing (supported counters, `unsupported` list, `NULL` stats list, `cxvt_state`/`llcvt_state`/`ddrvt_state`);
  - optional `--adsp-sleepmon` (reads `adspsleepmon/master_stats`; off by default because its show path fetches DSPPM/SysMon stats from ADSP over GLINK) and `--interconnect` (snapshots `interconnect_summary`; off by default to bound perturbance);
  - capabilities now expose whether `qcom_stats`, `adspsleepmon`, `qcom_cpuss_sleep_stats` and `/sys/kernel/debug/rpmh` debugfs exist.
- Device-side state control/measurement helpers: `scripts/phase56_device_lib.sh`, `scripts/phase56_device_session.sh`, `scripts/phase56_probe_qcom_stats.sh`, `scripts/phase56_probe_cdsp.sh`, `scripts/phase56_cdsp_experiment.sh`, `scripts/phase56_qcom_lpm_experiment.sh`; host upload/retrieve helper `scripts/phase56_remote.py`; aggregator `scripts/phase56_summarize.py`.
- Actual measurement runs execute as detached device-side jobs (`setsid ... &`) with no host session or polling during sampling; JSON is retrieved afterward. Sampling interval is 5 s (minimum enforced by tool), three independent 60 s runs per scenario after 60 s stabilization (F uses 20 s per governor after the same stabilized D state).
- `qcom_stats.ko` was loaded for telemetry during the controlled runs. Its own overhead was checked in the same B state: **238.93 mW** with `qcom_stats` loaded vs **238.1 ± 9.2 mW** for the three B runs without it — no measurable perturbance (within run SD). `qcom_stats` itself is a read-only metrics driver; reading its debugfs files reads RPMh shared memory, not the ADSP.
- `adsp_sleepmon.ko` was probed separately and unloaded; it was **not** left loaded during energy runs because its `master_stats` show path issues GLINK/DSPPM requests to ADSP.

## 2. Qualcomm platform sleep infrastructure observed

| Layer / block | Interface observed (live) | Status / finding |
|---|---|---|
| PSCI / OSI | `/sys/kernel/debug/psci`: PSCIv1.1, SMC v1.3, OSI supported, Extended StateID, CPU_DEFAULT_SUSPEND, SYSTEM_SUSPEND, SET_SUSPEND_MODE | Firmware contract available; CPUIdle calls PSCI `CPU_SUSPEND` through `psci_idle`. System suspend not exercised in 5.6. |
| APSS / CPUSS idle | `psci_idle` driver; `menu` baseline vs `qcom-cpu-lpm` experiment; 3 states per CPU (WFI; cluster lat 1500/1600 µs; gold-plus 1650/1850 µs) | Functional. Under `menu`, CPUIdle state2 ~98–99 % but RPMh **APSS counter = 0** (CPU/cluster idle only). Under `qcom-cpu-lpm` with `sleep_disabled=0`, APSS RPMh counter advances ~1079–1117 entries/min / ~79–81 % duration (§4.3) — firmware-reported platform low-power residency. |
| RPMh sleep counters | DT `sram@c3f0000` compatible `qcom,rpmh-stats-v4` (`ss-name = modem, wpss, adsp, adsp_island, cdsp, apss`), exposed only after `qcom_stats.ko` is loaded: `/sys/kernel/debug/qcom_stats/{apss,adsp,adsp_island,modem,wpss,cdsp,aosd,cxsd,ddr,ddr_stats}` | **Recovered** in this checkpoint. `apss` Count=0 while awake; `ddr`/`ddr_stats` LPM counts 0; `wpss` and `adsp` counters active. Not exposed by default Phase 4 Debian boot. |
| AOSS | `qcom_aoss` loaded; `/sys/kernel/debug/aoss_send_message`; `qcom_stats` uses `qcom_aoss` | Driver present; no separate AOSS sleep residency interface. `aosd` counter exists in `qcom_stats` and stayed 0. |
| DDR low-power | `/sys/kernel/debug/qcom_stats/ddr` + `ddr_stats`; `soc:qcom,dcvs:ddr` interconnect votes; `qcom_stats_pm_ops` | `ddr`/`ddr_stats` LPM counts remain 0 while APSS is awake; `ddr_stats: Freq update failed` in this boot. DDR low-power collapse is **not entered** in awake display-off idle; `aosd`/`cxsd` also 0. |
| Power domains / GDSCs | `/sys/kernel/debug/pm_genpd/pm_genpd_summary`: `cluster-pd` `on`, `cpu-pd*`, `disp_cc_mdss_core*_gdsc off-0`, `gpu_cc_cx_*_gdsc off-0`, `gx_clkctl_gx_gdsc off-0` | Display/GPU GDSCs and `sde_cesta` suspended; `cluster-pd` remains `on` at Linux genpd level during awake idle (expected while CPUs are online/active; not a residency counter). |
| Interconnect bandwidth votes | `/sys/kernel/debug/interconnect/interconnect_summary`; `icc_rpmh`, `icc_bcm_voter`, `qnoc_tuna` | Active votes remain after DPMS Off for USB, QUP UART, WLAN, DCVS DDR/LLCC (see §3). Display votes disappear. |
| Clocks / regulators | `/sys/kernel/debug/clk/clk_summary`, `/sys/kernel/debug/regulator/regulator_summary` | Display/GPU votes drop; USB/UFS GDSCs, QUP clocks, WLAN/BT PMIC rails, sleep_clk/XO remain enabled (see §3). |
| Remote processors | `/sys/class/remoteproc/remoteproc0` ADSP running, `remoteproc1` CDSP offline, `remoteproc2` WPSS running; `qcom_stats` shows ADSP/WPSS LPM residency, CDSP empty | ADSP and WPSS running; CDSP dependency experiment in §5. |
| Thermal / BCL | 49 thermal zones, `/sys/kernel/debug/bcl_stats/*` all zero | Unchanged; no mitigation triggered; no thermal safeguard modified. |
| SoC sleep placeholders | `/sys/class/power_debug/{cxvt_state,ddrvt_state,llcvt_state,power_mode,debug_suspend,temp_aware,wakeup_device_list}` | Before `qcom_stats` load: `mi_cx_stats_get_ss_vote_info is NULL`, `ddrvt_state` empty, `llcvt_state` empty; after load: `cxvt_state` lists 29 `owen DRV` votes, `llcvt_state status: 0x0`, `ddrvt_state` still empty. `power_mode=0`, `debug_suspend=0x3`, `temp_aware=10` read-only in this checkpoint. |

## 3. Display enabled vs DPMS Off — identical conditions

Conditions (both snapshots): Wi-Fi associated (5 GHz 160 MHz HE, `power_save: on`), Logi M196 LE HID connected, USB-NCM connected, CPUFreq `performance` (all four policies at max), CPUIdle `psci_idle`+`menu`, ADSP running + gauge telemetry, qcom_stats not loaded for these two snapshots, display brightness 307/4095.

Raw evidence: `evidence/phase5.6_display_on_snapshot.txt`, `evidence/phase5.6_display_off_snapshot.txt`, `evidence/phase5.6_display_on_report.json`, `evidence/phase5.6_display_off_report.json`.

| Metric | Display enabled (120 Hz, `bl_power=0`) | Display DPMS Off (`active=0`, `bl_power=4`) | Delta / observation |
|---|---:|---:|---|
| Battery discharge power (mean 60 s) | **2622.5 mW** (min 2457.1, max 3036.1) | **309.9 mW** (min 253.5, max 403.9) | **−2312.6 mW (−88.2 %)** |
| CPU utilisation | 0.32 % | 0.07 % | −0.25 pp |
| CPUIdle: cpu0 state2 residency | 88.36 % | **99.59 %** | deeper cluster residency increases |
| CPUIdle: cpu7 state2 residency | 60.94 % | **93.43 %** | deeper residency increases |
| CPUIdle entries (60 s) | cpu0 state2 13 262; cpu7 state2 5 163 | cpu0 state2 414; cpu7 state2 1 479 | far fewer wakeups/exits |
| IRQ rate | 376.3 IRQ/s | **52.9 IRQ/s** | −86 %; touch/GPIO/display IRQs vanish |
| Wakeup-source event rate | 0.87 /s | 0.90 /s | dominated by Wi-Fi `qrtr_ws`/`qcom_rx_wakelock` in both |
| GPU | 0 % busy, 264 MHz, `runtime_status=unsupported` | 0 % busy, 264 MHz, same | GPU already at min OPP; `reset_count` rises in both (896→900 over 60 s off) — semantics still undocumented, no dmesg GPU fault |
| Battery SoC / temp | ~66 % / 34–35 °C | same | battery temperature zone ~36 °C; SoC `cpu-2-0-1` max 66.4 → 61.2 °C |
| ADSP `subsystem_sleep_state` delta | +68 entries, +1 150 691 945 raw ticks | +60 entries, +1 151 205 234 raw ticks | ADSP LPM counter ~99.9 % of 19.2 MHz wall ticks; **not APSS sleep** |
| APSS `subsystem_sleep_state` | Count 0, duration 0 | Count 0, duration 0 | expected while system is awake (not evidence of collapse) |

> **USB-attached caveat:** these two reference captures were taken with USB-NCM connected (`external_power=true`). Like A–D, they measure **net battery discharge**; physical-unplug Scenario E later showed VBUS offsets ~360 mW of system load while attached. The screen-off 309.9 mW is therefore net-battery while attached, not total system power; untethered battery draw in the same Wi‑Fi+BT state is ~0.71 W (E‑D). The screen-on/off comparison (DPMS Off saves ~2.31 W of net battery discharge) remains internally valid under identical USB conditions.

### 3.1 Resources still active after the display entered DPMS Off

From the raw snapshots and the display-off report:

- **Display path itself is suspended/removed from votes:** `crtc-0 active=0`, mode empty, connector `enabled=disabled`, `dpms=Off`, `bl_power=4`; `ae00000.qcom,mdss_mdp` and `af20000.qcom,sde_cesta` runtime status `suspended`; `disp_cc_mdss_core_gdsc`/`_int2_gdsc` `off-0`; display interconnect clients (`mdss_mdp`, `sde_cesta`, `disp_crm_hw_*`) and `disp_wakelock` event deltas disappear. `gcc_disp_hf_axi_clk` remains enabled (enable count 1) at the clock controller level.
- **USB NCM gadget/controller:** `a600000.ssusb` and `a600000.dwc3` stay `active` (`control=auto`, usage 1/11, `runtime_active_ms` continuous, `runtime_suspended_time=0`), with active wake lock `a600000.ssusb` and interconnect votes `~1 000 000 KB/s` average / `1 450 000 KB/s` peak on `xm_usb3_0`, `qnm_aggre1_noc`, `qns_a1noc_snoc`, `qns_gemnoc_sf`, `qns_llcc`, `chm_apps`, and `llcc_mc`/`ebi`. `gcc_usb30_prim_gdsc`/`gcc_usb3_phy_gdsc` remain on. This is a measurement-transport blocker removed in Scenario E.
- **GENI UART `/dev/ttyHS0`:** with the BT mouse connected, `898000.qcom,qup_uart` is `active` with `control=on`, usage 1, wake lock `898000.qcom,qup_uart` active, and interconnect votes `qup2_core_master` 50 000 KB/s / `qup2_core_slave` 2 147 483 647 (sentinel) plus 140 000 KB/s on `qhm_qup2`/`qss_cfg`/`qsm_cfg`. With Bluetooth cleanly blocked (Scenarios A/B), `ttyHS0` becomes `suspended/auto` and the QUP UART vote disappears as expected.
- **WLAN / WPSS:** `17110040.qcom,wcn7750` continuously reports runtime PM suspend/resume cycles (probe: 212 resume = 212 suspend, 0 errors; `CNSS Runtime PM state = SUSPENDED` between packets), while its interconnect votes remain `2 250 KB/s` avg / up to `2 188 800 KB/s` peak on `xm_pcie3`/`qnm_pcie`/`llcc_mc`/`ebi`; `qrtr_ws` ~1.2 events/s and `qcom_rx_wakelock` ~0.4 events/s; WLAN CE IRQs ~9/s. With `qcom_stats` loaded, **WPSS sleep residency is ~79 % of wall time** during associated idle (41 entries / 914 008 084 ticks in 60 s), i.e. WPSS itself sleeps between traffic, while APSS stays awake.
- **ADSP:** `remoteproc0` running; ADSP LPM counter ~99.9 % of wall ticks; ADSP interconnect votes are 0/0 (runtime DVFS handled in firmware); not removable because battery telemetry depends on it.
- **Clocks/regulators still on:** USB/UFS PHY GDSCs (`gcc_usb30_prim_gdsc`, `gcc_usb3_phy_gdsc`, `gcc_ufs_mem_phy_gdsc`), `gcc_qupv3_wrap*`, `gcc_gpu_gemnoc_gfx_clk`, `gcc_disp_hf_axi_clk`, `gcc_boot_rom_ahb_clk`, `tcsr_usb*_clkref_en`, `ufs_phy_*`, `sleep_clk` (32 kHz), `xo_board` (76.8 MHz); PMIC rails for WLAN/BT (`pmxr2230_s1/s2/s3`, `pm_v6g_l2/l3`, `pm_v8f_s8_level`, etc.). UFS runtime PM is `suspended` but its PHY GDSC remains on; GPU GDSCs/GMU/SMMU are `off-0`/`suspended`; KGSL is `active` at Linux runtime-PM level with 2 users while idle at 264 MHz (vendor KGSL does not expose generic runtime status).
- **IRQ / wakeup after DPMS Off:** mainly `arch_timer` (~50/s), WLAN CE (~9/s), `ipcc_0` (~1.8/s), `hfi` (~1.4/s), `apps_rsc-drv-2` (~1.2/s). Display/touch (`xiaomi_tp`, `gpi_dma`, display) IRQs drop out. PM QoS: all CPU `pm_qos_resume_latency_us=0`; USB `pm_qos_latency=0x3a9b1118`, `qos_req_state=0`. No explicit userspace CPU-latency or bus vote was found changing with DPMS Off.

## 4. `qcom_lpm` initialization and controlled experiment

### 4.1 Exact vendor driver semantics

Source checked from the vendor GPL tree (`research/yupeilinux/src/yupei/drivers/cpuidle/governors/qcom-lpm.c`, `qcom-lpm.h`, `qcom-lpm-sysfs.c`, `qcom-cluster-lpm.c`):

- Module registers cpuidle governor **`qcom-cpu-lpm`** with **rating 50**; mainline `menu` has rating 30, so simply loading the module auto-switches the active governor (`cpuidle: using governor qcom-cpu-lpm`). The driver remains `psci_idle`; only the governor changes.
- `bool sleep_disabled = true;` is the **module default** (and `prediction_disabled = false`). In `lpm_disallowed()`:
  - `suspend_in_progress` → WFI only;
  - `!cpu_active(cpu)` → false (normal idle allowed);
  - **`sleep_disabled == true` → returns true → `lpm_disabled()` → `i=0` (WFI only)**;
  - WALT `sched_lpm_disallowed_time(cpu, &bias_time)` can also suppress deeper states and records a bias timer (10 ms).
- `lpm_select()` walks states from deepest to shallowest checking `states_usage[i].disable`, `latency_req < exit_latency` (aggregated PM QoS of that CPU's cpumask via `get_cpus_qos`), `target_residency_ns > duration_ns`, and prediction (`predicted` < target residency). It uses `tick_nohz_get_sleep_length()` and 5-sample history of residencies and IPI intervals; premature-exit and deviation prediction are active only when `prediction_disabled == 0`. No energy/cost model like `teo`/`menu`; it picks the deepest state that fits QoS+residency+prediction.
- `update_cpu_history()` is a no-op when `sleep_disabled || prediction_disabled`, so with the default `sleep_disabled=1` the governor does not learn history.
- `qcom-cluster-lpm` binds to DT `qcom,lpm-cluster-dev` and manages cluster/genpd state selection/prediction (`GENPD_FLAG_MIN_RESIDENCY`); sysfs exposes `/sys/devices/system/cpu/qcom_lpm/parameters/{sleep_disabled,prediction_disabled}` and `/sys/devices/system/cpu/qcom_lpm/cluster-pd/D{0,1,2}/disable` (all 0 at load).
- The module has **no `module_exit`**; after loading, `rmmod qcom_lpm` returns `Device or resource busy` even after switching back to `menu`. Full rollback requires a clean reboot.
- `sleep_disabled_store` uses `kstrtobool()`; `N`/`n`/`0` → `false` (deep states enabled), `Y`/`y`/`1` → `true` (WFI only). `prediction_disabled_store` uses the same bool parser; no stock HyperOS file writes it, so it remains default `0`.

### 4.2 Expected stock HyperOS initialization sequence

From the Global ROM vendor files (`research/yupeilinux/rom/`):

1. `vendor_boot` first-stage module load brings up `sched-walt`, `qcom_lpm`, cpufreq/DCVS/thermal/platform modules; `qcom_lpm` registers `qcom-cpu-lpm` as the active cpuidle governor.
2. `vendor/bin/init.kernel.post_boot.sh` → `init.kernel.post_boot-tuna.sh` → `init.kernel.post_boot-tuna_default_2_3_2_1.sh` runs on `sys.boot_completed=1`: sets CPUFreq governor `walt` on all four policies (with WALT tuning), `s2idle` to `/sys/power/mem_sleep`, and:
   - line 266: `echo N > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled` (bool false → enables deep idle);
3. `vendor/etc/init/hw/init.target.rc` (`on charger`, also covers charging boot path) line 670: `write /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled n` (same boolean false).
4. No stock rc/script writes `prediction_disabled` (searched 327 rc + vendor scripts), so prediction remains enabled. Userspace then sets WALT/uclamp/cpuset hints through perfmgr/power HAL; qcom_lpm stays loaded with deep sleep enabled.

Thus stock Android **does not run `qcom-cpu-lpm` with its default `sleep_disabled=1`**; it explicitly writes `N`/`n` after boot. Loading the module on Debian without that write reproduces the Checkpoint 5.3 default (WFI-only) state, not the stock configuration.

### 4.3 Controlled experiment (separate, documented rollback)

Kept `psci_idle` driver, display off, Wi-Fi associated + idle Logi mouse, USB connected, CPUFreq `performance`, `qcom_stats` loaded for telemetry. Raw: `evidence/phase5.6_qcom_lpm_*`, `evidence/phase5.6_lpm_*`.

Experiment conditions (B state): display DPMS Off, Wi-Fi associated (`power_save: on`), Bluetooth cleanly blocked and `ttyHS0` `suspended/auto`, USB-NCM connected, CPUFreq `performance`, CPUIdle driver `psci_idle`, ADSP running, `qcom_stats` loaded. Raw: `evidence/phase5.6_qcom_lpm_*`, `evidence/phase5.6_lpm_*`, `evidence/phase5.6_lpm_validate*`, `evidence/phase5.6_lpmval2_*`.

**Unmodified module default (`sleep_disabled=1`):** loading `qcom_lpm` auto-switched `current_governor=qcom-cpu-lpm`; readback showed `sleep_disabled=1`, `prediction_disabled=0`, `cluster-pd/D{0,1,2}/disable=0`. In a 60 s run (`evidence/phase5.6_qcom_lpm_default_sleep_disabled1.json`) CPUIdle collapsed to WFI: cpu0 state0 **99.95 %**, cpu7 state0 **99.54 %**, state1/state2 usage 0; APSS RPMh counter stayed 0. Measured net battery discharge **652.6 mW** (single 60 s run; note `ttyHS0` was still `active/on` in that run because of the BT-detach quirk, adding UART load; same caveat applies to the original sleep_disabled=0 triple below). This confirms the 5.3 finding that default `sleep_disabled=1` blocks deep states and raises consumption.

**Controlled change `sleep_disabled=0` (stock HyperOS value: `N`/`n`):** In the original same-session triple (UART still active/on) net battery discharge was 102.9 / 148.4 / 95.5 mW (mean discharge 115.6 ± 28.6 mW; mean_all 84.8/148.4/77.6 = 103.6 mW; some intervals showed tiny negative charging current because VBUS offset), while the APSS RPMh counter advanced 1047–1117 entries/min with duration 911–919e6 ticks (~79–80 % of 60 s). A clean validation (`scripts/phase56_lpm_validate2.sh`, BT service stopped, `ttyHS0=suspended/auto`, `hci=0`, Wi-Fi associated, display off) directly compared `menu` vs `qcom-cpu-lpm` in the same session/state:

| Configuration (clean validation2, same B state) | Runs net battery discharge (mW) | Mean ± SD (mW) | mean_all (mW) | CPU0 state2 / CPU7 state2 | APSS RPMh Δcount / Δduration / % of wall | IRQ/s |
|---|---|---:|---:|---|---|---:|
| `psci_idle` + `menu` (baseline) | 280.8 / 308.2 / 273.4 | **287.5 ± 18.3** | 287.5 | 98.5 % / 94.3 % | **0 / 0 / 0 %** | 53.5 |
| `psci_idle` + `qcom-cpu-lpm`, `sleep_disabled=0`, `prediction_disabled=0` | 167.5 / 119.5 / 118.3 | **135.1 ± 28.1** | 96.8 | 99.1–99.3 % / 84.5–85.9 % | **1079–1092 / 918–931e6 / ~79–81 %** | 90.0 |

- **Result:** `qcom_lpm` with the stock setting `sleep_disabled=0` gives a **large, repeatable reduction** in net battery discharge under identical USB-attached conditions: **287.5 → 135.1 mW** (mean discharge, −152.4 mW / −53 %; mean_all 96.8 mW due VBUS-offset samples), across 3 validation runs plus 3 earlier runs. Crucially, the firmware RPMh **APSS** counter changes from **exactly 0** under `menu` to **~1079–1117 entries/min and ~79–81 % duration** under `qcom_lpm+sleep_disabled=0`. CPUIdle state2 residency alone was already ~98–99 % on cpu0 under `menu`, yet APSS stayed 0: this is direct evidence that `menu` CPUIdle residency is **not** equivalent to platform sleep, and that `qcom_lpm` + `qcom-cluster-lpm` enables a genuine SoC/APSS low-power state reported by firmware. APSS counter still is not system suspend (`suspend_stats` remained 0; APSS counter increments per cluster/platform low-power entry while awake; ~18 entries/s), and DDR/AOSD/CXSD counters remain 0.
- **Caveats:** (1) USB was attached with UCSI online=1, so battery gauge reports net current offset by VBUS (some intervals in sleep_disabled=0 show small negative/charging current, hence `mean_discharge` vs `mean_all` differ); the untethered absolute mW with `qcom_lpm` was not measured in this checkpoint and should be verified in 5.7/5.8. (2) BT disabled was tested for clean validation; functional regression testing of BT HID/audio/touch/GPU under `qcom_lpm` is not exhaustive (display/Wi-Fi/systemd stayed healthy, 0 failed units, Wi-Fi association retained). (3) The noisy first validation (`phase5.6_lpm_validate_*`, where restarting `bluetooth-up` unblocked BT and caused an attach retry storm with ~600 IRQ/s) still showed the same direction (menu 548.2 → qcom_lpm 442.0 mW) but is not used as primary evidence.
- **Disposition:** `qcom_lpm` with `sleep_disabled=0` is the **only tested configuration that demonstrates SoC-level APSS low-power residency and a large measured energy saving without observed functional regression**. Per constraints, it was **not permanently baked into the immutable v22 artifact** in this checkpoint; the exact activation sequence (load `qcom_lpm`, write `0` to `sleep_disabled`; optionally keep default `prediction_disabled=0`) and rollback are documented for adoption in a future rootfs/profile (5.8), with follow-up untethered + full HID/functional regression validation. After the experiment the module was left loaded only until clean reboot.

Rollback: (1) `echo 1 > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled`; (2) `echo menu > /sys/devices/system/cpu/cpuidle/current_governor`; (3) `rmmod qcom_lpm` fails (`Device or resource busy`, no `module_exit`) — verified; (4) clean reboot to the archived v22 rootfs restores pristine state (`qcom_lpm` absent, `current_governor=menu`, `/sys/devices/system/cpu/qcom_lpm` absent), verified after final reboot.

Rollback: (1) write `1` to `sleep_disabled`; (2) write `menu` to `/sys/devices/system/cpu/cpuidle/current_governor`; (3) `rmmod qcom_lpm` fails with `Device or resource busy` (no module_exit); (4) clean reboot to the archived v22 rootfs restores pristine state (module absent, `current_governor=menu`, `/sys/devices/system/cpu/qcom_lpm` absent). **qcom_lpm is not adopted** unless its measured result shows a clear, reproducible gain without regressions.

## 5. Platform sleep telemetry recovery

### 5.1 `qcom_cpuss_sleep_stats` EINVAL (root cause)

DT node `/sys/firmware/devicetree/base/soc/cpuss-sleep-stats@17800054` has:
- `compatible = "qcom,cpuss-sleep-stats"` (matches v1 driver, NOT v4 — no `qcom,cpuss-sleep-stats-v4` node exists on this device);
- `num-cpus = <8>`;
- all expected `reg`/`reg-names`: `seq_lpm_cntr_cfg_cpu0..7` at `0x17800054/…/0x17870054` (size 4), `l3_seq_lpm_cntr_cfg` at `0x178a0098`, `apss_seq_mem_base` at `0x178c0000` (size `0x10000`).

The v1 probe validates resources and `num-cpus` (all valid), then calls `qcom_scm_io_readl()` on `seq_lpm_cntr_cfg_cpu*`, APSS residency config (`0x178c0000 + 0xc004 + 4*cpu`), `l3_seq_lpm_cntr_cfg`, and `0x178c0000 + 0xc030`. `qcom_cpuss_read_lpm_and_residency_cfg_information()` returns `-EINVAL` if any of those SCM IO reads fail; probe then fails with `probe of 17800054.cpuss-sleep-stats failed with error -22`. This is therefore an **SCM IO-read rejection/unavailability on this boot**, not a missing DT property. `qcom_cpuss_sleep_stats_v4.ko` loads harmlessly but has no matching DT node (we did not force-bind it). Neither provides CPUSS residency here.

### 5.2 `qcom_stats` / RPMh v4 — recovered platform counters

`qcom_stats.ko` (`vendor_dlkm`, depends on `qcom_aoss`, `smem`, `mi_power`, all loaded) probes DT `sram@c3f0000` compatible `qcom,rpmh-stats-v4` with `ss-name = "modem","wpss","adsp","adsp_island","cdsp","apss"`. Loading it did not require DT or firmware change and exposed `/sys/kernel/debug/qcom_stats/`:

```
adsp, adsp_island, aosd, apss, cdsp, cxsd, ddr, ddr_stats, island_stats, modem, wpss
```

Observed format:
```
Count: <n>
Last Entered At: <raw tick>
Last Exited At: <raw tick>
Accumulated Duration: <raw ticks>
```
`ddr_stats` shows `LPM 1..4` counts/durations and `ddr_stats: Freq update failed.` on this boot.

Observed counter behaviour with 5 s sampling over a 60 s display-off B-state run (`evidence/phase5.6_B_qcom_stats_check.json`):
- `adsp`: Δcount **62**, Δduration **1 151 050 566** ticks; `adsp` in `subsystem_sleep_state` matched (`Δcount 62`, `Δduration 1 151 056 424`), confirming the two interfaces read the same RPMh data.
- `wpss`: Δcount **41**, Δduration **914 008 084** ticks.
- `apss`, `aosd`, `cxsd`, `ddr`, `adsp_island`: all Δcount 0, Δduration 0 while awake.
- `modem` and `cdsp` files were empty (radio/modem subsystem absent/offline; CDSP offline).
- **Units:** raw `Accumulated Duration` is **not µs**. Δduration / wall time = 1 151 205 234 / 60 s = **19.187 M ticks/s** ⇒ empirically ~**19.2 MHz sleep-clock ticks** (32-bit wrap not observed; `Last Entered/Exited At` also raw ticks). `Count` increments ~1/s for ADSP (approx. one entry per second in this boot) and ~0.68/s for WPSS; raw counts are firmware-maintained and should be treated as relative residency only. `ddr_stats` `Duration (ticks)` uses the same style; counts are zero while awake.
- Limitations: `apss` counter only advances on APSS deep sleep (system suspend), which was **not** tested in 5.6; while awake it stays 0 and therefore cannot distinguish APSS retention/rail collapse from normal awake idle. `ddr`/`aosd`/`cxsd` stayed 0. No RPMh per-rail state list or AO/DDR low-power substate counters were readable beyond these. `qcom_stats.ko` is not loaded by the Phase 4 filtered loader, so stock v22 lacks this telemetry unless explicitly loaded (runtime, reversible).

### 5.3 `adsp_sleepmon` independent probe

Loading `adsp_sleepmon.ko` (deps already loaded: `qcom_q6v5_pas`, `smem`, `rproc_qcom_common`; DT `/soc/adsp-sleepmon`, compatible `qcom,adsp-sleepmon`, `qcom,rproc-handle`, `wait_time_lpm/lpi=45`) probed successfully: `ADSP sleep monitor probe called`, `Received ADSP version 0x2`, and created `/sys/kernel/debug/adspsleepmon/{master_stats,adsp_panic_state,read_adsp_panic_state,read_panic_state}`. `master_stats` showed:
- `sysMon stats`: Core clock 1 497 600 kHz? (value `1497600`), Ab/Ib votes 15 000 000 bytes, Sleep latency 0xFFFFFFFF;
- `DSPPM stats`: Version 1, active clients 3 (pid 4), Sleep latency 0xFFFFFFFF;
- `LPM stats`: Count 914, Accumulated Duration 69 201 274 667 (same tick units as RPMh; matches `subsystem_sleep_state` ADSP count/duration within read skew);
- `LPI stats`: Count 0, duration 0;
- `adsp_panic_state` = 0; panic/SSR policies all disabled (`read_panic_state`: LPM and LPI panics disabled, SSR disabled).
Module unloaded cleanly (`rmmod adsp_sleepmon` succeeded); debugfs directory removed. Its `master_stats` show path fetches DSPPM/SysMon over GLINK (may wake ADSP), so default `yupei-power-report` does not read it each interval (`--adsp-sleepmon` opt-in only). It does **not** expose APSS/SoC residency.

### 5.4 What Android exposes vs Debian

- Stock HyperOS loads `qcom_lpm` and writes `sleep_disabled=N`; it also loads `qcom_stats`/`qcom_cpuss_sleep_stats_v4` per its module set and has system suspend via `mem_sleep=s2idle` (see `HYPEROS_COMPARISON.md`). On stock Android, `qcom_stats` (RPMh v4 shared memory) is the relevant SoC/subsystem sleep interface; `adsp_sleepmon` is present for ADSP sleep/lpi issue monitoring.
- Debian v22's filtered loader did not load `qcom_stats` or `qcom_lpm`; default `psci_idle`+`menu` is functional and deep CPUIdle works, but RPMh/APSS/DDR residency counters require loading `qcom_stats` (now validated). `qcom_cpuss_sleep_stats` remains unusable due to SCM IO read rejection; `adsp_sleepmon` works.
- **Unverified:** APSS deep-sleep/power-collapse residency, DDR/AOSD/CXSD low-power entry, and any claim that display-off awake idle equals SoC power collapse. `apss`/`ddr` counters being zero while awake explicitly show they are not being entered during Checkpoint 5.6 awake-idle measurements.

## 6. Remote processor dependencies (ADSP, CDSP, WPSS)

- ADSP (`3000000.remoteproc-adsp`, firmware `adsp.mdt` + `adsp_dtb.mdt`) is running and kept running for battery gauge telemetry; its dependency is intact.
- WPSS (`97000000.remoteproc-wpss`, `wcn7750/wpss.mdt`) is running for Wi-Fi/BT; untouched.
- CDSP (`32300000.remoteproc-cdsp`, `qcom,tuna-cdsp-pas`, `cdsp.mdt` + `cdsp_dtb.mdt` + `cdspr.jsn` present in `/vendor/firmware_mnt/image`, not linked in `/lib/firmware`): platform driver `qcom_q6v5_pas` is bound; boot dmesg had `Direct firmware load for cdsp.mdt failed with error -2` and `sync_state() pending due to 32300000.remoteproc-cdsp` logged at 12.7 s by `qnoc-tuna`/`rpmh-regulator` providers along with ADSP (ADSP resolved after ADSP boot at 63.8 s; CDSP remained offline). Stock Android has CDSP firmware available, `vendor.qti.cdsprpc-service.rc` (`vendor.cdsprpcd`), `vendor.qti.smp2p.rc` enabling `smp2p-cdsp` wakeup, and `qcom_q6v5_pas` auto-boot behavior at probe; no userspace daemon is required just to boot the remoteproc. Current CDSP interconnect votes are 0/0.

CDSP start/stop experiment (B state: display off, Wi-Fi associated, BT disabled, USB connected, `qcom_stats` loaded; 3×60 s before and during, 1×60 s after stop; raw `evidence/phase5.6_cdsp_*`):

| Phase | Runs (mW) | Mean ± SD | Notes |
|---|---|---|---|
| CDSP offline baseline | 246.82 / 228.05 / 232.02 | **235.6 ± 9.9 mW** | same B state as standalone 238.1 ± 9.2 mW |
| CDSP running (`remoteproc1=running`) | 245.49 / 267.50 / 279.36 | **264.1 ± 17.2 mW** | nominal +28.5 mW; high variance / upward drift across the 3 runs |
| After stop + symlink removal | 256.02 | 256.0 mW (1 run) | state verified `offline`, 0 CDSP firmware symlinks; residual drift not fully settled |

- Firmware: all `cdsp.*`, `cdsp_dtb.*`, `cdspr.jsn` present in `/vendor/firmware_mnt/image`; temporary `/lib/firmware` symlinks were created and removed. `echo start > /sys/class/remoteproc/remoteproc1/state` booted `cdsp.mdt` cleanly (`remote processor 32300000.remoteproc-cdsp is now up`), and no ADSP/WPSS/Wi-Fi regression occurred (`failed_units=0`, systemd running, ADSP/WPSS stayed running).
- Resource votes: interconnect clients `32300000.remoteproc-cdsp` stayed **0/0** before, while running, and after stop; no new sync_state resolution appeared in dmesg; `qcom_stats/cdsp` remained empty (no CDSP sleep counters populated). Starting CDSP therefore **did not release any observed interconnect/regulator sync_state vote or resource vote**.
- Power: no reduction; nominal mean rose ~28.5 mW while running, but the effect is not statistically clean (run SD 10–17 mW, upward drift, single post-stop run still elevated at 256 mW). It is clear there is **no idle-power benefit** to starting CDSP in this Debian configuration; the direction is a cost (plus extra firmware memory footprint), so CDSP is **kept offline**. This conclusion is limited to the awake screen-off B state (no system suspend); no remote processor state was changed in the accepted baseline.


Rollback procedure (executed by script and verified): `echo stop > /sys/class/remoteproc/remoteproc1/state`, wait `offline`, remove only the temporary `/lib/firmware/cdsp*` and `/lib/firmware/cdspr.jsn` symlinks, verify `/sys/class/remoteproc/remoteproc1/state=offline` and qcom_stats `cdsp` empty; ADSP/WPSS/Wi-Fi/BT remain untouched. If firmware boot ever hangs, the recovery is a clean fastboot boot of the archived v22 image (no partition writes).

## 7. Controlled energy scenarios

Common method: display DPMS Off, CPUFreq `performance` unless noted, CPUIdle `psci_idle`+`menu` unless noted, ADSP running + gauge telemetry, `qcom_stats` loaded for C/D/F/E (A/B USB-on main runs were before `qcom_stats` discovery; B qcom_stats check and E cover the same states with it), 60 s stabilization, 3 × 60 s runs, 5 s sampling; detached device-side capture (no host traffic during sampling). USB "disconnected" in E is a runtime **gadget UDC unbind** (`echo "" > /sys/kernel/config/usb_gadget/g1/UDC`), which removes the USB data link from the host; the cable/charger path stays physically attached. This is distinguished from physically unplugging the cable (not done).

### 7.1 Results table (display DPMS Off in every scenario)

| Scenario | Conditions (all: display off, USB connected for A–D/F, CPUFreq performance unless noted) | Runs (mW) | Mean ± SD (mW) | CPU % | IRQ/s | Wake ev/s | GPU |
|---|---|---:|---:|---:|---:|---:|---|
| **A** | Wi‑Fi disconnected, BT disabled, USB attached | 239.1 / 258.9 / 231.2 | **243.1 ± 14.3** | 0.050 | 41.5 | 0.00 | 0 % @ 264 MHz |
| **B** | Wi‑Fi associated, BT disabled, USB attached | 235.4 / 230.5 / 248.3 | **238.1 ± 9.2** | 0.073 | 53.3 | 1.06 | 0 % @ 264 MHz |
| **B + qcom_stats check** | same B state, one 60 s check after loading qcom_stats | 238.9 | **238.9** | 0.070 | 55.5 | 1.18 | 0 % @ 264 MHz |
| **C** | Wi‑Fi disconnected, BT enabled + idle Logi M196 HID, USB attached | 258.1 / 267.6 / 265.6 | **263.8 ± 5.0** | 0.050 | 42.0 | 0.00 | 0 % @ 264 MHz |
| **D** | Wi‑Fi associated, BT enabled + idle Logi HID, USB attached | 257.0 / 289.0 / 266.6 | **270.9 ± 16.4** | 0.070 | 54.3 | 1.04 | 0 % @ 264 MHz |
| **F — performance** | B state (Wi‑Fi associated, BT disabled), 60 s ×3 after 20 s settle | 270.1 / 305.9 / 283.6 | **286.5 ± 18.0** | 0.063 | 52.4 | 1.02 | 0 % @ 264 MHz |
| **F — schedutil** | B state | 252.2 / 257.4 / 256.1 | **255.3 ± 2.7** | 0.140 | 55.3 | 1.00 | 0 % @ 264 MHz |
| **F — walt** | B state | 244.3 / 255.1 / 236.1 | **245.2 ± 9.5** | 0.240 | 58.3 | 1.02 | 0 % @ 264 MHz |
| **E — A** | display off, Wi‑Fi disconnected, BT disabled, **USB physically unplugged** | 615.5 / 606.3 / 588.3 | **603.4 ± 13.8** | 0.043 | 30.3 | 0.00 | 0 % @ 264 MHz |
| **E — B** | display off, Wi‑Fi associated, BT disabled, **USB physically unplugged** | 631.9 / 654.0 / 616.5 | **634.1 ± 18.9** | 0.070 | 46.0 | 1.12 | 0 % @ 264 MHz |
| **E — C** | display off, Wi‑Fi disconnected, BT enabled + idle HID, **USB physically unplugged** | 659.7 / 675.6 / 664.7 | **666.6 ± 8.1** | 0.053 | 34.1 | 0.00 | 0 % @ 264 MHz |
| **E — D** | display off, Wi‑Fi associated, BT enabled + idle HID, **USB physically unplugged** | 723.3 / 694.9 / 716.3 | **711.5 ± 14.8** | 0.063 | 45.8 | 1.10 | 0 % @ 264 MHz |

All runs: 12 intervals of 5 s per 60 s run; battery discharge power from `xm_power/fg_master` (`V×I/1e6`, positive = discharge); ADSP running; `qcom_stats` loaded for C/D/F; `systemd running`, 0 failed units; thermal maxima ~57–59 °C at screen-off (battery temp 32–34 °C), 66.4 °C screen-on.

Platform/subsystem sleep counters (per 60 s, raw RPMh ticks; 1 s wall = 19.2e6 raw ticks for the sleeping subsystem):
| Scenario | APSS (count/dur) | ADSP count / Δduration / % of wall | WPSS count / Δduration / % of wall | DDR / AOSD / CXSD |
|---|---|---|---|---|
| A/B | 0 / 0 | ~60–62 / ~1.151e9 / **~99.9 %** | B: 41 / 914e6 / **~79.3 %** (A: no qcom_stats loaded) | 0 / 0 / 0 |
| C | 0 / 0 | ~60 / ~1.151e9 / ~99.9 % | 0 / 1.152e9 / **~100 %** (radio off, stays asleep) | 0 / 0 / 0 |
| D | 0 / 0 | ~62 / ~1.151e9 / ~99.9 % | 41 / 931e6 / **~80.8 %** | 0 / 0 / 0 |
| F | 0 / 0 | ~62 / ~1.151e9 / ~99.9 % | ~39–41 / ~0.90–0.95e9 / ~78–82 % | 0 / 0 / 0 |
| E (physical unplug) | 0 / 0 | ~1.151e9 / ~99.9 % | A/C ~1.152e9/~100 %; B 877e6/~76.1 %; D 940e6/~81.6 % | 0 / 0 / 0 |

Important: APSS, DDR, AOSD and CXSD counters stay **0** throughout awake screen-off idle; there is **no SoC/APSS platform power collapse** in these scenarios. ADSP and WPSS residency are subsystem-level RPMh counters, not APSS sleep.

### 7.2 Observations

- **Untethered battery basis (Scenario E, physical USB unplug) — target not met:** with USB connected, battery discharge (net gauge current) is 238–271 mW for B/D, but physically unplugging the cable raises it to **634.1 ± 18.9 mW (E‑B)** and **711.5 ± 14.8 mW (E‑D)**. The ~360 mW step is accompanied by `external_power` changing True→False, battery current rising from ~60–102 mA to ~157–185 mA, USB controller becoming runtime `suspended` (usage 0), USB interconnect votes dropping to 0 and IRQ rate falling by ~10–12/s. Since USB-connected runs have UCSI online=1 even without a bound charger driver, the consistent explanation is that USB VBUS offsets part of the system load while attached and the battery gauge only reports net battery current; the physical-unplug E numbers are the true untethered battery draw. **Therefore the experimental <300 mW target is NOT achieved for untethered awake idle with Wi‑Fi associated (~0.63–0.71 W), and USB-attached net-battery readings must not be presented as total system consumption.** Bringing battery current closer to total would require suspend (5.7) or reducing the awake floor (ADSP telemetry/vendor logging, USB/UART, WPSS background); a USB power meter would be needed to measure total VBUS+battery power precisely.
- **USB-attached A–D (net battery current):** 238–271 mW; display DPMS Off removes ~2.31 W vs screen-on; remaining floor includes VBUS-offset net battery + ADSP gauge polling + vendor PowerDet/xiaomi_power + WPSS beacons/DHCP/IPv6 + clocks/rails. These numbers are valid for **net battery discharge while attached**, not total system power.
- **Wi‑Fi association (untethered E):** B−A = **+30.7 mW**; D−C = **+44.9 mW** (~31–45 mW real cost on battery, SD 8–19 mW). Under USB-attached runs the same contrasts were −5.0 mW and +7.1 mW (masked by VBUS offset/noise). Association adds ~16 IRQ/s untethered (A 30.3→B 46.0), ~1.1 wake events/s (`qrtr_ws`, `qcom_rx_wakelock`), and drops WPSS sleep from ~100 % (radio off) to ~76–82 % (877–940e6 ticks/min; ~40 sleep entries/min). Wi‑Fi stays associated with `power_save: on`, CNSS runtime PM suspended between packets, 0 suspend errors.
- **Bluetooth idle HID (untethered E):** C−A = **+63.2 mW**; D−B = **+77.4 mW** (~63–77 mW real cost on battery). With BT enabled, `ttyHS0/control=on` and `qup2` UART votes/wake lock stay active; the HID connection adds BLE interval traffic. BT disabled via clean rfkill detach removes the UART active state (`suspended/auto`, QUP vote gone). Under USB-attached runs the apparent deltas were smaller (+20.7/+32.6 mW) due to VBUS/noise. No UART autosuspend was attempted.
- **CPUFreq/F governors (screen-off B state):** performance 286.5 ± 18.0, schedutil 255.3 ± 2.7, walt 245.2 ± 9.5 mW. Dynamic governors show lower mean and fewer high-power interval spikes; walt keeps all policies at 480/364.8 MHz (~100 % min-OPP residency) and stays coolest (~38 °C max zone vs 58 °C under performance), at the cost of higher CPU utilisation (0.24 % vs 0.06 %) due to stretched work; schedutil still sits at max on policy0 ~60 %/policy2 ~35 % of idle intervals. Earlier B (performance) measured 238.1 mW in a quieter window, showing background burst variability of ±20–50 mW; F was a clean same-state sweep with BT disabled and no HID. No governor is committed here (5.8 profile decision; prior screen-on responsiveness probe in 5.3 found walt worse short-burst D-Bus latency and schedutil closer to performance).
- **GPU:** 0 % busy at 264 MHz in every run; GMU/GX/SMMU/CX GDSCs off/suspended; no GPU fault. `reset_count` drifted upward (e.g. 1092→1200 across the session) with no dmesg KGSL errors; semantics still unverified.
- **CPUIdle:** `psci_idle` + `menu`, all states enabled; cpu0 state2 ~99–100 %, cpu7 state2 ~93–95 % screen-off; wake-up entries ~2/s (cpu0) and ~25/s (cpu7); deep CPUIdle residency does **not** prove SoC collapse.
- **E soft-UDC ablation (superseded as "USB disconnected", retained as raw evidence `phase5.6_EsoftUDC_*`):** clearing `/sys/kernel/config/usb_gadget/g1/UDC` with the cable still attached detached the gadget host-side (`state=not attached`, `usb0 down`) but **`a600000.ssusb`/`a600000.dwc3` stayed runtime `active`** (usage 1) with controller interconnect votes still present; A 259.3 ± 9.4 mW, B 306.0 ± 34.5 mW (higher than USB-attached baseline, within/above drift + background traffic). A logical gadget unbind is therefore **not** equivalent to physical USB disconnect; Scenario E was repeated with a real cable unplug (below).
- **CDSP:** see §6; no idle-power/vote benefit.
- **F invalid runs:** the first F attempt (`phase5.6_F_initial_mixedhid_*`) was discarded because the BLE mouse disconnected between the performance and schedutil/walt blocks; a second attempt was discarded because display blanking had not been re-applied after the CDSP cleanup (`bl_power=0`). Both remain labelled raw traces; only the final B-state run (`phase5.6_F_display_off_bt_off_*`, conditions verified `bl_power=4`, `hci=0`, `wifi link=1`) is used.

- **Physical-E run provenance:** autonomous device-side script (`scripts/phase56_usb_physical_session.sh`), sequence C→D→A→B, cable physically unplugged after `READY_UNPLUG` (`udc=not attached`, `carrier=0`); conditions verified `display bl_power=4`, correct radio/BT state and `usb runtime=suspended usage=0` for all four scenarios; raw evidence `evidence/phase5.6_E_*`, session log `evidence/phase5.6_usb_phys_session.log`. Wi-Fi/BT/display were restored afterward; USB cable was reconnected by the user and UDC returned to `configured` with UCSI online=1.


## 8. Before/after comparison and rollback

| Change / experiment | Before | After | Result / rollback |
|---|---|---|---|
| Display ON (120 Hz, br307) → DPMS Off (Wi-Fi+BT+USB attached) | 2622.5 mW net battery (60 s) | 309.9 mW net battery (60 s) | −2312.6 mW (−88 %); display path suspended; rollback `unblank` verified |
| USB attached (net battery) → **physical USB unplug** (E) | A/B/C/D: 243.1 / 238.1 / 263.8 / 270.9 mW | E_A/B/C/D: 603.4 / 634.1 / 666.6 / 711.5 mW | ~+360 mW step from VBUS offset disappearing; USB runtime `suspended`, votes 0, IRQ −10–12/s; **untethered awake idle 0.60–0.71 W (target <300 mW not met)**; rollback replug |
| Soft UDC unbind vs attached | A 243.1 / B 238.1 mW | EsoftUDC A 259.3 / B 306.0 mW | USB controller stayed active; **not** equivalent to unplug; reattach UDC |
| Wi‑Fi off → associated (untethered E) | E_A 603.4 / E_C 666.6 mW | E_B 634.1 / E_D 711.5 mW | **+30.7 / +44.9 mW**; WPSS RPMh sleep ~100 %→~76–82 %; preserve power_save on |
| BT off → enabled + idle HID (untethered E) | E_A 603.4 / E_B 634.1 mW | E_C 666.6 / E_D 711.5 mW | **+63.2 / +77.4 mW**; UART `control=on` kept; rollback rfkill clean detach |
| `qcom_stats` off → loaded | B baseline 238.1 ±9.2 mW | B check 238.9 mW (1 run) | no measurable overhead; unlocks RPMh counters; rollback `rmmod` verified |
| CDSP offline → running | 235.6 ±9.9 mW | 264.1 ±17.2 mW (nominal +28.5), stop 256.0 | no resource votes released, no power benefit; keep offline; stop + unlink verified |
| CPUFreq governor sweep (screen-off, B state) | menu+performance 286.5 ±18.0 mW (F) / 287.5 ±18.3 (validation2) | schedutil 255.3 ±2.7; walt 245.2 ±9.5 | dynamic governors lower mean/spikes/temp; not committed (5.8 candidate) |
| `qcom_lpm` default `sleep_disabled=1` | menu 287.5 mW / APSS 0 | 652.6 mW net battery (WFI 99.9 %, APSS 0; UART-active caveat) | rejected; default blocks deep idle |
| **`qcom_lpm` `sleep_disabled=0`** | menu 287.5 ±18.3 mW; APSS 0; CPU0 state2 98.5 % | **135.1 ±28.1 mW** net battery (mean_all 96.8); **APSS 1079–1092/min, 918–931e6 ticks (~79–81 %)**; CPU0 state2 99.1–99.3 % | **-152.4 mW / -53 % net battery + firmware APSS residency**; not baked into v22; rollback to `menu` + reboot verified |
| Final clean reboot | qcom_lpm/qcom_stats loaded, sleep_disabled experiments active | v22 clean: systemd `running`, 0 failed, `qcom_lpm`/`qcom_stats` absent, governor `menu`, kernel `6.6.118-4k #20`, host rootfs sha256 `d25ce048…c3a` unchanged | PASS baseline preservation |

All runtime changes were individually reversible; full rollback table is in `POWER_BLOCKERS.md §4`. Hardware behaviour after reboot verified: display on (`bl_power=0`), hci0 present, `ttyHS0/control=on`, systemd running, 0 failed units; Wi‑Fi profile present (connection is user/NetworkManager policy, no baseline regression).



## 9. Conclusions / Checkpoint 5.6 verdict

1. **CPUIdle ≠ SoC sleep, proven with firmware counters:** `menu` shows ~98–99 % deep CPUIdle residency on cpu0 while the RPMh **APSS** counter stays exactly 0; `qcom_lpm` + `sleep_disabled=0` raises APSS RPMh residency to ~79–81 % (~1079–1112 entries/min) and lowers net battery discharge from 287.5 ± 18.3 mW to 135.1 ± 28.1 mW under identical screen-off B-state conditions (6 total runs across two sessions; mean_all 96.8 mW). APSS counter is not system suspend; `suspend_stats` stayed 0 and DDR/AOSD/CXSD counters 0.
2. **No untethered <300 mW claim:** physical USB unplug (E) is authoritative for battery-only draw: E_A 603.4 ± 13.8, E_B 634.1 ± 18.9, E_C 666.6 ± 8.1, E_D 711.5 ± 14.8 mW. USB-attached net-battery numbers (238–271 mW for B/D) are offset by ~360 mW of USB VBUS power; the experimental <300 mW untethered target is **not met** in awake idle with Wi‑Fi associated. Display DPMS Off saves ~2.31 W under identical USB conditions; association costs ~31–45 mW and idle BLE HID ~63–77 mW untethered.
3. **Qualcomm platform telemetry recovered:** loading stock `qcom_stats.ko` exposes DT `qcom,rpmh-stats-v4` counters in `/sys/kernel/debug/qcom_stats/*` (apss/adsp/adsp_island/modem/wpss/cdsp/aosd/cxsd/ddr/ddr_stats); raw duration units are ~19.2 MHz sleep-clock ticks (empirically verified), APSS/DDR/AOSD/CXSD stay 0 in awake menu idle, ADSP ~99.9 % LPM, WPSS ~100 % radio-off vs ~76–82 % associated. `adsp_sleepmon` probes/unloads cleanly and mirrors ADSP LPM counters (LPI 0, panic/SSR disabled), but is intrusive per-read. `qcom_cpuss_sleep_stats` still fails EINVAL due to SCM IO read rejection with a valid DT node; v4 has no matching node and was not force-bound.
4. **qcom_lpm validated as a major, reversible lever, not baked into v22:** exact vendor driver semantics and stock HyperOS initialization (`sleep_disabled=N/n`) were confirmed; default `sleep_disabled=1` is WFI-only and costly (652.6 mW in test with caveat), while `sleep_disabled=0` reproduces stock behavior and yields the APSS residency / power gain above. Because the v22 artifact is immutable and BT-HID/untethered regression coverage is incomplete, adoption is recommended for the next rootfs/profile (5.8) with the documented rollback (write 1, switch `menu`, clean reboot; `rmmod` fails by design).
5. **CDSP kept offline:** temporary firmware symlinks + `remoteproc1` start booted cleanly and stopped/rolled back cleanly, but released no interconnect/sync_state votes (0/0 before/during/after, no new sync_state resolution) and showed no power benefit (nominal +28.5 mW, high variance); ADSP/WPSS remain operational.
6. **Blockers documented:** USB NCM/controller, telnet/monitoring, GENI UART/BLE HID, WPSS background traffic, ADSP/gauge telemetry, clocks/rails, interconnect votes, periodic timers, GPU reset_count semantics; no thermal/battery safeguard disabled; no partition/firmware/DT/KMI changes; final clean v22 reboot verified 0 failed units and KMI/kernel unchanged. **Checkpoint 5.7 suspend testing not started.**


## 10. Evidence index

- `evidence/phase5.6_display_on_snapshot.txt`, `phase5.6_display_off_snapshot.txt` — full raw sysfs/debugfs snapshots (display on/off, identical conditions).
- `evidence/phase5.6_display_on_report.json`, `phase5.6_display_off_report.json` — 60 s reference reports.
- `evidence/phase5.6_A_*`, `phase5.6_B_*`, `phase5.6_C_*`, `phase5.6_D_*`, `phase5.6_E_*`, `phase5.6_F_*` — raw scenario reports and `phase5.6_usb_on_*`/`phase5.6_usb_off_*` conditions/interconnect/genpd captures.
- `evidence/phase5.6_qcom_stats_probe.txt` — qcom_stats load/debugfs/RPMh counters probe; `phase5.6_adsp_sleepmon_probe.txt` — adsp_sleepmon probe.
- `evidence/phase5.6_cdsp_probe.txt`, `evidence/phase5.6_cdsp_*` — CDSP dependency and before/after experiment.
- `evidence/phase5.6_qcom_lpm_*`, `evidence/phase5.6_lpm_state_*.txt` — qcom_lpm default/controlled experiment and rollback state.
