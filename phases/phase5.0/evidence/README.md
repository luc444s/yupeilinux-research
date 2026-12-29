# Evidence notes

Captured during Phase 5.0 Checkpoints 5.1/5.2 on the Xiaomi Pad 8 (`yupei`) via the USB-NCM console.

- Device-side clock was at `2026-04-14` UTC during capture (RTC not synced); host date was 2026-12-18. Durations are derived from `time.monotonic()`, not wall clock.
- Rootfs at capture time was the Phase 4.5 **v22** build (`d25ce048…c3a`), not the v15 artifact named in the Phase 5 brief.
- Raw console text files may include root prompt echoes and a trailing sentinel line from the capture helper; JSON reports are clean.
- No credentials, signing keys, private material or personal identifiers are stored in these captures. Redaction not otherwise needed beyond sysfs/kernel logs.

Files:

| File | Description |
|---|---|
| `inventory.txt` | Full read-only 5.1 inventory from `scripts/collect_inventory.sh` (sanitized NULs). |
| `proc_modules.txt` | `/proc/modules` at capture (251+ loaded modules). |
| `clk_summary.txt` | Full `/sys/kernel/debug/clk/clk_summary`. |
| `regulator_summary.txt` | Full `/sys/kernel/debug/regulator/regulator_summary`. |
| `interconnect_summary.txt` | Full `/sys/kernel/debug/interconnect/interconnect_summary`. |
| `wakeup_sources.txt` | Full `/sys/kernel/debug/wakeup_sources` snapshot. |
| `interrupts.txt` | Full `/proc/interrupts` snapshot. |
| `thermal_zones.txt`, `thermal_cooling.txt` | All thermal zones and cooling devices. |
| `kgsl_clock_stats.txt` | KGSL lifetime clock stats + available frequencies. |
| `adspboot.txt`, `adspboot2.txt` | ADSP remoteproc bring-up (first failure: missing `adsp_dtb.mdt`; then success with symlinks). |
| `battload.txt`, `battload2.txt`, `battload3.txt` | Battery-gauge module loading experiments; shows `fg_master` exposure and zeroed `power_supply/battery`. |
| `baseline_screen_on_idle.json` | Raw 8×5 s `yupei-power-report` output for Scenario 1 (see `POWER_BASELINE.md` for conditions and caveats). |

## Checkpoint 5.6 evidence (`phase5.6_*`)

- `phase5.6_display_on_snapshot.txt`, `phase5.6_display_off_snapshot.txt`, `phase5.6_display_on_report.json`, `phase5.6_display_off_report.json` — identical-condition display enabled/DPMS Off snapshots and 60 s reports.
- `phase5.6_A_*`, `phase5.6_B_*`, `phase5.6_C_*`, `phase5.6_D_*` (+ `phase5.6_usb_on_*` conditions/interconnect/genpd, `phase5.6_B_qcom_stats_check.json`) — USB-attached screen-off scenarios and qcom_stats overhead check.
- `phase5.6_F_display_off_bt_off_*` (+ `phase5.6_fbt2_*`) — final clean screen-off governor sweep; `phase5.6_F_initial_mixedhid_*` — discarded attempt (mouse disconnected between governors).
- `phase5.6_E_A_*` … `phase5.6_E_D_*` (+ `phase5.6_E_conditions_*`, interconnect/genpd) — autonomous Scenario E with physical USB unplug; `phase5.6_EsoftUDC_*` — soft gadget-unbind ablation (not equivalent).
- `phase5.6_qcom_stats_probe.txt`, `phase5.6_adsp_sleepmon_probe.txt` — RPMh telemetry and ADSP sleepmon probes; `phase5.6_charge_state_diag.txt` — charger/UCSI diagnostic.
- `phase5.6_cdsp_*` — CDSP before/running/after-stop experiment, conditions, interconnect, dmesg.
- `phase5.6_qcom_lpm_*`, `phase5.6_lpm_*`, `phase5.6_lpm_validate*`, `phase5.6_lpmval2_*` — qcom_lpm default/sleep_disabled0 experiment, noisy validation, clean validation2 state/APSS counters/rollback.
- `phase5.6_android_live_probe.txt`, `phase5.6_android_root_probe.txt`, `phase5.6_android_screen_off_capture.txt` — read-only Global ROM comparison capture (no Android partition writes).
- Device-side temporary session logs were cleared by the final clean reboot; the raw per-interval JSON reports, conditions and interconnect/genpd snapshots above are preserved.
