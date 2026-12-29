# Phase 5.0 — Checkpoint 5.4 — GPU, display and interconnect runtime PM (first pass)

**Device/rootfs:** Xiaomi Pad 8 (`yupei`), accepted Phase 4.5 **v22** rootfs, Phase 3 kernel `6.6.118-4k #20`, GNOME native Wayland.
**Clean boot:** yes (after Checkpoint 5.3 `qcom_lpm` investigation was cleared by reboot to v22; no qcom_lpm loaded for these tests).
**Telemetry:** minimal ADSP + stock battery-gauge closure (`scripts/bootstrap_telemetry.sh`).

## 1. Safe display blanking — implemented and verified

The standalone GNOME session runs `gnome-shell` (Wayland/Mutter) without `gnome-session`/`gsd-power`, so standard desktop idle blanking does not work (`idle-delay` did not blank; `org.gnome.ScreenSaver.SetActive` failed with `org.gnome.Shell.ScreenShield` ServiceUnknown — evidence `evidence/screen_blank_probe.txt`). The safe control path is Mutter's own `DisplayConfig` D-Bus interface, which owns DRM master:

- **Blank:** set property `PowerSaveMode = 3` (off) on `org.gnome.Mutter.DisplayConfig` at `/org/gnome/Mutter/DisplayConfig`.
- **Unblank:** set `PowerSaveMode = 0` (on).
- Implemented as `scripts/yupei-display.py {status,set-refresh N,blank,unblank}` (run as user `yupei` on the session bus).
- This mirrors the Arch `screen-power` helper (`panel_power off/on`) from `ARCH_REFERENCE` and does **not** write DRM ioctls directly, does not kill/restart the compositor, and does not force any hardware power domain register.

**Observed effect of `blank` (2 s after command; `evidence/phase5.4_blank_cycles.txt`, `phase5.4_summary.json`):**

| Signal | Blanked | After unblank |
|---|---|---|
| Mutter `PowerSaveMode` | `3` | `0` |
| `/sys/class/backlight/panel0-backlight/bl_power` | `4` | `0` |
| `brightness` | `307` (unchanged) | `307` (unchanged) |
| `/sys/kernel/debug/dri/0/state` CRTC | `active=0`, `mode: ""` | `active=1`, `mode: "3200x2136x120vid": 120` |
| DRM connector view in tool | `enabled=disabled`, `dpms=Off`, `active_mode=null` | enabled, `dpms=On`, active mode restored |
| `gnome-shell` PID | `12513` before/after 5 cycles | unchanged |

**Repeated cycles:** 5 × (blank → 1 s → unblank → 1 s) completed; each cycle showed `PowerSaveMode 3 → 0`, `bl_power 4 → 0`, brightness preserved; final state `PowerSaveMode=0`, active mode 120 Hz, `gnome-shell` PID unchanged (`12513`), `systemd is-system-running=running`, 0 failed units, ADSP still running. Raw: `evidence/phase5.4_blank_cycles.txt`.

**Caveats:**

- The current test verified display/backlight/CRTC restoration and session/compositor health, **not** touch input after unblank or human visual confirmation; those require physical checks (user can confirm the screen visibly returned).
- **KGSL `reset_count` increased during the session** (14 → 33 across the 60/120/blank runs and cycles; +7 during the 5 blank/unblank cycles, then stable at 33 over a 10 s idle check). `dmesg` had no KGSL/Adreno fault/hang lines and no GPU errors; `gnome-shell` never restarted and GPU resumed at 264 MHz / 0 % busy. The meaning of `reset_count` increments (likely GPU power-collapse/resume accounting in this vendor KGSL) needs confirmation; it is recorded as an open item, not dismissed.
- **GPU-intensive rendering → inactivity transitions** (e.g. `gpu-bench`/GL workload followed by idle) are not yet tested; only display blank/unblank and refresh changes were exercised.

## 2. Refresh-rate comparison — 60 Hz vs 120 Hz

**Method:** `scripts/yupei-display.py set-refresh 60|120` uses `org.gnome.Mutter.DisplayConfig.GetCurrentState` + `ApplyMonitorsConfig(serial, method=1 /* temporary */, logical_monitors, {})` for connector `DSI-1` mode `3200x2136@60.000` / `3200x2136@120.000`. Applied changes verified both by Mutter status and by `/sys/kernel/debug/dri/0/state` active CRTC mode (`3200x2136x60vid` / `3200x2136x120vid`). `method=1` is temporary (no persistent monitors.xml written).

**Identical conditions for all runs** (`evidence/phase5.4_conditions_before.json` / `_after.json`): screen on, brightness **307/4095**, USB connected (USB-NCM + telnet monitoring), Wi‑Fi down/unassociated, Bluetooth `hci0` present/unblocked, no peripheral connected during the 5.4 runs (Logi M196 connected later at uptime 783.7 s; 5.4 ended at uptime 552.8 s), CPUFreq all policies **performance**, cpuidle `menu`, ADSP telemetry running; 10 s settle after mode switch; 6 s between runs; 3 runs × 30 s at 5 s interval per mode.

| Mode | Runs (mW) | Mean ± SD (mW) | CPU % | IRQ/s | GPU busy % | GPU freq | Thermal max |
|---|---|---:|---:|---:|---|---|---|
| **60 Hz** | 2040.7 / 2099.2 / 2016.9 | **2052.2 ± 42.3** | 0.26 | 408 (495, 366, 362) | 0 / 0 / 7* | 264 MHz | 65.6 °C (cpu-2-0-1) |
| **120 Hz** | 2663.5 / 2565.4 / 2654.9 | **2627.9 ± 54.3** | 0.27 | 367 (380, 363, 358) | 0 / 0 / 0 | 264 MHz | 66.4 °C (cpu-2-0-1) |

\* 60 Hz run 1 GPU busy 7 % and elevated IRQ/s (495.7) are startup/background transient; runs 2–3 settled at 0 % busy and ~364 IRQ/s.

**Result:** switching the panel from 120 Hz to 60 Hz at identical brightness and workload reduces mean battery discharge by **575.7 mW (−21.9 %)**. CPU utilisation and GPU frequency/busy are unchanged (GPU remains idle at 264 MHz); the difference is display/panel scan-out/DSI clock power. Thermal max is similar (heavy display heat; cpu-2-0-1 ~65–66 °C). This is a strong, safe, reversible userspace lever for Battery Saver (Checkpoint 5.8) while keeping native Wayland/Turnip/Zink intact.

Raw: `evidence/phase5.4_refresh60_run{1,2,3}.json`, `phase5.4_refresh120_run{1,2,3}.json`, `phase5.4_summary.json`.

## 3. Screen-off / system-awake baseline (safe blanking)

With the display blanked through Mutter (`PowerSaveMode=3`, CRTC off, `bl_power=4`) and the system still awake (no suspend), 2 × 30 s runs (`evidence/phase5.4_blanked_run{1,2}.json`):

- Run 1: **703.7 mW** mean (intervals 953/780/586/586/1030/287 mW) — immediately after blanking, includes background settling and a burst at interval 5.
- Run 2: **323.6 mW** mean (intervals 235/275/546/291/247/348 mW); IRQ/s 72.3 (vs ~380 screen-on), CPU 0.10 %, GPU 0 % @ 264 MHz, thermal max 62.4 °C falling.
- Display state while blanked: connector connected but `disabled`, `dpms=Off`, `active_mode=null`; brightness unchanged 307, `bl_power=4`. `PowerSaveMode` restored to 0 afterwards; 120 Hz restored.

So the panel off saves the large majority of screen-on power on this device (~2.6 W → ~0.3–0.7 W in this still-awake, USB-connected state). Remaining ~0.3 W has noticeable variance likely from periodic WLAN scans/background activity (dmesg showed wcn7750 scan starts/completions even with `wlan0` down) and USB-NCM active; this is a target for Checkpoints 5.5/5.6/5.7. **No SoC-level deep-idle claim is made from this number** — only that the display is off and the CPU/SoC is still awake.

## 4. GPU / KGSL / interconnect observations

- KGSL `msm-adreno-tz` keeps the GPU at **264 MHz (minimum)** with `gpu_busy_percentage=0` in every settled idle sample (60 Hz, 120 Hz, blanked); only the initial 60 Hz run showed 7 % busy transiently.
- GPU power/runtime PM remains `power/runtime_status=unsupported` (KGSL managed). `gpu_cc_cx_gdsc`, `gmu`, `kgsl-smmu`, `gx_clkctl_gx_gdsc` GDSCs were off/suspended in the 5.1 inventory; `sde_cesta` is suspended while idle except active display path. No GPU frequency scaling policy was changed.
- Blanking/unblanking and mode switches are driven by Mutter atomic commits; GNOME Shell remained same PID and native Wayland; no compositor restart/reboot was required.
- `kgsl-3d0/reset_count`: 14 at 60 Hz run1 → 33 after blank cycles; stable over a 10 s post-test idle; no dmesg KGSL fault lines. Investigate counter semantics before claiming fault-free GPU suspend/resume.

## 5. Checkpoint 5.4 status / next

**Done / observed:** safe reversible display blanking via Mutter (`PowerSaveMode`), 60 Hz vs 120 Hz validated through Mutter and KMS state, 3-run power comparison at identical conditions (`−575.7 mW` at 60 Hz), screen-off awake power (~0.32–0.70 W, high variance), repeated 5× blank/unblank cycles with restored compositor/display state.

**Still to do in 5.4 / later:** GPU-intensive workload → idle transitions (resume without reboot/compositor restart), verification of touch after unblank, tracking down `gnome_shell` vs `gsd-power` display idle integration (desktop automatic blanking still absent), `reset_count` semantics, and interconnect/bandwidth vote inspection under blank/60 Hz vs 120 Hz. Profiles (5.8) can safely set 60 Hz temporarily via `ApplyMonitorsConfig(method=1)` and blank/unblank via `PowerSaveMode`, with a single policy owner and restoration on profile exit.
