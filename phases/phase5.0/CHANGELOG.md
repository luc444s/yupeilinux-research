# Phase 5.0 changelog

## 2026-12-18 — Checkpoints 5.1 / 5.2 (initial)

### Added

- `phases/phase5.0/README.md`
- `phases/phase5.0/POWER_INVENTORY.md` — full 5.1 hardware/PM inventory from live device capture (CPUIdle/CPUFreq/WALT/energy model, PSCI/RPMh/AOSS/GDSC/interconnect/clock/regulator, remoteproc, KGSL, DRM/backlight, Wi‑Fi/BT, UFS/USB/touch/audio/sensors, wakeups/interrupts, battery).
- `phases/phase5.0/POWER_BASELINE.md` — 5.2 methodology, battery units/sign validation, preliminary Scenario 1 result, scenario matrix and pending actions.
- `phases/phase5.0/scripts/yupei-power-report` — dependency-free interval power monitor (JSON schema `yupei-power-report/1`).
- `phases/phase5.0/scripts/bootstrap_telemetry.sh` — runtime-only ADSP + minimal battery-gauge telemetry bootstrap.
- `phases/phase5.0/scripts/collect_inventory.sh`, `scripts/yupei_remote.py`.
- `phases/phase5.0/evidence/` — raw inventory/debugfs dumps, telemetry bring-up logs, `baseline_screen_on_idle.json`.

### Findings

- Unmodified Phase 4.5 boot lacked battery telemetry because ADSP was offline (`adsp.mdt` not linked into `/lib/firmware`) and the Xiaomi MCA battery-gauge closure was not loaded. Stock gauge closure + ADSP boot restores `xm_power/fg_master`.
- `power_supply/battery` only appears zeroed after loading `mca_business_battery_comp`; it is not usable without the full vendor charger stack.
- `qcom_lpm.ko`, `qcom_cpuss_sleep_stats*.ko`, `adsp_sleepmon.ko` are present in `/opt/yupei/mods/vendor_dlkm` but not loaded.
- Preliminary Scenario 1 (v22, screen on, brightness 307/4095, 120 Hz, USB connected, Wi‑Fi down): 2654.5 mW mean battery discharge over 40 s; CPU 0.34 %; all CPUs pinned to max frequency (`performance`); deep CPUIdle states heavily resident; GPU 0 % @ 264 MHz.

### Open / not done

- v15 vs v22 baseline artifact discrepancy (v15 tar not present on host).
- Scenarios 2–8 not captured (device dropped off USB; several need physical interaction).
- No kernel, rootfs service, profile or suspend changes yet. `patches/` intentionally empty.

### Update — clean v22 baseline

- Tablet returned cleanly via Android `adb reboot bootloader` → `fastboot boot boot-p30-ram4.img`; v22 rootfs booted, `systemctl is-system-running=running`, 0 failed units.
- Minimal telemetry bootstrap (`scripts/bootstrap_telemetry.sh`) brought ADSP up with only the stock battery-gauge module closure (257 modules total) and exposed `xm_power/fg_master` (`vbatt`, `ibatt`, `rsoc`, `temp`).
- Scenario 1 (60 s, brightness 307/4095, 120 Hz, USB connected, Wi‑Fi down): mean **2579.7 mW**, CPU 0.33 %, GPU 0 % @264 MHz, 372 IRQs/s → `evidence/baseline_screen_on_idle_clean.json`.
- Scenario 2 (60 s, brightness 820/4095 = 20 %): mean **3763.6 mW** (+1183.9 mW vs Scenario 1) → `evidence/baseline_screen_on_brightness820.json`.
- Found standalone GNOME session has no `gsd-power`; `idle-delay` does not blank the panel and ScreenSaver DBus call fails (`ScreenShield` ServiceUnknown) — screen-off baseline requires a DPMS/blank mechanism (5.4/TODO).

### Update — Checkpoint 5.3

- Preserved official baseline: `/mnt/no-tocar/yupei-archive-20261217/phase5.0/baseline/` (`rootfs-v22.tar.gz` SHA-256 `d25ce048…c3a`, size 636 711 832; boot image `d9c216f2…a4bc`; metadata).
- Tool now reports cpufreq frequency residency (`time_in_state` deltas, 10 ms ticks confirmed) and cpuidle states keyed by index (`state0/state1/state2`), never merging identically named vendor states.
- Governor comparison (4 governors × 3 runs × 30 s, identical conditions): performance 2687.0 mW; walt 2461.9 mW; schedutil 2487.0 mW; powersave 2509.4 mW. Responsiveness probe: performance D-Bus 6.8 ms/work 119 ms; schedutil 8.6/117 ms; walt 31.3/118 ms; powersave 35.4/1016 ms. No governor committed.
- `qcom_lpm`: loaded and investigated; deps `sched-walt`, DT `cluster-device` binding exists; load auto-switches governor to `qcom-cpu-lpm` with default `sleep_disabled=1`, collapsing all CPUs to WFI (99 %+) at 2940 mW; not adopted, `sleep_disabled` not forced. Rebooted clean to clear module.
- `qcom_cpuss_sleep_stats`: probe fails -22 on DT `qcom,cpuss-sleep-stats`; no stats files. `qcom_cpuss_sleep_stats_v4`: loads but no compatible DT node/stat files. Documented in `CPU_IDLE.md`; SoC-level deep idle still unproven.

### Update — Checkpoint 5.4 (first pass)

- Added `scripts/yupei-display.py`: safe blank/unblank via Mutter `DisplayConfig.PowerSaveMode` (3/0) and temporary refresh switch via `ApplyMonitorsConfig` (method=1).
- 60 Hz vs 120 Hz (3×30 s each, brightness 307/4095, performance governor, USB connected, Wi-Fi down): 2052.2 ± 42.3 mW vs 2627.9 ± 54.3 mW → **−575.7 mW (−21.9 %)** at 60 Hz with GPU still 264 MHz/0 % busy.
- Screen-off/awake with display blanked (CRTC off, `bl_power=4`): 703.7 mW then 323.6 mW steady (high variance, background scans/USB-NCM); unblank restores 120 Hz/307 brightness; 5 blank/unblank cycles verified, gnome-shell PID unchanged (12513), 0 failed units. Open item: KGSL `reset_count` rose 14→33 during the session (+7 over 5 blank cycles) without dmesg faults; needs semantics investigation.
- Documents: `CPU_IDLE.md`, `GPU_PM.md`; evidence `phase5.3_*`, `phase5.4_*`.

### Update — Checkpoint 5.5 (first pass)

- User connected Wi‑Fi and Logi M196 LE mouse; verified associated 5 GHz 160 MHz HE (`power_save: on`), CNSS runtime PM `SUSPENDED` (`resume_count=73/suspend_count=74`, 0 errors), mouse Connected/paired/bonded (`hidraw4`, battery reported 86–100 %).
- Measurements with both radios active: screen on 120 Hz/307/perf/USB → **3131.9 mW** (3014.1/3249.6), IRQ ~960/s, wakeups 0.68/s; blanked/awake → **628.2 mW** (683.5/572.9); Wi‑Fi association and BT mouse retained after every run.
- UART autosuspend test: `ttyHS0 control=auto` after init suspends UART and HCI commands time out (`0x2005`/`0x2041` failed -110) → **rejected**, restored `on`, HCI verified.
- rfkill cycles: 2 s block/unblock too short (HCI reset timeout `0x0c03 failed -110`); 6 s block → unblock cleanly re-initializes Orne (`QCA setup on UART is completed`), mouse required explicit `bluetoothctl connect` to restore HID. Default rfkill logic untouched.
- Added `RADIO_PM.md`, `scripts/run_radio_measurements.py`, `evidence/phase5.5_*`. No rootfs/kernel changes.

## 2026-12-18 — Checkpoint 5.6 (SoC deep idle and platform power collapse)

### Added
- `SOC_SLEEP.md`, `POWER_BLOCKERS.md`, `HYPEROS_COMPARISON.md`.
- `scripts/yupei-power-report` v1.1: parses `/sys/kernel/debug/qcom_stats/*` (RPMh subsystem counters + `ddr_stats`) per interval, `pm_qos` snapshot, full `subsystem_sleep_state` (`unsupported`/`NULL` lists, `cxvt`/`llcvt`/`ddrvt`), optional `--adsp-sleepmon` and `--interconnect`, capability reporting.
- `scripts/phase56_device_lib.sh`, `phase56_device_session.sh`, `phase56_usb_physical_session.sh`, `phase56_cdsp_experiment.sh`, `phase56_qcom_lpm_experiment.sh`, `phase56_lpm_validate{,2}.sh`, `phase56_probe_qcom_stats.sh`, `phase56_probe_cdsp.sh`, `phase56_remote.py`, `phase56_collect_evidence.py`, `phase56_summarize.py`, `phase56_android_capture.sh`.
- Raw evidence `evidence/phase5.6_*` (display on/off snapshots + reports, A–F runs, physical E, CDSP, qcom_lpm default/validation, qcom_stats/adsp_sleepmon probes, Android live/root/screen-off capture).

### Findings
- Display enabled vs DPMS Off (identical Wi‑Fi+BT+USB conditions): 2622.5 → 309.9 mW net battery (−88.2 %); display path suspended, USB/UART/WLAN/DCVS votes remain. Touch/GPIO IRQs disappear.
- Scenarios (display off, 3×60 s, 5 s sampling): USB-attached A 243.1 ±14.3, B 238.1 ±9.2, C 263.8 ±5.0, D 270.9 ±16.4 mW. Physical USB unplug E: A 603.4 ±13.8, B 634.1 ±18.9, C 666.6 ±8.1, D 711.5 ±14.8 mW → **untethered <300 mW target NOT met**; ~360 mW step from VBUS offset disappearing (UCSI online=1 while attached; gauge reports net battery current). Untethered Wi‑Fi association +30.7/+44.9 mW, idle BLE HID +63.2/+77.4 mW. Soft UDC unbind does not suspend controller (not equivalent to unplug).
- F screen-off B-state governor sweep: performance 286.5 ±18.0, schedutil 255.3 ±2.7, walt 245.2 ±9.5 mW (not committed; earlier mixed-HID/blanking-invalid attempts labelled and excluded).
- `qcom_stats.ko` probes DT `qcom,rpmh-stats-v4` and exposes RPMh counters (units ~19.2 MHz ticks); `adsp_sleepmon` probes/unloads cleanly (ADSP LPM matches RPMh; LPI 0; panics disabled); `qcom_cpuss_sleep_stats` EINVAL is SCM IO-read rejection with valid DT; v4 has no matching node.
- `qcom_lpm`: exact vendor semantics and HyperOS `sleep_disabled=N/n` init confirmed; default `sleep_disabled=1` WFI-only 652.6 mW (APSS 0, UART-active caveat); `sleep_disabled=0` clean validation2 → 135.1 ±28.1 mW net battery (mean_all 96.8) vs menu 287.5 ±18.3 mW, **APSS RPMh 1079–1092 entries/min / ~79–81 % vs 0** (6 runs total). Not baked into v22; rollback documented; `rmmod` EBUSY verified.
- CDSP: temporary firmware symlinks + start/stop clean; no interconnect/sync_state votes released (0/0), no power benefit (nominal +28.5 mW); kept offline.
- Live Global ROM read-only capture (Magisk root): `psci_idle`+`qcom-cpu-lpm` `sleep_disabled=0`/`prediction_disabled=0`, `walt` all policies with capped max freqs, 50 Hz mode, brightness 50, Wi‑Fi enabled/disconnected, BT ON/no HID, screen-off `Asleep` no wakelocks but USB charging −453 mA → no comparable discharge power; no preset copied.
- Final clean reboot: v22 host SHA unchanged, systemd `running`, 0 failed units, `qcom_lpm`/`qcom_stats` absent, governor `menu`, kernel `6.6.118-4k #20`, KMI untouched. No suspend (5.7) attempted; all runtime changes reversed.

