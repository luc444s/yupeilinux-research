# Phase 5.0 — Checkpoint 5.5 — Wi‑Fi, Bluetooth and peripheral power management

**Device/rootfs:** Xiaomi Pad 8 (`yupei`), Debian 13, Phase 4.5 v22, Phase 3 kernel `6.6.118-4k #20`.
**Boot:** clean v22 boot (no `qcom_lpm`), minimal telemetry (`scripts/bootstrap_telemetry.sh`); systemd `running`, 0 failed units.
**State when measured:** Wi‑Fi **associated** (5 GHz 160 MHz HE 2×2, signal −57…−60 dBm, `power_save: on`, `wlan0` up) and **Logi M196 Bluetooth LE HID mouse connected** (Paired/Bonded/Trusted yes, `hidraw4`). Display 120 Hz, brightness 307/4095, CPUFreq `performance`, CPUIdle `menu`, USB‑NCM connected.

## 1. Wi‑Fi (WCN7750 / WPSS + `qca_cld3_wcn7750`)

### 1.1 Interfaces and power state observed (`evidence/phase5.5_radio_interfaces.txt`)

| Item | Observed |
|---|---|
| Link | Associated, `wlan0` up; 5180 MHz (5 GHz), 160 MHz, HE‑MCS 5–8, HE‑NSS 2; bitrate ~1.1–1.7 Gbit/s; signal −57/−60 dBm |
| Power save | `iw dev wlan0 get power_save` = **`Power save: on`** |
| NetworkManager | Connected profile active; **no** custom `powersave` override found under `/etc/NetworkManager/{NetworkManager.conf,conf.d}` (NetworkManager default keeps Wi‑Fi powersave enabled) |
| netdev runtime PM | `/sys/class/net/wlan0/device/power/`: `runtime_status=suspended`, `control=auto`, `usage=0` |
| CNSS runtime PM | `/sys/kernel/debug/qca_cld3_wcn7750/cnss_runtime_pm`: **Runtime PM state: SUSPENDED**; `resume_count=73`, `suspend_count=74`, `suspend_err_count=0`; last busy marker `dp_rx_process_be`, last resume by WMI/HTT/DP traffic; per-client HIF_RTPM counters available |
| ICNSS stats | `/sys/kernel/debug/icnss/stats`: PM `pm_stay_awake=11`, `pm_relax=11`, no suspend/resume errors; recovery/PDR/firmware crash counters 0; FW Orne `WLAN.ORN.1.0-01343-QCABORNSWPLZ-1.109770.46` |
| Driver params | `/sys/module/qca_cld3_wcn7750/parameters`: only logging/11d/DFS/country/pcie params; no writable power-save tuning was changed |
| WLAN debugfs | `/sys/kernel/debug/wlan0/{roam_stats,offload_info,ll_stats,mib_stats,wow_pattern,pattern_gen}`, `/sys/kernel/debug/ieee80211/phy0` |
| Wakeup sources | wlan/qrtr/WMI sources present with low counts; `wlan_pno_wl`/`wlan_go_d3_wow_wake_lock` etc. zero in capture |

No aggressive Wi‑Fi setting was changed. The firmware/driver runtime PM is already suspending while associated and idle with zero suspend errors; power_save is on (AP compatibility preserved).

### 1.2 Measurements with Wi‑Fi associated + Bluetooth mouse connected

2 × 60 s runs at 5 s interval, 120 Hz, brightness 307, performance, USB connected (`evidence/phase5.5_wifi_bt_screen_on_run{1,2}.json`, `phase5.5_wifi_bt_blanked_run{1,2}.json`):

| State | Battery discharge mean | Runs (mW) | CPU % | IRQ/s | Wakeups/s | GPU busy | Radio state after |
|---|---:|---|---:|---:|---:|---:|---|
| Screen on (120 Hz, 307) | **3131.9 mW** | 3014.1 / 3249.6 | 1.04–1.12 | 967 / 957 | 0.68 | 2.0–2.4 % transient | Wi‑Fi associated; BT mouse connected |
| Screen blanked (Mutter `PowerSaveMode=3`), system awake | **628.2 mW** | 683.5 / 572.9 | 0.33–0.34 | 366 / 370 | 0.68 / 0.82 | 0 % | Wi‑Fi still associated (`iw link` connected, `wlan up`, `power_save on`); BT mouse still connected; 0 failed units |

Comparison with the earlier no-Wi‑Fi/no-peripheral reference (Checkpoint 5.4, same 120 Hz/307/perf/USB): screen-on +504 mW (2627.9 → 3131.9 mW) and IRQ rate rose ~367 → ~962/s during the associated screen-on window; blanked-awake ~+300 mW vs the low blanked reference (323.6–703.7 mW range). Association adds real idle cost and many more interrupts/wakeups (background network/WMI traffic, scans), even with `power_save on` and CNSS suspended between packets. This is now the target baseline for 5.6/5.8 (reduce background Wi‑Fi activity/scanning where safe rather than disabling power save).

**Extended idle association:** both 60 s blanked runs kept the link associated and the mouse connected; the user also confirmed the connection remains usable. No disconnect/regression observed.

## 2. Bluetooth (WCN7750 Orne over GENI UART `/dev/ttyHS0`)

### 2.1 Accepted initialization and current state

- The accepted Phase 4.5 sequence is preserved: `yupei-bluetooth.service` keeps `ttyHS0/device/power/control=on` across the whole firmware/NVM download; `QCA setup on UART is completed` was observed on boot, on block/unblock re-init, and in the earlier clean boot.
- Current state with mouse connected: `hci0` powered; Logi M196 LE HID connected (`Paired/Bonded/Trusted yes`, `hidraw4`, battery reported 86–100 %); `ttyHS0` `power/control=on`, `runtime_status=active`, `runtime_usage=1`, `autosuspend_delay_ms=150`, `runtime_suspended_time=15001 ms` (historical from setup). `rfkill` currently unblocked for `bt_power`/`hci0` because the mouse is in use (default soft-block behavior of the service is unchanged).
- Rootfs script `bluetooth-up` deliberately sets `on` during attach and keeps `on` while attached; it only writes `auto` after detach on block.

### 2.2 Experiment: UART runtime autosuspend after init is **not safe**

After controller init was fully complete (mouse connected), wrote `auto` to `ttyHS0/device/power/control` (runtime-only, reversible; source still keeps `on`):

- Within 3 s `ttyHS0` went `suspended`; `bt_mouse` still reported Connected initially.
- Any HCI command after autosuspend failed: `dmesg` shows `Bluetooth: hci0: command 0x2005 tx timeout`, `Opcode 0x2005 failed: -110`, `Opcode 0x2041 failed: -110`; the UART did not wake for HCI transmit (active time stayed flat).
- Restored `control=on`: `runtime_status=active`, `btmgmt info` succeeds again, mouse still connected.
- **Conclusion:** safe autosuspend is **not achievable** by simply setting `auto` after init with the current GENI/UART driver configuration. Keep `ttyHS0/control=on` while attached; do not regress the Orne init workaround. Evidence: `evidence/phase5.5_uart_autosuspend_test.txt`.

### 2.3 Repeated enable/disable (rfkill) cycles

Evidence: `evidence/phase5.5_bt_rfkill_cycles.txt`.

- **Rapid cycle failed:** `rfkill block` for 2 s then `unblock` happened before `bluetooth-up` completed detach; `hci0` stayed and the next HCI reset failed (`Opcode 0x0c03 failed: -110`), mouse disconnected. A too-short block is not a supported cycle.
- **Clean cycle succeeded:** block for 6 s → `hci0` removed and `ttyHS0` `auto/suspended`; unblock → controller re-initialized (`QCA setup on UART is completed`, `MGMT ver 1.22`, `hci0` back, `ttyHS0` `on/active`).
- After re-init the LE mouse was *Paired/Bonded/Trusted* but did not auto-reconnect within 15 s; explicit `bluetoothctl connect <addr>` restored `Connected: yes` and HID (`input14`/`hidraw4`). The controller reinitialization workaround itself is preserved across clean cycles; a profile/service that does block/unblock should also reconnect trusted input devices (or the user wiggles the mouse).
- Wake from mouse activity with `control=on` uses active HCI/UART path; the mouse works after reconnect. Human physical wake latency was not instrumented (requires moving the mouse); `control=on` means no UART autosuspend is involved.

## 3. Other peripherals (no changes made)

- UFS (`1d84000.ufshc`) runtime PM remains `suspended`/`auto` at idle (from 5.1 inventory).
- USB gadget/controller (`a600000.ssusb`, `dwc3`) is `active` because USB‑NCM/telnet measurement transport is connected; this is an unavoidable measurement-path load.
- Touch/keyboard (`nt36532_touch`, `xiaomi_touch`, `xiaomi_keyboard_driver`), audio, sensors, DMA/interconnect: left untouched; no autosuspend rules were added. No device-specific justification/testing was available in this checkpoint, so default runtime PM is retained.
- `msm_drm`/`sde_cesta`/KGSL: display blanking and GPU idle covered in `GPU_PM.md`; KGSL runtime status remains `unsupported` (driver-managed).

## 4. Checkpoint 5.5 outcome / profile inputs

- **Validated working:** Wi‑Fi association stays stable through extended idle; `power_save on` and driver CNSS runtime suspend (`resume_count`/`suspend_count`, 0 errors) work as-is; BT mouse connected and usable; accepted Orne init preserved.
- **Do not do:** do not set GENI UART `power/control=auto` while attached (HCI tx timeouts); do not use <~3 s rfkill block/unblock (incomplete detach → HCI reset timeout); do not disable Wi‑Fi power save aggressively.
- **Safe/optional profile inputs (for 5.8):** keep Wi‑Fi powersave on; optionally reduce NetworkManager background scan frequency/connectivity checks only after measuring; leave BT UART on; after deliberate BT block/unblock, reconnect trusted HID; preserve default rfkill policy unless profile overrides.
- **Open:** exact attribution of the +504 mW screen-on Wi‑Fi/BT association cost (isolate mouse vs Wi‑Fi traffic/scanning in 5.6/5.8); WPSS/SoC sleep residency counters are still not exposed (CNSS runtime PM counters are the only per-radio suspend evidence); physical mouse wake latency and touch/audio/sensor runtime PM remain unverified.
