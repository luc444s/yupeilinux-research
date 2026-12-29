# Phase 5.0 — Checkpoint 5.3 — CPUIdle, CPUFreq and WALT investigation

**Device/rootfs:** Xiaomi Pad 8 (`yupei`), Debian 13, accepted Phase 4.5 **v22** rootfs, Phase 3 kernel `6.6.118-4k #20` (KMI untouched).
**Captured:** 2026-12-18 (device RTC `2026-04-13/14` UTC).
**Authoritative v22 baseline preserved at:** `/mnt/no-tocar/yupei-archive-20261217/phase5.0/baseline/` (rootfs-v22.tar.gz SHA-256 `d25ce048…c3a`, size 636 711 832 bytes, boot image, metadata).

## 1. Method — governor comparison

- Tool: `scripts/yupei-power-report` (updated to report **cpufreq frequency residency** from `policy*/stats/time_in_state` deltas, and **cpuidle states keyed by index `state0/state1/state2`** with the vendor name stored only as informational metadata). `time_in_state` ticks were empirically confirmed to be 10 ms units (500 ticks per 5 s wall interval per policy).
- Responsiveness probe: `scripts/responsiveness_probe.py`, run after every power sample: fixed single-thread CPU work (3 000 000 iterations × 5), fork/exec `/bin/true` (×10), and GNOME Shell D-Bus `Peer.Ping` as user `yupei` (×5, includes process startup).
- Conditions held identical for all 12 runs (checked before and after in `evidence/phase5.3_conditions_before.json` / `phase5.3_conditions_after.json`):
  - display on, active DSI-1 mode `3200x2136x120vid` **120 Hz**, brightness **307 / 4095**, `bl_power=0`;
  - **USB connected** (USB-NCM to host, `a600000.ssusb` active, telnet monitoring active);
  - **Wi-Fi down / not associated** (`wlan0` down); Bluetooth `hci0` present, `rfkill` unblocked; **peripheral connection state was not recorded** in the 5.3 raw logs (Bluetooth itself and a Logi M196 mouse are verified working; in the later clean boot the mouse connects at uptime 783.7 s, evidence `bluetooth_mouse_state.txt`). All four governors ran in the same boot with no intentional radio/USB/display changes;
  - ADSP `remoteproc0` running + minimal MCA battery-gauge closure for telemetry (`scripts/bootstrap_telemetry.sh`); `systemd running`, 0 failed units;
  - 20 s stabilization after writing the governor on all four policies; 8 s pause between consecutive runs; 3 runs × 30 s at 5 s sampling interval per governor (6 intervals/run);
  - order: performance → walt → schedutil → powersave; performance restored at the end.
- Governor writing: `echo <gov> > /sys/devices/system/cpu/cpufreq/policy{0,2,5,7}/scaling_governor` (all four read back correctly for every governor). No cpuidle state was disabled/enabled, no hardware state was forced.

## 2. Results (3 runs each; mean ± SD of the three 30 s run means)

| Governor | Power mean (mW) | Runs (mW) | CPU util % | IRQ/s | Fixed work (ms) | GNOME D-Bus ping (ms) | Fork/exec (ms) | Thermal max |
|---|---:|---|---:|---:|---:|---:|---:|---:|
| **performance** | **2687.0 ± 56.0** | 2741.4 / 2629.6 / 2690.2 | 0.33 | 382.8 | 119.0 | **6.8** | 0.48 | 66.8 °C (cpu-2-0-1) |
| **walt** | **2461.9 ± 61.1** | 2512.0 / 2393.9 / 2479.7 | 0.96 | 376.6 | **118.4** | 31.3 | 0.9–1.5 | 43.0 °C (cpuss-0-0) |
| **schedutil** | **2487.0 ± 13.8** | 2474.7 / 2502.0 / 2484.3 | 0.43 | 379.1 | 116.9 | 8.6 | 0.56–1.27 | 64.4 °C (cpu-2-0-1) |
| **powersave** | **2509.4 ± 44.9** | 2475.8 / 2560.4 / 2492.1 | 1.20 | 408.4 | **1016.3** | 35.4 | 1.48–1.63 | 43.0 °C (cpuss-0-0) |

Raw reports: `evidence/phase5.3_governor_<gov>_run{1,2,3}.json`; probes: `evidence/phase5.3_probe_<gov>_run{1,2,3}.json`; aggregate: `evidence/phase5.3_summary.json`.

### 2.1 Frequency residency (aggregate of all interval deltas, % of policy time)

| Policy (CPUs) | performance | walt | schedutil | powersave |
|---|---|---|---|---|
| policy0 (cpu0-1) | 2016 MHz 100 % | 364.8 MHz 100 % | **2016 MHz 96.4 %**, 364.8 MHz 3.6 % | 364.8 MHz 100 % |
| policy2 (cpu2-4) | 3014.4 MHz 100 % | 480 MHz 99.99 % | **3014.4 MHz 47.2 %**, 480 MHz 42.2 %, 633.6 MHz 9.6 %, rest <1 % | 480 MHz 100 % |
| policy5 (cpu5-6) | 2803.2 MHz 100 % | 480 MHz 100 % | 480 MHz 100 % | 480 MHz 100 % |
| policy7 (cpu7) | 3206.4 MHz 100 % | 480 MHz 99.1 %, higher OPPs ~0.9 % | **480 MHz 93.6 %**, 3206.4 MHz 3.6 %, rest <2.5 % | 480 MHz 100 % |

Observations:

- `performance` pins every policy at its maximum OPP 100 % of the time even at 0.33 % CPU utilisation.
- `walt` and `powersave` drop every policy to minimum frequency (364.8/480 MHz) in idle; `walt` only briefly raises cpu7 (~0.9 % of time) and almost never raises the other clusters.
- `schedutil` is asymmetric: policy0 (cpu0-1) is at max 96 % of the time and policy2 at max 47 % while policy5/7 sit at min — its WALT-utilization signal keeps the two big clusters high despite idle. Still, its total power is ~200 mW below performance.

### 2.2 CPUIdle residency by state index (mean % of 5 s intervals over 3 runs)

States are identified by **index**; note vendor states `state1` and `state2` share the same name string (`gold-cluster*-c`) on most CPUs, so keying by name would silently merge them. CPU0 and CPU7 are shown as representative; full per-CPU data is in `phase5.3_summary.json`.

| CPU / state | performance | walt | schedutil | powersave |
|---|---|---|---|---|
| cpu0 state0 (WFI) | 0.62 % | 7.14 % | 1.63 % | 11.27 % |
| cpu0 state1 (lat 1500, res 4011 µs) | 9.35 % | **66.21 %** | 18.91 % | **54.77 %** |
| cpu0 state2 (lat 1600, res 7951 µs) | **88.99 %** | 19.25 % | **78.19 %** | 26.41 % |
| cpu7 state0 (WFI) | 25.76 % | 24.58 % | 24.42 % | 24.25 % |
| cpu7 state1 (lat 1650, res 6230 µs) | 12.82 % | 11.97 % | 13.63 % | 11.09 % |
| cpu7 state2 (lat 1850, res 7480 µs) | 60.38 % | 60.40 % | 59.52 % | 60.59 % |

Other CPUs (cpu1–cpu6) show domain-level state2 residency of ~91–100 % in most runs; some intervals exceed 100 % (e.g. schedutil cpu5 102.2 %) because vendor/domain cpuidle time counters aggregate cluster residency across CPUs — compare relative patterns and entry counts, not raw wall-time percentages.

Key point: **deeper CPU idle is not lost under dynamic governors**, but the distribution changes. `performance` keeps cpu0 almost entirely in state2 (89 %) despite max frequency because the core is idle long enough; `walt` moves cpu0 mostly to state1 (66 %) + WFI (7 %) because its brief wakeups/boosts are shorter and break deeper residency; `powersave` keeps cpu0 mostly in state1 (55 %) as low-frequency background work stretches busy/idle periods. cpu7 remains ~60 % in state2 for every governor.

### 2.3 Interactive responsiveness

- **performance**: fastest short-burst latency (D-Bus ping 6.8 ms, fork/exec ~0.5 ms); fixed CPU work 119 ms. Highest power (2687 mW) and highest temperature (66.8 °C in cpu-2-0-1).
- **walt**: sustained CPU work is as fast as performance (118 ms — governor ramps promptly when there is real work), but **short burst latency is worse**: D-Bus ping 31.3 ms (4.6× performance), fork/exec 0.9–1.5 ms, consistent with staying at 480 MHz for short tasks and ramping only after sustained load. Power is the lowest/among lowest (2462 mW, −225 mW = −8.4 % vs performance) and temperature is 43 °C.
- **schedutil**: near-performance short-burst latency (D-Bus 8.6 ms, fork ~0.6–1.3 ms) and equal sustained work (117 ms), with power 2487 mW (−200 mW = −7.4 % vs performance), but temperature stays high (64.4 °C) due to policy0/2 staying near max most of the time. Best power/latency compromise in this matrix, though its cluster asymmetry needs understanding before adopting.
- **powersave**: unacceptable latency (fixed work 1016 ms, ~8.5× slower; D-Bus 35.4 ms; fork 1.5–1.6 ms) and **no power benefit** over walt/schedutil (2509 mW, actually the highest of the three dynamic governors within noise). This confirms that lower frequency alone is not energy efficiency: extending busy time increases CPU utilisation (1.20 % vs 0.33 %) and worsens short-task latency without lowering idle power.

Statistical caveat: only 3 runs of 30 s per governor; SD 14–61 mW. The ~200–225 mW saving of walt/schedutil/powersave vs performance is clearly larger than the run SD; differences among walt/schedutil/powersave (25–47 mW) are within noise and need longer/alternating runs before ranking them. No governor is adopted yet; this is a comparison, not a final profile choice.

## 3. `qcom_lpm` investigation (before/after load)

Performed after the governor matrix, on the same boot, without modifying hardware state files.

**Module and dependencies (observed):**

- `/opt/yupei/mods/vendor_dlkm/qcom_lpm.ko`: GPL vendor module, vermagic `6.6.57-android15-8-gac38060c57b2-4k SMP preempt mod_unload modversions aarch64`; `depends: sched-walt`; exports/uses `cpuidle_register_governor`, `cpuidle_governor_latency_req`, tracepoints `lpm_gov_select`, `lpm_idle_enter/exit`, cluster hooks.
- In `modules.dep`, the vendor_boot copy pulls `sched-walt` + its WALT/perf dependency closure; all those modules (`sched_walt`, `perf_actuator`, etc.) were already loaded. `yupei-modload.sh qcom_lpm` loaded only `qcom_lpm`.
- Device tree: no node literally named `qcom_lpm`/`qcom-cpu-lpm`; the cluster binding is `soc:cluster-device` (`compatible = "qcom,lpm-cluster-dev"`), which exists in the live DT and already had `clk`/genpd dependency (sysfs device present before load). After loading, the driver created `/sys/devices/system/cpu/qcom_lpm/{parameters,cluster-pd/{D0,D1,D2}}`.
- KMI: vendor module loaded with no symbol/vermagic/signature error; no kernel modification.

**Observed interaction with `psci_idle` / cpuidle core:**

- `current_driver` stayed `psci_idle`; `available_governors` changed from `menu teo` to `menu teo qcom-cpu-lpm`.
- Simply loading the module **auto-switched the active governor from `menu` to `qcom-cpu-lpm`** (`dmesg: cpuidle: using governor qcom-cpu-lpm`).
- Default parameters exposed: `parameters/sleep_disabled = 1`, `parameters/prediction_disabled = 0`; `cluster-pd/D{0,1,2}/disable = 0`.
- With the unmodified default (`sleep_disabled=1`), a 30 s run (`evidence/phase5.3_qcom_lpm_default_sleep_disabled1.json`, probe `phase5.3_probe_qcom_lpm_default.json`) showed **all CPUs ≥99 % in state0 (WFI), state1/state2 usage = 0**, mean battery power **2940.0 mW** (vs 2687 mW performance, 2462 mW walt on the same conditions) and max thermal 58.8 °C. The default therefore **blocks the deep CPUIdle states** (as expected from `sleep_disabled` default true in the vendor driver).
- `sleep_disabled` was **not** written/forced, per the Phase 5 constraint against forcing hardware power states. `current_governor` was switched back to `menu` via `/sys/devices/system/cpu/cpuidle/current_governor`; `rmmod qcom_lpm` then returned `Device or resource busy` (module retained by cpuidle/cluster registration), so a clean reboot is required before further baseline work to restore the pristine state.
- Logs: `evidence/qcom_lpm_probe.txt`. Conclusion: qcom_lpm is loadable and compatible at KMI level, but with its default it disables deep idle; evaluating Android's `sleep_disabled=0` setting would be a deliberate, separately justified experiment (and would enable hardware power-state selection), not done here. **Not adopted in 5.3.**

## 4. `qcom_cpuss_sleep_stats` vs `qcom_cpuss_sleep_stats_v4` (evaluated separately)

Evidence: `evidence/qcom_cpuss_sleep_stats_probe.txt`.

- Live device tree contains **one** matching node: `/sys/firmware/devicetree/base/soc/cpuss-sleep-stats@17800054` with `compatible = "qcom,cpuss-sleep-stats"`. No node with `qcom,cpuss-sleep-stats-v4` was found.
- **`qcom_cpuss_sleep_stats.ko`**: dependencies `qcom-scm` (already loaded); module loaded cleanly, but probe failed:
  `dmesg: qcom_cpuss_sleep_stats: probe of 17800054.cpuss-sleep-stats failed with error -22` (EINVAL). No readable stats files were produced; the only debugfs artifact was an empty `/sys/kernel/debug/qcom_cpuss_sleep_stats` directory. Module unloaded cleanly (`rmmod`).
- **`qcom_cpuss_sleep_stats_v4.ko`**: no dependencies; module loaded (`qcom_cpuss_sleep_stats_v4 16384 0` in lsmod), but no matching compatible DT node, so nothing probed and no v4 stats files appeared in `/sys/kernel/debug` (only the same empty dir from the previous driver remained). Module unloaded cleanly.
- Conclusion: neither driver currently provides SoC/CPUSS hardware sleep residency counters on this kernel + DT combination; v1 fails probe with -22 on the existing node, v4 has no compatible node. Do not claim SoC-level residency from these; revisit only if DT/driver mismatch can be explained without modifying hardware config.

## 5. Checkpoint 5.3 conclusions / handoff

1. **Deep CPU idle works** via `psci_idle` + `menu`, with 3 enabled states per CPU and substantial state1/state2 residency in every governor tested. No cpuidle state or hardware power state was forced.
2. **Governor comparison (same conditions, 3×30 s each):** performance 2687 mW (fastest short latency, hottest 66.8 °C); schedutil 2487 mW (near-performance latency, 64.4 °C, asymmetric cluster residency); walt 2462 mW (same long-work speed, worse short-burst D-Bus latency, coolest 43 °C); powersave 2509 mW (no power benefit, 8.5× slower fixed work). `performance` is the current default and remains restored for baseline integrity; **no governor is committed** yet.
3. **qcom_lpm** is loadable (KMI-compatible, depends on `sched-walt`, DT cluster node present) but auto-selects `qcom-cpu-lpm` with `sleep_disabled=1`, collapsing all CPUs to WFI and raising power; not adopted without a separate decision on enabling deep states.
4. **qcom_cpuss_sleep_stats / _v4** do not expose usable hardware residency counters here (probe -22 / no DT node); SoC-level deep idle remains **unproven** and must not be declared achieved.
5. Next: Checkpoint 5.4 — safe display blanking and 60 Hz vs 120 Hz comparison. A clean reboot of the preserved v22 artifact is needed first to clear the loaded `qcom_lpm`/leftover debugfs state.
