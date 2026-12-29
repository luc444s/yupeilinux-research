# Phase 5.0 — Power Management, Deep Idle and Energy Efficiency

**Device:** Xiaomi Pad 8 (`yupei_global`, SM8735) · Debian 13 · GNOME native Wayland · Phase 3 kernel `6.6.118-4k #20` (KMI baseline unchanged).

**Official baseline (accepted by user 2026-12-18):** Phase 4.5 rootfs **v22** (SHA-256 `d25ce048fabc5add1683650c9d7e1ef95d765a85f840a448aeb1011f092ccf3a`, 636 711 832 bytes). v15 is not reconstructed. Immutable archive: `/mnt/no-tocar/yupei-archive-20261217/phase5.0/baseline/` (rootfs-v22.tar.gz, boot image, SHA256SUMS, ARTIFACT_STAT.txt, BASELINE_METADATA.json, phase4.0-build-metadata.tar.gz). No kernel changes have been made.

## Status

| Checkpoint | Status | Deliverables |
|---|---|---|
| 5.1 Hardware power-management inventory | **Drafted from live capture** (one device-boot sample, inventory of all subsystems) | `POWER_INVENTORY.md`, `evidence/inventory.txt`, raw debugfs dumps, `scripts/collect_inventory.sh` |
| 5.2 Reproducible power baseline | **In progress** — tool built, telemetry bootstrap validated, clean v22 Scenario 1 (2.58 W) and Scenario 2 (3.76 W at 20 % brightness) measured; Scenarios 3–8 pending | `scripts/yupei-power-report`, `scripts/bootstrap_telemetry.sh`, `POWER_BASELINE.md`, `evidence/baseline_screen_on_idle_clean.json`, `evidence/baseline_screen_on_brightness820.json` |
| 5.3 CPUIdle and scheduler optimization | **Comparison + qcom_lpm/qcom_cpuss investigation done** (no governor committed) | `CPU_IDLE.md`, `evidence/phase5.3_*`, `scripts/run_governor_comparison.py`, `scripts/responsiveness_probe.py` |
| 5.4 GPU, display and interconnect runtime PM | **First pass done** — safe blanking + 60 vs 120 Hz measured; deeper GPU workload/resume tests pending | `GPU_PM.md`, `scripts/yupei-display.py`, `evidence/phase5.4_*` |
| 5.5 Wi‑Fi, Bluetooth and peripheral PM | **First pass done** — Wi‑Fi associated + Logi M196 mouse measured; UART autosuspend rejected; clean rfkill cycles validated | `RADIO_PM.md`, `evidence/phase5.5_*`, `scripts/run_radio_measurements.py` |
| 5.6 SoC-level deep idle and power collapse | **Complete (pending review)** — `qcom_stats` RPMh telemetry recovered; display-on/off snapshots; scenarios A–F + physical-unplug E; CDSP + qcom_lpm controlled experiments | `SOC_SLEEP.md`, `POWER_BLOCKERS.md`, `HYPEROS_COMPARISON.md`, `evidence/phase5.6_*`, updated `scripts/yupei-power-report` (v1.1), `scripts/phase56_*` |
| 5.7 System suspend and resume | Not started | — |
| 5.8 Native power profiles | Not started | — |
| 5.9 Final regression testing and acceptance | Not started | — |

## Key findings so far

1. **CPUIdle works deeply** (`psci_idle` + `menu`, WFI + two cluster/platform states per CPU) and the system already spends most screen-on idle time in the deeper states — but all four CPUFreq policies are pinned to `performance` at max frequency by the kernel command line/rootfs defaults (`cpufreq.default_governor=performance`), so frequency scaling is not active.
2. **Battery telemetry is missing in the stock Phase 4.5 boot**: no populated `/sys/class/power_supply/battery`; `xiaomi_power` logs `get battery power supply failed`. Telemetry returns only after linking/booting stock ADSP firmware and loading the minimum Xiaomi fuel-gauge module closure (`xm_power/fg_master`). The full stock module set is present on disk (`/opt/yupei/mods/vendor_dlkm`), not loaded by the Phase 4 filtered loader.
3. **Vendor SoC sleep interfaces are thin**: `/sys/class/power_debug/subsystem_sleep_state` only supports `apss`/`adsp`; RPMh sleep debugfs is absent; `/sys/kernel/debug/sleep_time` is empty; `suspend_stats` is all zero. `qcom_lpm.ko`, `qcom_cpuss_sleep_stats*.ko`, `adsp_sleepmon.ko` exist in the stock vendor modules but are not loaded (candidates for 5.3/5.6 investigation, compatibility unverified).
4. **Clean baseline (v22, USB connected, Wi‑Fi unassociated):** Scenario 1 (screen on, brightness 307/4095, 120 Hz) mean battery discharge **2.58 W** over 60 s (12×5 s), CPU 0.33 %, GPU 0 % @ 264 MHz, 372 IRQs/s, wakeups ~0/s; Scenario 2 at brightness 820/4095 (20 %) **3.76 W** (+1.18 W). Full conditions/caveats are in `POWER_BASELINE.md`.
5. Safe display blanking is solved through Mutter `DisplayConfig.PowerSaveMode` (`scripts/yupei-display.py blank/unblank`) and refresh switching through `ApplyMonitorsConfig` (60/120 Hz). Screen-off awake baseline measured (~0.32–0.70 W, still USB-connected). Scenarios 1–4 and 6 now measured (Wi‑Fi associated + BT mouse connected: 3132 mW screen-on, 628 mW blanked/awake with both radios staying up).
6. **Wi‑Fi/BT PM (5.5):** Wi‑Fi powersave `on` and CNSS runtime PM work (SUSPENDED, 0 errors, association survives extended idle). BT mouse Logi M196 works; **GENI UART `control=auto` after init causes HCI tx timeouts and is rejected** — keep `on` while attached. Clean rfkill block (≥6 s wait) → unblock reinitializes Orne correctly; mouse may need explicit reconnect.
7. **SoC deep idle / platform telemetry (5.6):** `qcom_stats.ko` is the missing RPMh-stats-v4 driver (`sram@c3f0000` DT node `qcom,rpmh-stats-v4`): loading it exposes `/sys/kernel/debug/qcom_stats/{apss,adsp,adsp_island,modem,wpss,cdsp,aosd,cxsd,ddr,ddr_stats}`; duration units empirically ~19.2 MHz sleep-clock ticks. Under `psci_idle`+`menu`, CPU0 shows 98–99 % CPUIdle state2 but the **APSS RPMh counter stays 0**; `qcom_lpm` with stock `sleep_disabled=0` (HyperOS writes `N`/`n`) raises APSS to ~1079–1112 entries/min and ~79–81 % duration and cuts net battery discharge from 287.5 ± 18.3 mW to 135.1 ± 28.1 mW (mean_all 96.8 mW) in a clean same-state screen-off validation (6 runs total across 2 sessions). Default `sleep_disabled=1` is WFI-only and costly (652.6 mW, UART-active caveat). Not baked into immutable v22; rollback documented (`sleep_disabled=1`, governor `menu`, clean reboot; `rmmod` EBUSY).
8. **Untethered power reality (5.6):** physical USB unplug (autonomous Scenario E) gives battery discharge **E_A 603.4 ± 13.8, E_B 634.1 ± 18.9, E_C 666.6 ± 8.1, E_D 711.5 ± 14.8 mW**. USB-attached net-battery readings (A–D 238–271 mW) are offset by ~360 mW of USB VBUS power while UCSI is online; **the <300 mW untethered awake-idle target is NOT met** (Wi‑Fi association +30–45 mW, idle BLE HID +63–77 mW on battery). Display DPMS Off saves ~2.31 W vs screen-on under identical attached conditions.
9. **Telemetry/doc fixes:** `qcom_cpuss_sleep_stats` EINVAL is an SCM IO-read failure (DT node/resources valid, v4 has no matching node); `adsp_sleepmon` probes cleanly (ADSP LPM mirrors RPMh, LPI 0, panic/SSR disabled) but its read is intrusive; `qcom_lpm` default/validation results, CDSP start/stop (no votes released, no benefit, kept offline), and stock Android live read-only comparison are documented. Final clean reboot verified v22/systemd running/0 failed/KMI unchanged.

## Layout

```
phases/phase5.0/
  README.md
  POWER_INVENTORY.md      Checkpoint 5.1
  POWER_BASELINE.md       Checkpoint 5.2 (in progress)
  CPU_IDLE.md             Checkpoint 5.3
  GPU_PM.md               Checkpoint 5.4 (first pass)
  RADIO_PM.md             Checkpoint 5.5 (first pass)
  SOC_SLEEP.md            Checkpoint 5.6
  POWER_BLOCKERS.md       Checkpoint 5.6
  HYPEROS_COMPARISON.md   Checkpoint 5.6
  CHANGELOG.md
  scripts/
    yupei-power-report     interval power/PM reporter (Python 3, JSON)
    bootstrap_telemetry.sh non-persistent ADSP + battery-gauge telemetry bootstrap
    yupei-display.py       safe Mutter DisplayConfig blank/unblank + 60/120 Hz switch
    run_governor_comparison.py, responsiveness_probe.py, run_display_5_4.py
    phase56_device_lib.sh, phase56_device_session.sh   device state control + scenarios
    phase56_usb_physical_session.sh                    autonomous physical-unplug Scenario E
    phase56_probe_qcom_stats.sh, phase56_probe_cdsp.sh device probes
    phase56_cdsp_experiment.sh, phase56_qcom_lpm_experiment.sh, phase56_lpm_validate*.sh
    phase56_remote.py, phase56_collect_evidence.py, phase56_summarize.py, phase56_android_capture.sh
    collect_inventory.sh   read-only inventory collector
    yupei_remote.py        telnet helper used for host-driven captures
  evidence/                raw captures (no credentials/keys)
  patches/                 (empty — no kernel changes yet)
```

No Android partitions were written; no kernel/KMI or module signing changes were made. All vendor modules loaded during the investigation were stock modules from `/opt/yupei/mods`; changes were runtime-only in the RAM rootfs.
