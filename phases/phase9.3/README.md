# Phase 9.3 — Battery charge limiter (80 %) in `yupei-pogo-governor` + GNOME Settings

## Result

Battery charging is now capped at **80 %** by the existing std-only Rust daemon
`yupei-pogo-governor` (extended in place; no new daemon, no extra crates). It is
exposed in GNOME Settings 48 as **Power → Battery Charging → Preserve Battery
Health / Maximize Charge** and was tested live on the tablet, including the
toggle path as the desktop user `yupei`.

Final state on the tablet (2026-12-22 01:43 UTC):

- `yupei-pogo-governor` **0.2.1**, SHA-256
  `e3b99f95b654c1b4e3de5bb2932adc6f937bbc68f7d08c834de2ae34027facf`
- UPower battery properties: `ChargeThresholdSupported=true`,
  `ChargeThresholdEnabled=true`, `ChargeStartThreshold=79`,
  `ChargeEndThreshold=80`
- `yupei-pogo-governor.service`, `upower.service`, `yupei-battery-guard.service`
  all active and enabled; `NeedDaemonReload=no`
- Limiter **enabled** via UPower; tablet was at 64 % and charging (it will stop
  when displayed capacity reaches 80 %, hold there while plugged, and resume
  only if displayed capacity drifts down to 79 %).
- Backup of pre-install files: `/root/yupei-phase9.3-backup-20261221-235859`
  (earlier backup `…-235825`; a later backup `…-20261222-000545` has the new drop-in).

## How it works

The vendor kernel's `mca_business_battery` driver has no standard
`charge_control_start_threshold` / `charge_control_end_threshold` sysfs files,
which UPower 1.90.9 requires for its charge-threshold API. The working vendor
control is the MCA charge-interface vote:

```sh
# observed sysfs read-back
/sys/devices/platform/soc/soc:mca_charge_interface/charge_enable
#   before: buck eff_client:online 1
#   disabled: buck eff_client:yupei-limiter 0
```

Writing `"yupei-limiter buck 0"` / `"yupei-limiter buck 1"` to `charge_enable`
makes the vendor charger strategy immediately cut/restore charging, confirmed
by its kernel logs:

```
strategy_buckchg_enable:398 0
strategy_buckchg_update_charge_status: pmic_chg_status: 7, chg_status: 0, chg_en: [0][yupei-limiter]
strategy_buckchg_enable:398 1
strategy_buckchg_update_charge_status: pmic_chg_status: 3, chg_status: 1, chg_en: [1][yupei-limiter]
```

### Rust daemon (`phases/phase8.6/pogo-governor/src/main.rs`)

The pogo panel rail governor is unchanged; the same binary now also runs a
battery tick every 4 × 250 ms = ~1 s:

- Reads `/var/lib/upower/charging-threshold-status`; `"1"` means the limiter is
  enabled from GNOME Settings, `"0"`/absent means unrestricted charging.
- Reads the end threshold from the fake UPower sysfs file (allowed range
  1–80 %, capped at 80). The udev rule supplies `CHARGE_LIMIT="79,80"`.
- Holds at the cap with a 1 % band: stop charging when displayed
  `capacity >= limit`, resume only when `capacity <= limit - 1` (at the final
  80 % setting: stop at 80 %, resume at 79 %). There is no 75 % recharge cycle.
- Owns its charger vote under user `yupei-limiter`; restores `buck 1` when the
  GNOME toggle is turned off, even if the limiter was holding the battery.
- Mirrors effective status to `/run/yupei/battery/status`: when holding the
  limiter it writes `Not charging` (only if raw status is `Charging`), otherwise
  it copies the raw status. UPower sees this bind-mounted file and reports
  `State=5` (`pending-charge` / not charging) instead of falsely saying charging.
- `--prepare-upower` creates the fake threshold files and mirrors SW_LID input
  capability paths into `/run/yupei/upower-sys` for UPower's lid detector.

### UPower / GNOME Settings bridge (no binary patch)

UPower 1.90.9 has a test hook `UMOCKDEV_DIR` used in two places:
`up-device-supply-battery.c` prefixes only the charge-threshold **write** path
with it, and `up-input.c` prefixes the lid input sysfs path. The drop-in
`upower.service.d/yupei.conf` sets:

```
Environment=UMOCKDEV_DIR=/run/yupei/upower-sys
ExecStartPre=/usr/local/bin/yupei-pogo-governor --prepare-upower
```

- udev rule `70-yupei-battery-charge-limit.rules` sets
  `CHARGE_LIMIT="79,80"` on `SUBSYSTEM=="power_supply", KERNEL=="battery"`.
  UPower then reports `ChargeThresholdSupported=true`,
  `ChargeStartThreshold=79`, `ChargeEndThreshold=80` to GNOME Settings.
- When GNOME Settings calls `org.freedesktop.UPower.Device.EnableChargeThreshold`,
  UPower writes `/var/lib/upower/charging-threshold-status` and writes
  `79,80` (enable) or `0,100` (disable) into the fake threshold files under
  `/run/yupei/upower-sys/sys/devices/platform/soc/soc:mca_business_battery/power_supply/battery/`.
  All real battery readings still come from real sysfs.
- `prepare_lid_symlinks()` in the Rust daemon mirrors any input device exposing
  `SW_LID` (here `xiaomi-hall`) under the fake root, so UPower still reports
  `LidIsPresent=true` / `LidIsClosed=false` as before.
- Existing `current_now` bind-mount fix is preserved; a second bind mount
  overlays `/run/yupei/battery/status` over UPower's battery status view.
- `tmpfiles.d/yupei-battery-limiter.conf` creates `/run/yupei/battery/status`
  before UPower starts (required because systemd sets up bind-mount sources
  before `ExecStartPre`).
- `polkit-1/rules.d/70-yupei-battery-limiter.rules` allows user `yupei` to call
  `org.freedesktop.UPower.enable-charging-limit`. Without it, GNOME Settings'
  toggle fails with `Operation is not allowed` because the custom GNOME session
  is not an active seat0 logind session (verified: before the rule,
  `runuser -u yupei -- busctl … EnableChargeThreshold` returned an error; after
  the rule, enable/disable both return 0).

## Files

- `artifacts/yupei-pogo-governor-aarch64` — built AArch64 binary
  (`e3b99f95…27facf`), SHA-256 in `artifacts/SHA256SUMS`.
- `70-yupei-battery-charge-limit.rules` → `/etc/udev/rules.d/`
- `yupei-battery-limiter.tmpfiles.conf` → `/etc/tmpfiles.d/`
- `upower-yupei.conf` → `/etc/systemd/system/upower.service.d/yupei.conf`
- `70-yupei-battery-limiter.rules` → `/etc/polkit-1/rules.d/`
- `install-battery-limiter.sh` — backup + install + reload/restart script.
- `evidence/` — live tablet outputs from the validation below.

## Validation (live tablet)

- `evidence/final-state.txt` — installed hashes, services, udev `CHARGE_LIMIT=79,80`,
  UPower properties `Supported=true`, `Enabled=true`, `Start=79`, `End=80`,
  fake files `79/80`, state `1`, real `charge_enable=… 1`, capacity 64 %,
  UPower `-d` summary, mirror `Charging`, lid preserved.
- `evidence/engine-hold-band-64.txt` — real hardware stop at 64 % with synthetic
  fake end `64`: `charge_type Fast → N/A`, `charge_enable … 1 → … 0`, mirror
  `Charging → Not charging`, UPower `State 1 → 5` held 35 s; kernel
  `strategy_buckchg_enable:398 0` / `pmic_chg_status 7, chg_status 0`. Changing
  fake end to `65` released charging at exactly the 1 % lower band (`64 <=
  65-1`): `charge_enable=1`, mirror `Charging`, UPower `State=1`, kernel
  `strategy_buckchg_enable:398 1` / `chg_status 1`. Final end restored to `80`.
- `evidence/toggle-coldstart.txt` — as user `yupei` via D-Bus
  (`EnableChargeThreshold false/true`, both `rc=0`), including simulated `/run`
  loss while disabled (`fake=0,100`, state 0, UPower enabled false) and while
  enabled (`fake=79,80`, state 1, UPower enabled true); lid properties stay
  `LidIsClosed=false`, `LidIsPresent=true`.
- Earlier 59 % stop/resume and UPower-state checks plus the 30-cycle pogo soak
  remain valid for the shared mechanism; the hold setting now is 80 % / resume
  79 %.

### Not yet waited for

The tablet was at 64 % and UPower estimated several hours to full, so the
literal physical stop at displayed **80 %** has not yet been observed. The same
code and hardware control were validated at 64 % via the temporary threshold
above; the final configuration is enabled at 80 % and will stop and hold there
automatically.

## Install / revert

Install (as root on the tablet, with this directory present):

```sh
sh install-battery-limiter.sh
```

Revert: toggle **Maximize Charge** in GNOME Settings first (or call
`EnableChargeThreshold false`), then restore the backed-up
`/usr/local/bin/yupei-pogo-governor` and `upower.conf`; remove the udev rule,
tmpfiles and polkit rule; `systemctl daemon-reload`; restart
`yupei-pogo-governor` and `upower`. Pre-hold80 files are in
`/root/yupei-phase9.3-hold80-backup-20261222-014018`; the original
pre-phase-9.3 files are in `/root/yupei-phase9.3-backup-20261221-235859`.
