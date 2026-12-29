// Yupei pogo keyboard power governor and battery charge limiter.
//
// Watches the DSI panel DPMS state. When the panel is blanked (lid close or
// power-button screen off) it cuts the two pogo rails through the small
// yupei_pogo_pm kernel helper while leaving the vendor driver bound. The
// helper cuts/restores the pogo 3.3 V vdd rail (pmxr2230_l22); the 1.8 V dvdd
// core rail (pmxr2230_l23) stays enabled so the MCU keeps its RAM firmware.
//
// Battery charge limiter:
// GNOME Settings 48 + UPower 1.90 expose "Battery Charging -> Preserve
// Battery Health" only when UPower sees the udev property CHARGE_LIMIT on the
// battery and can write charge_control_{start,end}_threshold files. This
// vendor kernel has neither standard threshold file, but has the MCA charge
// interface vote (charge_enable). UPower is pointed at a small writable fake
// sysfs root through its test hook UMOCKDEV_DIR (upower.service), while the
// limiter itself enforces the 80% cap through mca_charge_interface.
//
// Rust std only: no external crates, no unsafe.

use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::os::unix::fs::{symlink, PermissionsExt};
use std::path::Path;
use std::thread;
use std::time::{Duration, Instant};

const DPMS_PATH: &str = "/sys/class/drm/card0-DSI-1/dpms";
const POGO_CTL: &str = "/dev/yupei_pogo_pm";
const REGULATOR_DIR: &str = "/sys/class/regulator";
const RAIL_NAMES: [&str; 1] = ["pmxr2230_l22"];
const POLL_INTERVAL: Duration = Duration::from_millis(250);
const BATTERY_TICK_LOOPS: u32 = 4; // one battery/limiter tick per ~1 s

const BATTERY_DIR: &str = "/sys/class/power_supply/battery";
const CHARGE_ENABLE_PATH: &str =
    "/sys/devices/platform/soc/soc:mca_charge_interface/charge_enable";
const CHARGE_LIMIT_USER: &str = "yupei-limiter";
const DEFAULT_CHARGE_LIMIT: u8 = 80;
const CHARGE_HOLD_BAND: u8 = 1;

// UPower runs with UMOCKDEV_DIR=/run/yupei/upower-sys. Its
// up-device-supply-battery.c prefixes only the charge-threshold write path
// with UMOCKDEV_DIR, so these files are regular files while every battery
// reading still comes from real sysfs.
const UPOWER_FAKE_ROOT: &str = "/run/yupei/upower-sys";
const UPOWER_FAKE_BATTERY_DIR: &str =
    "/run/yupei/upower-sys/sys/devices/platform/soc/soc:mca_business_battery/power_supply/battery";
const THRESHOLD_START_PATH: &str =
    "/run/yupei/upower-sys/sys/devices/platform/soc/soc:mca_business_battery/power_supply/battery/charge_control_start_threshold";
const THRESHOLD_END_PATH: &str =
    "/run/yupei/upower-sys/sys/devices/platform/soc/soc:mca_business_battery/power_supply/battery/charge_control_end_threshold";
const THRESHOLD_STATE_PATH: &str = "/var/lib/upower/charging-threshold-status";
const UPOWER_STATUS_MIRROR: &str = "/run/yupei/battery/status";

fn read_trimmed(path: &str) -> io::Result<String> {
    Ok(fs::read_to_string(path)?.trim().to_string())
}

fn panel_is_on() -> io::Result<bool> {
    match read_trimmed(DPMS_PATH)?.as_str() {
        "On" => Ok(true),
        "Off" | "Standby" | "Suspend" => Ok(false),
        other => Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("unexpected DPMS state: {other}"),
        )),
    }
}

fn rails_all_enabled() -> Option<bool> {
    let mut seen = 0usize;
    let mut enabled = 0usize;
    for entry in fs::read_dir(REGULATOR_DIR).ok()? {
        let entry = entry.ok()?;
        let dir = entry.path();
        let name = match fs::read_to_string(dir.join("name")) {
            Ok(v) => v.trim().to_string(),
            Err(_) => continue,
        };
        if RAIL_NAMES.iter().any(|rail| *rail == name) {
            seen += 1;
            if fs::read_to_string(dir.join("state"))
                .map(|s| s.trim() == "enabled")
                .unwrap_or(false)
            {
                enabled += 1;
            }
        }
    }
    if seen == RAIL_NAMES.len() {
        Some(enabled == RAIL_NAMES.len())
    } else {
        None
    }
}

fn write_str(path: &str, value: &str) -> io::Result<()> {
    let mut file = OpenOptions::new().write(true).open(path)?;
    file.write_all(value.as_bytes())?;
    file.flush()
}

fn do_pogo_off() -> io::Result<()> {
    write_str(POGO_CTL, "vdd_off\n")
}

fn do_pogo_on() -> io::Result<()> {
    write_str(POGO_CTL, "vdd_on\n")?;
    thread::sleep(Duration::from_millis(50));
    Ok(())
}

fn prepare_pogo_on() -> io::Result<()> {
    if rails_all_enabled() == Some(true) {
        return Ok(());
    }
    write_str(POGO_CTL, "vdd_on\n")?;
    thread::sleep(Duration::from_millis(50));
    Ok(())
}

// ---------------------------------------------------------------------------
// Battery charge limiter (GNOME Settings / UPower bridge)
// ---------------------------------------------------------------------------

fn threshold_state_enabled() -> bool {
    read_trimmed(THRESHOLD_STATE_PATH)
        .map(|v| v == "1")
        .unwrap_or(false)
}

fn read_threshold(path: &str) -> Option<u8> {
    read_trimmed(path).ok()?.parse::<u8>().ok()
}

fn ensure_threshold_file(path: &str, default_value: u8) -> io::Result<()> {
    match OpenOptions::new().write(true).create_new(true).open(path) {
        Ok(mut file) => {
            file.write_all(format!("{default_value}\n").as_bytes())?;
            file.flush()?;
            let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o644));
            Ok(())
        }
        Err(e) if e.kind() == io::ErrorKind::AlreadyExists => Ok(()),
        Err(e) => Err(e),
    }
}

fn prepare_lid_symlinks() -> io::Result<()> {
    // With UMOCKDEV_DIR set, UPower's lid detector looks for input switch
    // capabilities below UMOCKDEV_DIR + sysfs-path. Mirror every input device
    // exposing SW_LID (bit 0) so UPower still sees the xiaomi-hall lid switch.
    let input_dir = Path::new("/sys/class/input");
    let entries = match fs::read_dir(input_dir) {
        Ok(rd) => rd,
        Err(_) => return Ok(()),
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if !name.starts_with("input") {
            continue;
        }
        let cap_path = entry.path().join("capabilities/sw");
        let Ok(caps) = fs::read_to_string(&cap_path) else {
            continue;
        };
        let has_lid = caps
            .split_whitespace()
            .next()
            .and_then(|word| u64::from_str_radix(word, 16).ok())
            .map(|bits| bits & 1 != 0)
            .unwrap_or(false);
        if !has_lid {
            continue;
        }
        let Ok(real) = fs::canonicalize(entry.path()) else {
            continue;
        };
        let real_str = real.to_string_lossy();
        let Some(rel) = real_str.strip_prefix('/') else {
            continue;
        };
        let link_path = Path::new(UPOWER_FAKE_ROOT).join(rel);
        if let Some(parent) = link_path.parent() {
            fs::create_dir_all(parent)?;
        }
        match fs::symlink_metadata(&link_path) {
            Ok(meta) => {
                if meta.file_type().is_symlink()
                    && fs::read_link(&link_path).ok().as_deref() == Some(real.as_path())
                {
                    continue;
                }
                let _ = fs::remove_file(&link_path);
            }
            Err(_) => {}
        }
        symlink(&real, &link_path)?;
    }
    Ok(())
}

fn ensure_upower_status_file() -> io::Result<()> {
    if Path::new(UPOWER_STATUS_MIRROR).exists() {
        return Ok(());
    }
    if let Some(parent) = Path::new(UPOWER_STATUS_MIRROR).parent() {
        fs::create_dir_all(parent)?;
    }
    let raw = read_trimmed(&format!("{BATTERY_DIR}/status")).unwrap_or_else(|_| "Unknown".into());
    fs::write(UPOWER_STATUS_MIRROR, format!("{raw}\n"))?;
    let _ = fs::set_permissions(
        UPOWER_STATUS_MIRROR,
        fs::Permissions::from_mode(0o644),
    );
    Ok(())
}

fn prepare_upower_paths() -> io::Result<()> {
    fs::create_dir_all(UPOWER_FAKE_BATTERY_DIR)?;

    // UPower reads CHARGE_LIMIT="79,80" from udev and writes those values to
    // these files while "Preserve Battery Health" is enabled; when disabled it
    // writes 0 and 100. Keep existing runtime values if /run is still live.
    let state_enabled = threshold_state_enabled();
    let (start_default, end_default) = if state_enabled {
        (DEFAULT_CHARGE_LIMIT - CHARGE_HOLD_BAND, DEFAULT_CHARGE_LIMIT)
    } else {
        (0, 100)
    };
    ensure_threshold_file(THRESHOLD_START_PATH, start_default)?;
    ensure_threshold_file(THRESHOLD_END_PATH, end_default)?;

    prepare_lid_symlinks()?;
    ensure_upower_status_file()?;
    Ok(())
}

fn current_charge_limit() -> Option<u8> {
    // UPower's charging-threshold-status is the authoritative on/off state.
    // The fake end-threshold file can override the percentage while enabled,
    // but the UI contract limits it to never exceed 80%.
    if !threshold_state_enabled() {
        return None;
    }
    match read_threshold(THRESHOLD_END_PATH) {
        Some(v) if (1..=DEFAULT_CHARGE_LIMIT).contains(&v) => Some(v),
        _ => Some(DEFAULT_CHARGE_LIMIT),
    }
}

fn battery_capacity() -> Option<u8> {
    read_trimmed(&format!("{BATTERY_DIR}/capacity"))
        .ok()?
        .parse::<u8>()
        .ok()
        .filter(|v| *v <= 100)
}

fn charge_interface_state() -> Option<(String, u8)> {
    let contents = fs::read_to_string(CHARGE_ENABLE_PATH).ok()?;
    for line in contents.lines() {
        let fields: Vec<&str> = line.split_whitespace().collect();
        if fields.len() >= 3 && fields[0] == "buck" {
            let user = fields[1]
                .strip_prefix("eff_client:")
                .unwrap_or(fields[1])
                .to_string();
            let value = fields.last()?.parse::<u8>().ok()?;
            return Some((user, value));
        }
    }
    None
}

fn set_charge_enabled(enabled: bool) -> io::Result<()> {
    // mca_charge_interface charge_enable accepts "<user> <type> <0|1>".
    // Writing buck=0 is confirmed by the vendor log:
    //   strategy_buckchg_enable:398 0
    //   pmic_chg_status: 7, chg_status: 0, chg_en: [0][yupei-limiter]
    // Writing buck=1 restores chg_status 1. The vote is per-user and the
    // vendor charger strategy reacts immediately.
    let value = if enabled { 1 } else { 0 };
    write_str(
        CHARGE_ENABLE_PATH,
        &format!("{CHARGE_LIMIT_USER} buck {value}\n"),
    )
}

struct BatteryLimiter {
    stopped: bool,
    last_error: Option<String>,
}

impl BatteryLimiter {
    fn new() -> Self {
        let stopped = matches!(
            charge_interface_state(),
            Some((ref user, 0)) if user.as_str() == CHARGE_LIMIT_USER
        );
        Self {
            stopped,
            last_error: None,
        }
    }

    fn note_error(&mut self, msg: String) {
        if self.last_error.as_deref() != Some(msg.as_str()) {
            eprintln!("yupei-pogo-governor: {msg}");
            self.last_error = Some(msg);
        }
    }

    fn clear_error(&mut self) {
        self.last_error = None;
    }

    fn update_upower_status(&mut self) {
        let Ok(raw) = read_trimmed(&format!("{BATTERY_DIR}/status")) else {
            return;
        };
        let desired = if self.stopped && raw == "Charging" {
            "Not charging"
        } else {
            raw.as_str()
        };
        let current = fs::read_to_string(UPOWER_STATUS_MIRROR)
            .map(|v| v.trim().to_string())
            .unwrap_or_default();
        if current == desired {
            return;
        }
        if let Err(e) = fs::write(UPOWER_STATUS_MIRROR, format!("{desired}\n")) {
            self.note_error(format!("cannot update UPower status mirror: {e}"));
        }
    }

    fn tick(&mut self) {
        let limit = current_charge_limit();
        let Some(capacity) = battery_capacity() else {
            self.update_upower_status();
            return;
        };
        let current = charge_interface_state();
        let owned_stopped = matches!(
            current,
            Some((ref user, 0)) if user.as_str() == CHARGE_LIMIT_USER
        );

        let limit_text = match limit {
            Some(v) => format!("{v}%"),
            None => "off".to_string(),
        };
        let want_stopped = match limit {
            Some(end) => {
                if self.stopped {
                    capacity > end.saturating_sub(CHARGE_HOLD_BAND)
                } else {
                    capacity >= end
                }
            }
            None => false,
        };

        if want_stopped {
            if !owned_stopped {
                match set_charge_enabled(false) {
                    Ok(()) => {
                        self.stopped = true;
                        self.clear_error();
                        println!(
                            "yupei-pogo-governor: battery limiter engaged at {capacity}% (limit {limit_text}) -> charging disabled"
                        );
                    }
                    Err(e) => self.note_error(format!(
                        "battery limiter could not disable charging at {capacity}%: {e}"
                    )),
                }
            } else {
                self.stopped = true;
            }
        } else if self.stopped || owned_stopped {
            // Resume when the configured limit is off, or when the battery has
            // drifted 1% below the cap. The cap is meant to be held at 80%,
            // not to cycle down to 75% and recharge like a 5% hysteresis.
            match set_charge_enabled(true) {
                Ok(()) => {
                    if self.stopped || owned_stopped {
                        println!(
                            "yupei-pogo-governor: battery limiter released at {capacity}% (limit {limit_text}) -> charging enabled"
                        );
                    }
                    self.stopped = false;
                    self.clear_error();
                }
                Err(e) => {
                    self.note_error(format!(
                        "battery limiter could not enable charging at {capacity}%: {e}"
                    ));
                    // Keep stopped=true if we believed we were holding it off
                    // so the next tick retries instead of leaving it disabled.
                    if owned_stopped {
                        self.stopped = true;
                    }
                }
            }
        } else {
            self.stopped = false;
        }

        self.update_upower_status();
    }
}

// ---------------------------------------------------------------------------
// Pogo panel governor
// ---------------------------------------------------------------------------

fn main() {
    if std::env::args().any(|arg| arg == "--prepare-upower") {
        match prepare_upower_paths() {
            Ok(()) => return,
            Err(e) => {
                eprintln!("yupei-pogo-governor: --prepare-upower failed: {e}");
                std::process::exit(1);
            }
        }
    }
    if std::env::args().any(|arg| arg == "--prepare-on") {
        match prepare_pogo_on() {
            Ok(()) => return,
            Err(e) => {
                eprintln!("yupei-pogo-governor: --prepare-on failed: {e}");
                std::process::exit(1);
            }
        }
    }
    if std::env::args().any(|arg| arg == "--version") {
        println!("yupei-pogo-governor 0.2.1 (hold-at-limit charge limiter)");
        return;
    }

    // Make the UPower fake threshold files / lid symlinks available as early
    // as possible; the UPower unit also calls --prepare-upower before start.
    if let Err(e) = prepare_upower_paths() {
        eprintln!("yupei-pogo-governor: warning: UPower preparation failed: {e}");
    }

    if !Path::new(POGO_CTL).exists() {
        eprintln!("yupei-pogo-governor: missing {POGO_CTL}; is the helper module loaded?");
        std::process::exit(1);
    }

    let mut limiter = BatteryLimiter::new();
    limiter.tick();
    let mut battery_loops: u32 = 0;

    let mut initial_on = match panel_is_on() {
        Ok(v) => v,
        Err(e) => {
            eprintln!("yupei-pogo-governor: cannot read DPMS ({e}); assuming On");
            true
        }
    };

    // At boot the service can start a few seconds before GNOME sets the panel
    // to On. Do not cut the rails during that short initialization window.
    if !initial_on {
        let deadline = Instant::now() + Duration::from_secs(10);
        while Instant::now() < deadline {
            if battery_loops % BATTERY_TICK_LOOPS == 0 {
                limiter.tick();
            }
            battery_loops = battery_loops.wrapping_add(1);
            thread::sleep(POLL_INTERVAL);
            if let Ok(true) = panel_is_on() {
                initial_on = true;
                break;
            }
        }
    }

    // Reconcile once at startup without forcing a firmware reload when the
    // rails are already powered normally.
    let mut pogo_on = if initial_on {
        if rails_all_enabled() == Some(false) {
            match do_pogo_on() {
                Ok(()) => {
                    println!("yupei-pogo-governor: restored pogo vdd rail");
                    true
                }
                Err(e) => {
                    eprintln!("yupei-pogo-governor: startup power-on failed: {e}");
                    false
                }
            }
        } else {
            true
        }
    } else {
        match do_pogo_off() {
            Ok(()) => {
                println!("yupei-pogo-governor: panel Off at startup; pogo vdd rail cut");
                false
            }
            Err(e) => {
                eprintln!("yupei-pogo-governor: startup power-off failed: {e}");
                true
            }
        }
    };

    let mut display_on = initial_on;
    let mut off_since: Option<Instant> = None;

    loop {
        if battery_loops % BATTERY_TICK_LOOPS == 0 {
            limiter.tick();
        }
        battery_loops = battery_loops.wrapping_add(1);

        match panel_is_on() {
            Ok(true) => {
                off_since = None;
                if !display_on {
                    display_on = true;
                    if rails_all_enabled() == Some(true) {
                        pogo_on = true;
                        println!("yupei-pogo-governor: panel On -> pogo already restored before unblank");
                    } else {
                        match do_pogo_on() {
                            Ok(()) => {
                                pogo_on = true;
                                println!("yupei-pogo-governor: panel On -> pogo vdd rail restored");
                            }
                            Err(e) => {
                                eprintln!("yupei-pogo-governor: panel On action failed: {e}");
                            }
                        }
                    }
                } else if !pogo_on {
                    if rails_all_enabled() == Some(true) {
                        pogo_on = true;
                        println!("yupei-pogo-governor: pogo vdd rail externally restored");
                    } else {
                        match do_pogo_on() {
                            Ok(()) => {
                                pogo_on = true;
                                println!("yupei-pogo-governor: retry -> pogo vdd rail restored");
                            }
                            Err(e) => {
                                eprintln!("yupei-pogo-governor: retry power-on failed: {e}");
                            }
                        }
                    }
                }
            }
            Ok(false) => {
                if display_on {
                    display_on = false;
                    off_since = Some(Instant::now());
                }
                if pogo_on {
                    if let Some(since) = off_since {
                        if since.elapsed() >= Duration::from_millis(1500) {
                            match do_pogo_off() {
                                Ok(()) => {
                                    pogo_on = false;
                                    off_since = None;
                                    println!("yupei-pogo-governor: panel Off -> pogo vdd rail cut after grace");
                                }
                                Err(e) => {
                                    eprintln!("yupei-pogo-governor: panel Off action failed: {e}");
                                }
                            }
                        }
                    }
                }
            }
            Err(e) => {
                eprintln!("yupei-pogo-governor: DPMS read failed: {e}");
            }
        }
        thread::sleep(POLL_INTERVAL);
    }
}
