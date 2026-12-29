# Phase 5.0 — Checkpoint 5.2 — Reproducible power baseline

This document records the measurement tool, methodology, battery unit/sign validation, and the measurements actually captured so far. It separates **observed** data from **pending** scenarios; nothing below is extrapolated.

> **Status:** measurement infrastructure operational. Scenarios **1, 2 and 3** have completed captures on the official v22 baseline; Scenarios 4–8 still require physical interaction (Wi‑Fi association, Bluetooth peripheral, interactive workload, and Checkpoint 5.7 suspend prerequisites). The tablet was recovered cleanly via `adb reboot bootloader` → `fastboot boot` after an unexpected USB drop.

## 1. Artifacts

| Artifact | Purpose |
|---|---|
| `scripts/yupei-power-report` | Standalone Python 3 interval power monitor for the device (no external dependencies). Writes schema `yupei-power-report/1` JSON. Default 30 s / 5 s interval; refuses intervals < 2 s unless `--no-sleep`. |
| `scripts/bootstrap_telemetry.sh` | Non-persistent runtime bootstrap: symlinks stock ADSP firmware into `/lib/firmware`, loads the minimal stock Xiaomi battery-gauge module closure, starts `remoteproc0` (ADSP), waits for `/sys/class/xm_power/fg_master/vbatt`. Writes no partition. |
| `scripts/collect_inventory.sh` | Read-only Checkpoint 5.1 inventory collector (source of `evidence/inventory.txt`). |
| `scripts/yupei_remote.py` | Helper used during bring-up to upload/run scripts over the USB-NCM telnet console. |
| `evidence/baseline_screen_on_idle.json` | Full raw JSON of the first baseline capture (8 × 5 s intervals, 40 s). |
| `evidence/adspboot*.txt`, `evidence/battload*.txt` | Raw logs of the ADSP/battery telemetry bring-up experiments. |
| `evidence/*` | Raw sysfs/debugfs snapshots listed in §8. |

`yupei-power-report` is **not yet installed into a rootfs**; it is executed directly from the repository during Phase 5 verification. Deployment into the generated Phase 5 rootfs is deferred until the baseline is complete and the v15/v22 baseline question is resolved.

## 2. Tool behaviour and measurement methodology

`yupei-power-report --scenario NAME --duration 40 --interval 5 --compact`:

1. Discovers capabilities once (systemd state, cpuidle driver/governor, cpufreq drivers/governors, GPU/KGSL, display modes/backlight, remoteproc, SoC-sleep interfaces, available PM QoS paths, battery source).
2. Takes an initial snapshot (counters, battery, CPU/GPU/display, thermal zones, remote processors, runtime PM status).
3. Repeats snapshots every `interval` seconds for `duration` seconds (default 30 s at 5 s). Minimum interval 2 s is enforced so the monitor does not pin the CPU awake.
4. For every interval, computes **deltas** from the previous sample: per-CPU utilisation (`/proc/stat`), cpuidle usage/time per state per CPU (µs → ms and % of wall time), wakeup-source event/wakeup deltas, per-IRQ deltas, SoC subsystem sleep deltas; point-in-time values for battery, GPU, display, runtime PM, thermal.
5. Aggregates a summary: mean/min/max battery discharge power, mean current/voltage/SoC/temp, CPU utilisation and frequency means, cpuidle mean/max residency and total entry counts per CPU/state, wakeups/s, IRQs/s, GPU busy/frequency means, display refresh/brightness, SoC sleep deltas, thermal maxima.

Design choices that limit perturbation:

- Polling interval default 5 s; all sysfs reads are plain opens, no daemon, no high-frequency timer.
- Static `fg_master` attributes (`rm`, `design_capacity`, `soh`, `cyclecount`) are read once per run; only `vbatt`, `ibatt`, `rsoc`, `temp` are sampled per interval, because every `fg_master` read invokes the gauge sysfs show handler (which wakes ADSP/PMIC work).
- `--no-battery` skips all battery sysfs reads for monitor-overhead/wakeup tests.
- GPU power/runtime PM is read from `gpu_busy_percentage` + devfreq; KGSL reports `power/runtime_status=unsupported`.
- Display active mode/refresh is parsed from `/sys/kernel/debug/dri/0/state` (`crtc-0`, active mode); brightness from panel0-backlight.
- The monitor does **not** write any sysfs setting, does not charge/discharge the device, and does not toggle radios.

### 2.1 Battery source and unit/sign validation

Unmodified Phase 4.5 boot has **no populated battery power supply**:

- `/sys/class/power_supply/` initially contained no battery entry; `xiaomi_power` logs `pm_get_batt_current_now: get battery power supply failed` every ~30 s.
- Loading `mca_business_battery_comp.ko` creates `/sys/class/power_supply/battery` but all fields are zero/`Unknown` without the full charge/fuel-gauge strategy stack, so the tool deliberately does not use it.
- Booting ADSP (`remoteproc0`) after linking `/vendor/firmware_mnt/image/adsp*` + `adsp_dtb.*` into `/lib/firmware`, then loading the minimal stock gauge module closure (`mca_qcom_battery_gauge` and its dependencies), exposes `/sys/class/xm_power/fg_master`:

| Attribute | Observed unit | Example observed value | Meaning |
|---|---|---|---|
| `vbatt` | mV | `4072`–`4094` | Battery voltage |
| `ibatt` | µA | `607000`–`709000` (idle), up to `1945000` under load | Battery current; **positive = discharging** while battery supplies the system |
| `rsoc` | % | `93`–`98` | Fuel-gauge relative state of charge |
| `temp` | 0.1 °C | `340` | 34.0 °C battery temperature |
| `rm` | µAh | `8941000` | Remaining capacity |
| `design_capacity` | mAh | `9405` | Design capacity |
| `soh`, `cyclecount` | %, count | `100`, `132` | Health / cycle count |

Power conversion used by the tool: `power_mW = vbatt[mV] * ibatt[uA] / 1e6`, positive = battery discharging. Observed while USB-NCM was connected only for data (UCSI `online=1`; no charging driver bound; strategy_fg log showed `plugin:0`): `ibatt` was positive and `power_mW` ≈ 2.5–2.9 W, consistent with the device running from battery. The charging branch (negative `ibatt`) is expected from the MCA driver convention (Arch `battery-guard` notes negative `current_now` while charging) but **has not yet been exercised in this Phase 5 rootfs** — it must be validated before using charging-current data.

`yupei-power-report` records `external_power` from UCSI (`POWER_SUPPLY_ONLINE`), `status` when a real battery power supply exists, and computes `charging` from the sign of battery power when status is unknown. Charging power is never counted as consumption: the summary reports `mean_discharge_mW` over positive samples and separately exposes `mean_all_mW`/valid sample count.

## 3. Baseline runs actually captured

Two controlled screen-on runs were captured on a **clean reboot** of the Phase 4.5 **v22** rootfs (host-assisted `fastboot boot`), after running `scripts/bootstrap_telemetry.sh` with the **minimal** stock battery-gauge module closure only. The earlier development run with extra experimental MCA modules (`evidence/baseline_screen_on_idle.json`, mean 2654.5 mW) is superseded by these clean runs and kept only as a trace.

Common conditions for §3.1 and §3.2:

- Rootfs: Phase 4.5 **v22** (SHA-256 `d25ce048…c3a`), official Phase 5.0 baseline (see §9).
- `systemd is-system-running = running`, 0 failed units.
- GNOME native Wayland session already running; DSI-1 connected/enabled; active mode `3200x2136x120vid` @ **120 Hz**.
- Wi‑Fi: **not associated** (`wlan0` down; `iw dev wlan0 link` = Not connected); Bluetooth `hci0` present/unblocked with no peripheral.
- USB: **connected** (USB-NCM to host) throughout; `telnet` monitoring active; `a600000.ssusb` runtime PM active.
- CPUFreq: all four policies on `performance` at max frequency; CPUIdle `psci_idle` + `menu`, three states per CPU.
- ADSP `remoteproc0` running for battery telemetry (`bootstrap_telemetry.sh`); no other experimental MCA modules loaded.
- Device RTC clock in captures is `2026-04-14` UTC (unsynced); host date 2026-12-18.

### 3.1 Scenario 1 — GNOME desktop idle, screen on (completed)

**Label:** `clean_v22_gnome_idle_screen_on_br307_usb_connected_wifi_down_settled`
**Raw JSON:** `evidence/baseline_screen_on_idle_clean.json` (12 intervals × 5 s = **60 s**, device timestamps `19:40:xx`–`19:41:xx` device time).
**Brightness:** `307` / `4095` (~7.5 %), `bl_power=0`.
**Uptime at start:** ~3.5 min after boot (GNOME/background startup settled).

| Metric | Observed value |
|---|---|
| Battery discharge power | **mean 2579.7 mW**, min 2411.8 mW, max 2761.5 mW (12/12 samples valid, all discharging) |
| Battery voltage | mean 4073.25 mV |
| Battery current | mean 633.3 mA (positive = discharge) |
| Battery SoC / temp | 92 % (constant during run); 34.0 °C |
| CPU utilisation | mean **0.33 %** |
| CPU frequencies | all cores pinned at policy max: cpu0-1 2016 MHz, cpu2-4 3014 MHz, cpu5-6 2803 MHz, cpu7 3206 MHz |
| CPUIdle residency (mean over intervals) | cpu0: WFI 0.51 %, `gold-cluster0-c` **89.52 %** (max 92.13 %); cpu7: WFI 25.11 %, `gold-plus-c3` 14.01 %, `gold-plus-clust` **59.99 %** (max 61.67 %) |
| CPUIdle entry count over 60 s | cpu0 state2 13 609 entries; cpu7 state2 4 798 entries (full per-state deltas in JSON) |
| GPU | `gpu_busy_percentage` **0 %** in every interval; devfreq **264 MHz** (minimum); governor `msm-adreno-tz`; `power/runtime_status=unsupported` |
| Display | active `3200x2136x120vid` @ **120 Hz**; brightness 307/4095; `bl_power=0` |
| Wakeup-source events | mean **0.0 events/s** (no source delta observed in this quiet window) |
| Interrupts | mean **372.1 IRQs/s** |
| SoC sleep counters | `apss`: count 0/duration 0; `adsp`: **+65 events, +1 150 720 251 raw duration units**; `adsp_island`: 0; other subsystems unsupported |
| Thermal maxima | cpu-2-0-1 **66.0 °C**, cpu-2-0-0 53.2 °C, cpu-2-0-2 52.8 °C, cpuss-0-0 47.7 °C, GPU/ddr ~42–43 °C |

Earlier development run (`evidence/baseline_screen_on_idle.json`, same conditions but with extra experimental MCA modules loaded, 40 s × 5 s): mean 2654.5 mW (min 2476.0, max 2890.6), 393.5 IRQs/s — consistent within ~3 % and confirming the steady-state power is ~2.6 W under these conditions.

### 3.2 Scenario 2 — GNOME idle, standardized low brightness (completed)

**Label:** `gnome_idle_screen_on_brightness_820_20pct_usb_connected_wifi_down`
**Raw JSON:** `evidence/baseline_screen_on_brightness820.json` (12 intervals × 5 s = **60 s**).
**Action:** wrote `820` to `/sys/class/backlight/panel0-backlight/brightness` (20 % of 4095) before the run; restored `307` afterwards. Screen on, same USB/Wi‑Fi/Bluetooth/telemetry conditions as §3.1.

| Metric | Observed value |
|---|---|
| Brightness | **820 / 4095** (20.0 %), verified (`display_brightness=[820]`) |
| Battery discharge power | **mean 3763.6 mW**, min 3632.3 mW, max 4022.4 mW (12/12 discharging) |
| Battery voltage / current | mean 4063.7 mV / 926.2 mA |
| Battery SoC / temp | 91.6 % mean; 34.0 °C |
| CPU utilisation | mean 0.31 % (same pinned max frequencies) |
| Display refresh | 120 Hz |
| GPU | 0 % busy, 264 MHz |
| Interrupts | mean 368.9 IRQs/s |
| SoC sleep | `adsp` +66 events / +1 150 680 687 raw duration units; `apss` 0 |
| Thermal maxima | cpu-2-0-1 66.0 °C, cpu-2-0-0 53.2 °C, cpu-2-0-2 52.8 °C |

**Comparison (same boot, same workload, only brightness changed):** raising backlight from raw 307 (7.5 %) to 820 (20.0 %) increased mean battery discharge from 2579.7 mW to 3763.6 mW — **+1183.9 mW (+45.9 %)** for +513 raw brightness steps. Display/backlight is the dominant screen-on load in this baseline; CPU is essentially idle throughout.

### 3.3 Interpretation (what is evidence, what is not)

- **Confirmed (observed):** with CPUFreq pinned to max, the device still enters the deeper CPUIdle cluster/platform states for ~90 % of the time on cpu0 and ~74 % of the combined non-WFI time on cpu7; GPU idles at its minimum 264 MHz and 0 % busy; display stays at 120 Hz; screen-on idle draw is ~2.58 W at low brightness and ~3.76 W at 20 % brightness with USB-NCM active, Wi‑Fi unassociated, and telemetry monitoring.
- **Not confirmed:** SoC-wide deep sleep / platform power collapse. `subsystem_sleep_state` exposes only `apss` (0 while awake) and `adsp`; `sleep_time` has no rows; RPMh sleep stats are missing; `suspend_stats` is all zeros. The `apss` count of 0 is expected while awake, not evidence of platform sleep.
- **Not tested:** screen off, Wi‑Fi associated idle, Bluetooth peripheral idle, interactive workload, suspend. Effect of governor/WALT/`qcom_lpm`/display refresh/GPU idle policies belongs to Checkpoints 5.3–5.8.

## 4. Monitor/transport impact (must be accounted for in all comparisons)

- **USB-NCM host link is active** for every host-driven test: `a600000.ssusb` runtime PM is `active`, and `PowerDet` logs active wake locks `a600000.ssusb` and `898000.qcom,qup_uart`. This is not representative of an unplugged tablet; a USB-disconnected run is required for final idle/suspend numbers.
- **Monitor itself:** each 5 s sample reads CPUIdle/cpufreq sysfs, thermal zones, wakeup_sources/interrupts, and (unless `--no-battery`) four `fg_master` files. `fg_master` reads invoke the battery gauge show path and therefore wake ADSP/PMIC communication. The initial baseline included ADSP sleep-counter deltas (+88 events/40 s) consistent with the gauge/monitor activity. For overhead comparison, use `--no-battery` (no battery reads) and/or longer intervals (10–30 s) in final tests.
- **ADSP telemetry side effect:** booting ADSP makes a remote processor active (`remoteproc0 running`) and adds its own sleep-state activity; the unmodified Phase 4.5 boot had ADSP offline but also had **no battery telemetry at all**. Final baseline/regression must report both states or bake a justified telemetry profile into the Phase 5 rootfs.
- **Charging:** never report charging current as system consumption. In this capture UCSI reports USB online, but no charger driver was bound; battery current was positive (discharging). The tool reports signed battery power and excludes negative/charging samples from `mean_discharge_mW`.

## 5. Known measurement limitations

1. **Baseline resolved:** v22 (SHA `d25ce048…c3a`, 636 711 832 bytes) is the official Phase 5.0 baseline by user decision; v15 is not reconstructed. v22 artifact + boot image + build metadata are preserved read-only in `/mnt/no-tocar/yupei-archive-20261217/phase5.0/baseline/`.
2. **Battery class unavailable in stock Phase 4 state:** without the runtime telemetry bootstrap, there is no `/sys/class/power_supply/battery`; `yupei-power-report` reports `battery_source: null` and warns. Measurements requiring battery power need the ADSP+gauge bootstrap (or a later Phase 5 rootfs service that provides it and is then part of the tested baseline).
3. **Cluster cpuidle residency can exceed 100 %** on some non-primary CPUs because the vendor cpuidle time counters are per-state aggregates that include cluster/domain residency and hotplug/accounting effects; compare relative changes and entry counts, not absolute wall-time shares, until validated in 5.3.
4. **GPU runtime PM is unsupported** in KGSL; GPU idle evidence is limited to `gpu_busy_percentage`, devfreq frequency, GDSC/genpd state and lifetime `gpu_clock_stats`. There is no per-interval GPU residency counter exposed.
5. **SoC sleep statistics are incomplete** (`subsystem_sleep_state` partial, no RPMh/APSS deep-sleep substate accounting, `sleep_time` empty). Checkpoint 5.6 will evaluate `qcom_cpuss_sleep_stats_v4`, `adsp_sleepmon`, Android-side stats, and suspend counters.
6. **Capture clock:** device timestamps show `2026-04-14` (device RTC is not synchronized; host date is 2026-12-18). Timestamps in JSON are device-local UTC; duration/deltas are from `time.monotonic()`.

## 6. Controlled test scenarios (Checkpoint 5.2 matrix)

| # | Scenario | Status | Notes / required action |
|---|---|---|---|
| 1 | GNOME desktop idle, screen on | **Measured (clean v22, preliminary baseline)** | 60 s × 5 s: 2579.7 mW at brightness 307/4095, 120 Hz, USB connected, Wi‑Fi down; repeat on v15 artifact still pending. |
| 2 | GNOME idle, standardized low brightness | **Measured (clean v22)** | 60 s × 5 s at brightness 820/4095 (20 %): 3763.6 mW. |
| 3 | Screen off, system awake | **Measured (v22)** | Safe blanking via Mutter `DisplayConfig.PowerSaveMode=3` (`scripts/yupei-display.py blank`, CRTC active=0, `bl_power=4`); 2×30 s: 703.7 mW then 323.6 mW (steady; high variance from background WLAN scans/USB-NCM). Restored with `unblank`; 5 blank/unblank cycles verified (`GPU_PM.md`). |
| 4 | Screen off, Wi‑Fi connected | **Measured (v22)** | Wi‑Fi associated (5 GHz 160 MHz HE, power_save on) + screen blanked via Mutter, 2×60 s: 683.5 / 572.9 mW; association retained after each run (`RADIO_PM.md`). |
| 5 | Screen off, Wi‑Fi + Bluetooth disabled | **Pending** | `rfkill block wifi/bluetooth` or driver disable; confirm both soft-blocked; screen off. |
| 6 | Screen off, Bluetooth connected to idle peripheral | **Measured (v22)** | Logi M196 LE mouse connected/idle + Wi‑Fi associated + screen blanked: same 2×60 s runs; mouse stayed connected after each run (`RADIO_PM.md`). UART must stay `control=on`. |
| 7 | Interactive desktop usage | **Pending** | Scripted or manual workload (window drag, typing, web/video) with the same monitor; needs a reproducible workload description. |
| 8 | System suspend | **Pending** | Not attempted before Checkpoint 5.7 prerequisites (wakeup source + recovery plan). `mem_sleep=deep` is advertised; `suspend_stats` all 0. |

For every scenario: run both **USB disconnected** (autonomous run over a pre-scheduled background job, retrieve later) and **USB connected** (control link) where possible; document charging state, Wi‑Fi association, brightness, refresh rate and background services.

## 7. Device connectivity history / current state

During the first session the tablet dropped off USB (`usb 1-2: device descriptor read/64, error -71`, `unable to enumerate USB device`; `usb0` disappeared). It subsequently reappeared in **Android** (`adb` serial `33449f2c`); no Android partition was written by this work. With user permission to reboot, it was returned to Debian non-destructively via `adb reboot bootloader` → `fastboot boot /tmp/opencode/kbuild/analysis/phase3.0/boot-p30-ram4.img` while the host served the v22 `rootfs.tar.gz` on port 8000. **Current state:** Debian v22 booted cleanly (`systemd running`, 0 failed units), minimal telemetry bootstrapped (`bootstrap_telemetry.sh`), and Scenarios 1 and 2 captured (§3). The tablet RTC reads `2026-04-14` while host date is `2026-12-18`; durations rely on `time.monotonic()`.

## 8. Evidence index (redaction)

All evidence is sysfs/debugfs/kernel logs; no credentials, signing keys, private material, or personal data are present. Host paths and device hostname `yupei` are retained as operational identifiers. Raw capture files may contain console prompts/echo artifacts; the JSON reports are clean machine-readable data.

- `evidence/inventory.txt` — full 5.1 inventory console capture
- `evidence/inventory_raw` is not kept (binary NULs sanitized into `inventory.txt`)
- `evidence/clk_summary.txt`, `regulator_summary.txt`, `interconnect_summary.txt` — complete kernel summaries
- `evidence/wakeup_sources.txt`, `interrupts.txt` — complete snapshots
- `evidence/thermal_zones.txt`, `thermal_cooling.txt` — all 49 zones / 44 cooling devices
- `evidence/proc_modules.txt` — loaded module list at capture
- `evidence/kgsl_clock_stats.txt` — lifetimes in ms per GPU frequency (11 entries, matching available_frequencies list; order note: observed values increase toward the low-frequency end, i.e. file order is low→high frequency, whereas `gpu_available_frequencies` is high→low — UNVERIFIED order, do not map to power levels until checked)
- `evidence/adspboot.txt`, `adspboot2.txt`, `battload*.txt` — raw bring-up experiments (ADSP firmware symlinks, battery module closure, zeroed power_supply/battery finding)
- `evidence/baseline_screen_on_idle_clean.json` — clean v22 Scenario 1, 12 intervals × 5 s (authoritative preliminary baseline)
- `evidence/baseline_screen_on_brightness820.json` — clean v22 Scenario 2, 12 intervals × 5 s at brightness 820/4095
- `evidence/baseline_screen_on_idle.json` — earlier development Scenario 1 with extra experimental MCA modules loaded (trace only)

## 9. Open items before Checkpoint 5.2 can be signed off

1. ~~Resolve v15 vs v22~~ **resolved:** official baseline is v22; artifact archived read-only with SHA-256/size/metadata.
2. ~~Clean reboot + minimal telemetry + Scenario 1 ≥60 s~~ **done on v22** (`evidence/baseline_screen_on_idle_clean.json`); still needs repeat with the v15 artifact once restored/rebuilt, and a `--no-battery` / 10–30 s-interval perturbation comparison.
3. Capture Scenarios 3–8 with documented conditions (needs screen-off mechanism + user actions for BT/Wi‑Fi/USB/suspend).
4. Validate charging sign with the charger stack (or document charging-only test separately; never mix charging current into discharge power).
5. Decide whether ADSP + battery gauge bootstrap becomes a Phase 5 rootfs service (recommended for observability, but must be evaluated for its own power cost in 5.6/5.9) or remains a measurement-only overlay.
