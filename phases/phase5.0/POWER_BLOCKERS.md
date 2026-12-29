# Phase 5.0 — Checkpoint 5.6 — Power and wakeup blockers (screen-off idle)

**Device/rootfs:** Xiaomi Pad 8 (`yupei`), Phase 3 kernel `6.6.118-4k #20`, accepted v22 rootfs, `systemd running`, 0 failed units.
**Baseline state for blocker analysis:** display DPMS Off via Mutter (`PowerSaveMode=3`, CRTC inactive, `bl_power=4`), CPUFreq `performance` (all policies max), CPUIdle `psci_idle`+`menu`, ADSP running + gauge telemetry, `qcom_stats.ko` loaded for RPMh counters, Wi-Fi associated (`power_save: on`), Logi M196 LE HID connected when noted, USB-NCM connected unless noted.
**Raw evidence:** `evidence/phase5.6_display_off_snapshot.txt`, `phase5.6_display_off_report.json`, `phase5.6_A_*` … `phase5.6_F_*`, `phase5.6_blockers_probe.txt`, `phase5.6_qcom_stats_probe.txt`, `phase5.6_adsp_sleepmon_probe.txt`, `phase5.6_cdsp_*`.

## 1. Blocker summary

| # | Blocker / resource | Evidence at screen-off idle | Measured impact / status | Disposition |
|---|---|---|---|---|
| 1 | USB NCM gadget/controller (`a600000.ssusb`/`dwc3`) | attached: runtime `active`, usage 1/11, wake lock, interconnect votes ~1 MB/s; physically unplugged: runtime `suspended`, usage 0, votes 0 | Soft UDC unbind keeps controller active (EsoftUDC A 259.3/B 306.0 mW, no saving). Physical unplug removes USB activity, but battery discharge rises ~360 mW because VBUS no longer offsets system load (E‑A 603.4, E‑B 634.1 mW vs attached 243.1/238.1 mW) | Measurement transport; attached numbers are net battery current; physical unplug E is true untethered draw; restore by replug |
| 2 | Telnet / host monitoring | built-in telnetd on `usb0` + udhcpd; no SSH; no host polling during runs; extra WLAN telnetd stopped after use | Idle listener only; no measurable power delta isolated; host polling would add traffic | Keep built-in recovery; never poll during sampling; kill temp listeners |
| 3 | GENI UART `/dev/ttyHS0` + BT idle HID | `control=on`, active usage 1, `qup2` votes 50k–140k KB/s, UART wake lock; BT blocked → `suspended/auto` | Untethered physical E: idle HID adds **+63.2 mW (E_C−E_A) / +77.4 mW (E_D−E_B)**; USB-attached net-battery apparent +20.7/+32.6 mW. Clean BT-off removes UART votes | Keep `on` while attached (accepted workaround); no autosuspend; clean rfkill detach only |
| 4 | WPSS / Wi-Fi association | `power_save: on`; CNSS PM SUSPENDED between packets, 0 errors; WPSS RPMh sleep ~76–82 % associated vs ~100 % radio-off | Untethered physical E: **+30.7 mW (E_B−E_A) / +44.9 mW (E_D−E_C)**, +~16 IRQ/s, ~+1.1 wake ev/s; USB-attached net-battery deltas masked (−5.0/+7.1 mW) | Preserve association and power save; no blind scan suppression |
| 5 | ADSP (battery gauge dependency) | running; ADSP LPM ~99.9 % of 19.2 MHz ticks; periodic `fg_master` reads; `PowerDet` 10 s / `xiaomi_power` 30 s logs | Required for battery telemetry; monitor polling itself wakes gauge/ADSP; `--no-battery` available for overhead tests | Keep ADSP running; do not stop; `adsp_sleepmon` read only opt-in |
| 6 | Active PM QoS | per-CPU `pm_qos_resume_latency_us=0`; USB debugfs `pm_qos_latency=0x3a9b1118`, `qos_req_state=0` | No user CPU-latency constraint blocking deep idle (cpu0 state2 ~99 %); no `pm_qos` debugfs client list | Do not write blindly; document only |
| 7 | Interconnect bandwidth votes | after DPMS Off: USB ~1 MB/s, UART 50–140 k, WCN 2 250 avg/2 188 800 peak, DCVS DDR/LLCC peaks ~19 MB/s; display votes gone; CDSP 0/0 | Display/GPU path released; USB/UART/WLAN/DCVS remain; physical E quantifies untethered | No speculative QoS/vote writes; use runtime PM states |
| 8 | Interrupt frequency | attached A 41.5 / B 53.3 / C 42.0 / D 54.3 IRQ/s; physical E A 30.3 / B 46.0 / C 34.1 / D 45.8 IRQ/s; screen-on 376.3 | USB/telnet IRQs vanish unplugged; `arch_timer` ~28–34/s untethered (~40–43/s attached); WLAN CE adds ~9–16/s; touch/display gone | Accepted idle floor; no IRQ affinity/sysfs hack |
| 9 | Periodic userspace/kernel timers | systemd timers daily/weekly; `PowerDet:start` every 10 s; `xiaomi_power` battery poll ~30 s (fails without gauge stack); no high-rate user timers | Causes periodic wakeups/logging; ADSP gauge polled every 5 s by monitor; vendor telemetry/safeguard not disabled | Leave intact; note as awake-idle floor |
| 10 | WLAN background traffic | `qrtr_ws` ~1.2 ev/s; `qcom_rx_wakelock`; periodic firmware scans in dmesg; WCN votes low | WPSS sleeps ~79–81 % (39–41 entries/min); traffic wakes Host/APSS periodically | Keep association; profile-level scan tuning only if measured in 5.8 |
| 11 | GPU / KGSL | 0 % busy @ 264 MHz; GMU/GX/SMMU/CX GDSC off; `runtime_status=unsupported` | No active GPU blocker found; `reset_count` increments without faults (semantics unverified); `gcc_gpu_gemnoc_gfx_clk` remains enabled | No change; track reset_count semantics |
| 12 | CDSP offline / sync_state | boot log `sync_state() pending due to cdsp`; qcom_stats cdsp empty; votes 0/0 | Starting CDSP: 235.6→264.1 mW nominal (+28.5 mW, noisy), no votes released, no sync_state resolution | Keep CDSP offline; rollback verified |
| 13 | CPUFreq governor (screen-off) | F B-state: performance 286.5 ±18.0, schedutil 255.3 ±2.7, walt 245.2 ±9.5 mW | Dynamic governors lower mean/spikes and temperature; variability/earlier B 238 mW caveat; not yet adopted | 5.8 profile candidate; keep `performance` baseline for now |
| 14 | USB physically disconnected (Scenario E) | `udc=not attached`, `carrier=0`, `usb runtime=suspended usage=0`, `external_power=false`, USB votes 0 | Untethered battery discharge: E_A 603.4 ±13.8, E_B 634.1 ±18.9, E_C 666.6 ±8.1, E_D 711.5 ±14.8 mW; ~360 mW higher than USB-attached net-battery readings due to VBUS offset disappearing; **<300 mW untethered target NOT met** | Authoritative untethered battery numbers; replug restores USB-attached state |

| 15 | `qcom_lpm` + `sleep_disabled` (SoC deep idle) | stock HyperOS config `sleep_disabled=0`; clean validation2 same B state: menu 287.5 ±18.3 mW / APSS 0 vs qcom_lpm sleep0 135.1 ±28.1 mW (mean_all 96.8) / APSS ~79–81 %; default sleep_disabled=1 WFI-only 652.6 mW / APSS 0 | Large measurable saving + firmware APSS residency; only tested with BT disabled clean validation and USB attached (VBUS offset caveat); untethered + full HID regression pending | Validated reversible lever for next rootfs/profile (not baked into v22); rollback: sleep_disabled=1, governor menu, clean reboot (`rmmod` EBUSY) |

## 2. Detailed findings

### 2.1 USB NCM gadget / controller (`a600000.ssusb`, `a600000.dwc3`)

- With USB-NCM connected, `a600000.ssusb` and `a600000.dwc3` are `runtime_status=active` (`control=auto`, usage 1 and 11), with `runtime_active_ms` continuously increasing and `runtime_suspended_time=0`. Kernel wakeup source `a600000.ssusb` is active (`active_count=1`), and `PowerDet` logs it as an active wake lock every 10 s.
- Interconnect votes remain high: `xm_usb3_0`/`qnm_aggre1_noc`/`qns_a1noc_snoc` ~1 000 000 KB/s average / 1 450 000 KB/s peak, plus `llcc_mc`/`ebi`/`qns_llcc`/`chm_apps` votes and `qup1`/`qss_cfg`/`qsm_cfg` 40 000 KB/s peak. `gcc_usb30_prim_gdsc`, `gcc_usb3_phy_gdsc`, `tcsr_usb*_clkref_en`, `usb3_phy_wrapper_gcc_usb30_pipe_clk`, `gcc_usb30_prim_sleep_clk` remain enabled.
- This is the measurement/control transport: USB-NCM + built-in `yupei-recovery` telnetd provides the shell. It is **not representative of an untethered tablet**, and attached battery current is net-battery (UCSI online=1; no charger driver bound).
- Two E ablations were performed: (1) logical gadget UDC unbind with cable attached (`phase5.6_EsoftUDC_*`): gadget detached host-side (`state=not attached`, `usb0 down`) but controller stayed runtime `active` usage 1 with votes present; A 259.3 ± 9.4 mW / B 306.0 ± 34.5 mW — **not** a valid USB-disconnected state; (2) **physical cable unplug** (`phase5.6_E_*`): `udc=not attached`, `carrier=0`, controller runtime `suspended` usage 0, USB interconnect votes 0, `external_power=false`. Untethered battery discharge **increased** to E_A 603.4 ±13.8, E_B 634.1 ±18.9, E_C 666.6 ±8.1, E_D 711.5 ±14.8 mW (voltage ~3.918 V, current ~157–185 mA), ~360 mW above USB-attached net-battery readings while IRQ rate fell ~10–12/s. This is consistent with USB VBUS offsetting part of system load while attached (the gauge reports net battery current); physical-unplug readings are the true untethered battery draw. A USB power meter would be needed to measure total VBUS+battery power directly.
- USB controller QoS debugfs: `/sys/kernel/debug/a600000.ssusb/pm_qos_latency = 0x3a9b1118`, `qos_req_state = 0`; no explicit CPU latency request from this path (`/sys/devices/system/cpu/cpu*/power/pm_qos_resume_latency_us=0` for all CPUs).

### 2.2 Telnet / host monitoring

- Built-in recovery `telnetd` listens on `172.16.42.1:23` via `usb0` (PID busybox); `udhcpd` runs on usb0. During controlled measurements host connections were closed and no polling was performed; only an idle listener existed. The extra temporary WLAN-side telnetd launched for USB-disconnect tests was stopped after use and is not part of the baseline.
- No SSH server is running in v22 (`ssh`/`sshd` inactive); NetworkManager is active and manages `wlan0`; `usb0` is explicitly unmanaged in `/etc/NetworkManager/conf.d/yupei.conf`.
- No frequent `systemd` timers: `dpkg-db-backup` daily, `apt-daily*` ~hours away, `systemd-tmpfiles-clean` daily, `fstrim` weekly. The only high-frequency debugging output observed was vendor/kernel periodic logs (`PowerDet:start` every 10 s in dmesg, `xiaomi_power` battery-current poll every 30 s and repeated `pm_get_batt_current_now: get battery power supply failed`, and `mi_power` power_debug reads when debugfs nodes are accessed). These are **not** free: they cause timer wakeups and CPU activity; no attempt was made to disable vendor safeguards/power telemetry. `PowerDet`+`xiaomi_power` were present in all runs and are a constant background floor.

### 2.3 GENI UART `/dev/ttyHS0` and Bluetooth (WCN7750 Orne)

- Accepted workaround preserved: while attached, `ttyHS0/device/power/control=on`, `runtime_status=active`, usage 1; `898000.qcom,qup_uart` is active with interconnect votes `qup2_core_master` 50 000 KB/s, `qup2_core_slave` sentinel 2 147 483 647, `qhm_qup2`/`qss_cfg`/`qsm_cfg` 140 000 KB/s, and wakeup source `898000.qcom,qup_uart`.
- Clean `rfkill block bluetooth` (≥6 s detach) causes `yupei-bluetooth` to release `ttyHS0` to `control=auto`/`runtime_status=suspended`; the QUP UART vote disappears (Scenario A/B) and power is lower than BT-attached idle (compare C/D). This is the only safe way found to power down the BT UART without breaking HCI.
- **Rejected:** writing `auto` to `ttyHS0/device/power/control` while attached makes the UART suspend and HCI commands time out (`0x2005`/`0x2041` -110, HCI reset timeout). Do not re-enable ttyHS0 autosuspend until the HCI wake mechanism is understood and validated. `/sys/module/btqca/parameters/nosleep=Y` and `bluetooth-up` keep `on` during attach.
- BLE HID mouse idle: connected L2CAP/ATT maintains periodic link-layer traffic on the BT controller. Untethered physical E (authoritative): A 603.4 ± 13.8 vs C 666.6 ± 8.1 mW (**+63.2 mW**); B 634.1 ± 18.9 vs D 711.5 ± 14.8 mW (**+77.4 mW**). USB-attached net-battery apparent deltas were +20.7 mW (C−A) and +32.6 mW (D−B), attenuated by the VBUS offset/noise. So idle BLE HID costs ~60–80 mW on battery in this configuration. When the mouse sleeps and stops connectable advertising, `bluetoothctl connect` returns `InProgress`/`Disconnected 0x0e` until the mouse is physically woken (movement/click); reconnect required retry after advertising resumed. When rfkill cycles are used, trusted HID does not always auto-reconnect; explicit `bluetoothctl connect <addr>` (or physical mouse wake) is required. Avoid unnecessary BT block/unblock cycles while the HID is in use; preserve mouse connectivity.

### 2.4 WPSS / Wi-Fi background activity

- `qca_cld3_wcn7750` + WPSS: `power_save: on` (not changed), CNSS runtime PM `SUSPENDED` between packets (probe `resume_count=212 = suspend_count=212`, `suspend_err_count=0`; `icnss` recovery/PDR counters 0). With `qcom_stats`, **WPSS RPMh sleep counter** shows ~79 % residency during associated idle (Δcount 41, Δduration 914 008 084 ticks over 60 s ⇒ ~76–79 % of wall; raw ticks ~19.2 MHz), i.e. the firmware sleeps most of the time but wakes for periodic background traffic/beacons/DHCP/IPv6.
- Association adds untethered: ~16 IRQ/s (E_A 30.3→E_B 46.0), `qrtr_ws` ~1.2 events/s, `qcom_rx_wakelock`, CPU ~0.02–0.07 pp; `wlan0` link stays up, `iw` power save on. Untethered physical E: **E_B−E_A = +30.7 mW**, **E_D−E_C = +44.9 mW** (~31–45 mW real battery cost). USB-attached net-battery deltas (B−A −5.0, D−C +7.1 mW) were masked by VBUS offset/noise. WPSS sleep drops from ~100 % (radio off) to ~76–82 % when associated (~40 entries/min).
- dmesg showed periodic firmware scan starts/completions (`wcn7750 ... scan start ... COMPLETED`) when connected; NetworkManager profile has no custom bgscan/powersave override (`/etc/NetworkManager/conf.d/yupei.conf` only marks usb0 unmanaged). Do not disable Wi-Fi power save or force aggressive scan suppression without separate validation; preserve association and BT coexistence.

### 2.5 ADSP (battery telemetry dependency)

- `remoteproc0` (ADSP) is running (required for `xm_power/fg_master` battery telemetry via `mca_qcom_battery_gauge` closure + ADSP firmware). `subsystem_sleep_state`/`qcom_stats` show ADSP LPM counter increments ~60–62 per 60 s and accumulated duration ~1.151e9 ticks / 60 s (~99.9 % of 19.2 MHz wall ticks) at screen-off idle; `adsp_sleepmon` LPM stats matched the same counters (LPI count 0, panic/SSR disabled; master_stats read may wake ADSP over GLINK).
- The monitor itself reads `fg_master/{vbatt,ibatt,rsoc,temp}` every 5 s; each read reaches the gauge show handler and can wake ADSP/PMIC. Static fields are read once per run; `--no-battery` skips battery reads for overhead tests. This is an intentional observability trade-off, not a hardware regression. Do not stop ADSP while relying on battery telemetry; do not start/stop remote processors indiscriminately.

### 2.6 Active PM QoS

- CPU device `pm_qos_resume_latency_us` is `0` for cpu0–cpu7 in all snapshots; `cpuidle_governor_latency_req` therefore does not block any CPUIdle state (`state2` residency reaches 99.98 % on cpu0 at screen-off). USB controller has `pm_qos_latency=0x3a9b1118` and `qos_req_state=0`; no generic `/sys/kernel/debug/pm_qos` client list is exposed in this kernel.
- No userspace or driver PM QoS request was observed increasing during screen-off idle; the remaining blockers are active devices/votes, not a hidden CPU latency QoS.

### 2.7 Interconnect bandwidth votes

After DPMS Off (snapshot `phase5.6_display_off_snapshot.txt`):
- Display votes removed: `mdss_mdp`/`sde_cesta` clients vanish from `llcc_mc`/`ebi` and `disp_crm_hw_*` paths, `af20000.qcom,sde_cesta` suspended.
- Remaining active clients/nodes:
  - USB: `a600000.ssusb` 1 000 000 KB/s avg on `xm_usb3_0`, `qnm_aggre1_noc`, `qns_a1noc_snoc`, `qns_gemnoc_sf`, `qns_llcc`, `chm_apps`, `llcc_mc`, `ebi`; 40 000 KB/s on `qsm_cfg`/`qhs_usb3_0`/`qnm_gemnoc_cnoc`/`qss_cfg`.
  - UART (BT attached): `898000.qcom,qup_uart` 50 000–140 000 KB/s on `qup2_core_master`/`qhm_qup2`/`qnm_aggre2_noc`/`qss_cfg`/`qsm_cfg`/`chm_apps`/`llcc_mc`/`ebi`.
  - WLAN: `17110040.qcom,wcn7750` 2 250 KB/s avg / up to 2 188 800 peak on `xm_pcie3`/`qnm_pcie`/`qns_pcie_mem_noc`/`llcc_mc`/`ebi`.
  - DCVS DDR/LLCC: `soc:qcom,dcvs:ddr:sp` peak 19 046 400 / `dcvs:ddrqos:sp` / `dcvs:llcc:sp` peak 19 379 200 on `llcc_mc`/`ebi`/`chm_apps`; `llcc_mc` avg ~1.08 MB/s? (raw value 1 079 050) and `ebi` sentinel 2 148 560 447.
  - CDSP: votes 0/0 while offline (see §2.10).
- No display/GPU vote remains at screen-off idle; GPU `gcc_gpu_gemnoc_gfx_clk` clock remains enabled (enable count 1) although GDSCs/GMU are off.

### 2.8 Interrupt frequency

- Screen-on reference: 376.3 IRQ/s, dominated by touch/GPIO (`gpi_dma`/`xiaomi_tp` ~120/s each) and `arch_timer` ~115/s, plus WLAN/display.
- Screen-off: 41.5 IRQ/s (A, Wi-Fi off/BT off), 53.3 IRQ/s (B, Wi-Fi associated/BT off), 52.9 IRQ/s (Wi-Fi+BT+USB reference). `arch_timer` ~40–43/s remains dominant; WLAN CE adds ~9–12/s; `ipcc_0`/`glink-native`/`hfi`/`apps_rsc-drv-2` ~1–2/s each. Touch/display IRQs disappear after DPMS Off. A/B differences confirm association contributes IRQs but not a measurable mW delta above noise at this floor.
- Wakeup-source events: A ~0/s; B ~1.06 events/s (qrtr_ws ~1.2/s, qcom_rx_wakelock ~0.4/s); D adds BT HID events. Actual system suspend wakeup_count remained 0 (`suspend_stats` all zero; suspend not tested).

### 2.9 GPU state

- KGSL idle in every screen-off run: `gpu_busy_percentage=0`, devfreq `msm-adreno-tz` at minimum 264 MHz, `force_clk_on/bus/rail_on=0`, `min_pwrlevel=10`, `max_pwrlevel=0`; GMU/GX/SMMU GDSCs `off-0`/`suspended`; `gpu_cc_cx_*`/`gx_clkctl_gx_gdsc` off. Generic `kgsl-3d0/power/runtime_status=unsupported` (vendor KGSL manages its own isolation). `reset_count` increases over time (e.g. 896→900 over 60 s screen-off, 1085→1105 across runs) with no dmesg GPU fault; exact counter semantics remain undocumented/unverified — recorded, not dismissed. No GPU workload/resume regression tested here beyond prior 5.4 blank cycles.
- `gcc_gpu_gemnoc_gfx_clk` remains enabled at clock-controller level; not changed (speculative clock-gating changes rejected).

### 2.10 Remote processor CDSP / sync_state

- CDSP offline, firmware present but not linked; boot log `sync_state() pending due to 32300000.remoteproc-cdsp` for `qnoc-tuna` and `rpmh-regulator` providers (also listed ADSP, resolved when ADSP started). CDSP interconnect votes currently 0/0; `qcom_stats/cdsp` empty.
- Controlled start/stop experiment and before/after power baseline: see `SOC_SLEEP.md §6` and `evidence/phase5.6_cdsp_*`. CDSP firmware was temporarily linked, started, measured, stopped and symlinks removed. Experiment (B state, 3×60 s before/during, 1×60 s after stop): baseline 235.6 ± 9.9 mW; CDSP running 264.1 ± 17.2 mW (nominal +28.5 mW, high variance/upward drift); after stop 256.0 mW (1 run). Firmware booted cleanly (`cdsp.mdt`) and stopped/removed cleanly; ADSP/WPSS/Wi-Fi/BT unaffected. **No resource votes were released:** `32300000.remoteproc-cdsp` interconnect votes stayed 0/0, no new sync_state resolution in dmesg, `qcom_stats/cdsp` empty. No idle-power benefit; keep CDSP offline.

### 2.11 Other peripherals / periodic activity

- UFS `1d84000.ufshc` runtime `suspended`/`auto` at idle; `gcc_ufs_mem_phy_gdsc` and UFS PHY clocks remain enabled (UFS PHY GDSC cannot be runtime-suspended in this configuration). Touch/keyboard/audio/sensors left untouched (no autosuspend rules added; touch IRQ disappears with display off). `yupei-touchd` and GNOME shell idle (~0.05 % CPU total screen-off); `gnome-control-center` was present in the user session during one capture — not killed (would disturb user state).
- No partition writes, firmware modifications, speculative DT changes, thermal/battery safeguard changes, or kernel/KMI changes were made.

## 3. Safe actions and what not to do

- **Safe / validated:** keep Wi-Fi `power_save on` and CNSS runtime PM; keep accepted BT UART `control=on` while attached; clean `rfkill block bluetooth` with ≥6 s detach is the only safe BT-off state; runtime-load `qcom_stats` for RPMh telemetry (read-only, no measurable power delta); keep ADSP running for battery telemetry; use Mutter DPMS blank/unblank; use `rfkill`/`nmcli radio` runtime toggles with restore.
- **Do not:** set `ttyHS0/control=auto` while attached; rely on rapid rfkill cycles; force `qcom_lpm`/`sleep_disabled` unless the controlled experiment justifies it (not adopted); disable thermal/battery safeguards; write power_debug controls (`debug_suspend`, `temp_aware`, `power_mode`) or force hardware power states; start/stop remote processors without documented rollback; leave extra debugfs reads (adsp_sleepmon master_stats) running during measurements.
- **Recommended for Checkpoint 5.8 (not adopted here):** profile-owned 60 Hz + DPMS blanking (already measured in 5.4), runtime-only CPUFreq governor candidate (F shows walt/schedutil lower mean screen-off, but earlier baseline variance + 5.3 latency trade-off require validation), optional `qcom_stats` telemetry service for observability, and keeping CDSP offline. Note that removing USB VBUS raises measured battery discharge ~360 mW; evaluate untethered numbers for energy policy. Every item requires its own before/after measurement and rollback.

## 4. Rollback procedures

| Change | Rollback | Verified |
|---|---|---|
| Display DPMS Off via Mutter | `python3 /tmp/yupei-display.py unblank` (or `scripts/yupei-display.py unblank`); restores `PowerSaveMode=0`, `bl_power=0`, 120 Hz | yes, each scenario cleanup |
| Wi-Fi off via `nmcli radio wifi off` | `nmcli radio wifi on`; wait for link + `power_save: on` | yes |
| Bluetooth off via `rfkill block bluetooth` | `rfkill unblock bluetooth`; wait hci0 + `yupei-bluetooth` attach; `bluetoothctl connect <Logi addr>` if HID needed | yes; may require mouse wake |
| CPUFreq governor | write `performance` to all four policies (restored after F/qcom_lpm) | yes |
| `qcom_stats` load | `rmmod qcom_stats` (clean); debugfs removed | yes |
| `adsp_sleepmon` load | `rmmod adsp_sleepmon` (clean); debugfs removed | yes |
| `qcom_lpm` load / `sleep_disabled` | write `1` to `sleep_disabled`, `menu` to `current_governor`; `rmmod` fails (no module_exit) → clean reboot to archived v22 | reboot verified at end |
| CDSP start | `echo stop > /sys/class/remoteproc/remoteproc1/state`; remove `/lib/firmware/cdsp*` and `cdspr.jsn` symlinks | yes; see CDSP section |
| USB gadget disconnect | `echo a600000.dwc3 > /sys/kernel/config/usb_gadget/g1/UDC` | yes |
| Rootfs/kernel/partitions | untouched; v22 archive immutable; fastboot boot only | verified via hashes/archive |
