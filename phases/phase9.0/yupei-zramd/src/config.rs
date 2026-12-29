use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

use crate::util;

#[derive(Clone, Debug, PartialEq)]
pub struct Profile {
    pub sample_ms: u64,
    pub aggregation_ms: u64,
    pub update_ms: u64,
    pub min_age_s: u64,
    pub max_nr_accesses: u64,
    pub min_region_bytes: u64,
    pub quota_ms: u64,
    pub budget_mib_s: u64,
    pub reset_interval_ms: u64,
    pub min_target_anon_mib: u64,
    pub max_targets: usize,
    pub target_refresh_s: u64,
    pub battery_scale_permil: u64,
}

impl Profile {
    pub fn age_min_intervals(&self) -> u64 {
        let age_ms = self.min_age_s.saturating_mul(1000);
        let agg = self.aggregation_ms.max(1);
        ((age_ms + agg - 1) / agg).max(1).min(u32::MAX as u64)
    }

    pub fn budget_bytes(&self) -> u64 {
        self.budget_mib_s.saturating_mul(1024 * 1024)
    }
}

#[derive(Clone, Debug)]
pub struct Config {
    pub path: PathBuf,
    pub default_profile: String,
    pub dry_run: bool,
    pub profiles: BTreeMap<String, Profile>,
    pub protected_comms: Vec<String>,
    pub protected_prefixes: Vec<String>,
    pub poll_charging_ms: u64,
    pub poll_battery_ms: u64,
    pub poll_battery_profile_ms: u64,
    pub poll_paused_ms: u64,
    pub target_min_age_ms: u64,
    pub thrash_swapin_mib_s: u64,
    pub thrash_psi_mem_avg60: f64,
    pub adaptive_hold_s: u64,
    pub adaptive_recover_s: u64,
    pub dead_targets_rebuild: usize,
    pub foreign_retry_s: u64,
}

impl Default for Config {
    fn default() -> Self {
        let mut profiles = BTreeMap::new();
        profiles.insert(
            "balanced".to_string(),
            Profile {
                sample_ms: 5,
                aggregation_ms: 100,
                update_ms: 1000,
                min_age_s: 60,
                max_nr_accesses: 0,
                min_region_bytes: 4096,
                quota_ms: 20,
                budget_mib_s: 32,
                reset_interval_ms: 1000,
                min_target_anon_mib: 8,
                max_targets: 32,
                target_refresh_s: 5,
                battery_scale_permil: 500,
            },
        );
        profiles.insert(
            "aggressive".to_string(),
            Profile {
                sample_ms: 5,
                aggregation_ms: 100,
                update_ms: 1000,
                min_age_s: 30,
                max_nr_accesses: 0,
                min_region_bytes: 4096,
                quota_ms: 40,
                budget_mib_s: 64,
                reset_interval_ms: 1000,
                min_target_anon_mib: 4,
                max_targets: 48,
                target_refresh_s: 3,
                battery_scale_permil: 750,
            },
        );
        profiles.insert(
            "battery".to_string(),
            Profile {
                sample_ms: 10,
                aggregation_ms: 200,
                update_ms: 2000,
                min_age_s: 120,
                max_nr_accesses: 0,
                min_region_bytes: 4096,
                quota_ms: 8,
                budget_mib_s: 8,
                reset_interval_ms: 1000,
                min_target_anon_mib: 12,
                max_targets: 24,
                target_refresh_s: 10,
                battery_scale_permil: 1000,
            },
        );
        Config {
            path: PathBuf::from(util::DEFAULT_CONFIG),
            default_profile: "balanced".to_string(),
            dry_run: false,
            profiles,
            protected_comms: vec![
                "gnome-shell",
                "mutter",
                "Xwayland",
                "Xorg",
                "pipewire",
                "pipewire-pulse",
                "wireplumber",
                "pulseaudio",
                "systemd",
                "systemd-journal",
                "systemd-logind",
                "systemd-udevd",
                "systemd-sleep",
                "dbus-daemon",
                "dbus-broker",
                "upowerd",
                "colord",
                "udisksd",
                "gjs",
                "gnome-session-binary",
                "gnome-session",
                "yupei-zramd",
                "yupei-touchd",
                "yupei-lid-handler",
                "yupei-pogo-governor",
                "yupei-powerkey",
                "yupei-auto-suspend",
                "foot",
                "footclient",
                "zellij",
                "opencode",
                "opencode-pty",
                "nvim",
                "vim",
                "gnome-terminal",
                "gnome-terminal-server",
            ]
            .into_iter()
            .map(String::from)
            .collect(),
            protected_prefixes: vec![
                "systemd-",
                "gsd-",
                "yupei-",
                "kdamond",
                "kworker",
                "ksoftirqd",
                "migration",
                "rcu_",
                "irq/",
                "cpuhp",
                "idle_inject",
                "watchdog",
                "kswapd",
                "kcompactd",
                "oom_reaper",
                "writeback",
                "kdevtmpfs",
                "netns",
                "kauditd",
                "khungtaskd",
                "kintegrityd",
                "kblockd",
                "kthreadd",
                "devfreq_wq",
            ]
            .into_iter()
            .map(String::from)
            .collect(),
            poll_charging_ms: 1500,
            poll_battery_ms: 2500,
            poll_battery_profile_ms: 4000,
            poll_paused_ms: 5000,
            target_min_age_ms: 10_000,
            thrash_swapin_mib_s: 4,
            thrash_psi_mem_avg60: 3.0,
            adaptive_hold_s: 15,
            adaptive_recover_s: 30,
            dead_targets_rebuild: 4,
            foreign_retry_s: 15,
        }
    }
}

#[derive(Clone, Debug)]
struct RawTable {
    sections: BTreeMap<String, BTreeMap<String, String>>,
}

impl RawTable {
    fn get(&self, section: &str, key: &str) -> Option<String> {
        self.sections.get(section).and_then(|s| s.get(key)).cloned()
    }
}

fn strip_comment(line: &str) -> String {
    let mut out = String::new();
    let mut in_quote = false;
    let mut escaped = false;
    for ch in line.chars() {
        if escaped {
            out.push(ch);
            escaped = false;
            continue;
        }
        if in_quote && ch == '\\' {
            out.push(ch);
            escaped = true;
            continue;
        }
        if ch == '"' {
            in_quote = !in_quote;
            out.push(ch);
            continue;
        }
        if ch == '#' && !in_quote {
            break;
        }
        out.push(ch);
    }
    out
}

fn parse_raw(content: &str) -> Result<RawTable, String> {
    let mut sections: BTreeMap<String, BTreeMap<String, String>> = BTreeMap::new();
    let mut current = String::new();
    for (lineno, raw) in content.lines().enumerate() {
        let line = strip_comment(raw).trim().to_string();
        if line.is_empty() {
            continue;
        }
        if line.starts_with('[') {
            if !line.ends_with(']') {
                return Err(format!("line {}: malformed section header", lineno + 1));
            }
            current = line[1..line.len() - 1].trim().to_string();
            if current.is_empty() {
                return Err(format!("line {}: empty section", lineno + 1));
            }
            sections.entry(current.clone()).or_default();
            continue;
        }
        let (key, value) = line
            .split_once('=')
            .ok_or_else(|| format!("line {}: expected key = value", lineno + 1))?;
        let key = key.trim();
        let value = value.trim();
        if key.is_empty() || value.is_empty() {
            return Err(format!("line {}: empty key or value", lineno + 1));
        }
        sections
            .entry(current.clone())
            .or_default()
            .insert(key.to_string(), value.to_string());
    }
    Ok(RawTable { sections })
}

fn parse_string(v: &str) -> Result<String, String> {
    let v = v.trim();
    if v.len() >= 2 && v.starts_with('"') && v.ends_with('"') {
        let inner = &v[1..v.len() - 1];
        let mut out = String::new();
        let mut chars = inner.chars();
        while let Some(c) = chars.next() {
            if c == '\\' {
                match chars.next() {
                    Some('"') => out.push('"'),
                    Some('\\') => out.push('\\'),
                    Some('n') => out.push('\n'),
                    Some('t') => out.push('\t'),
                    Some(other) => {
                        out.push('\\');
                        out.push(other);
                    }
                    None => return Err("dangling escape in string".to_string()),
                }
            } else {
                out.push(c);
            }
        }
        Ok(out)
    } else {
        Err(format!("expected quoted string, got {:?}", v))
    }
}

fn parse_u64(v: &str, what: &str) -> Result<u64, String> {
    v.trim()
        .parse::<u64>()
        .map_err(|_| format!("{}: expected unsigned integer, got {:?}", what, v))
}

fn parse_f64(v: &str, what: &str) -> Result<f64, String> {
    v.trim()
        .parse::<f64>()
        .map_err(|_| format!("{}: expected number, got {:?}", what, v))
}

fn parse_bool(v: &str, what: &str) -> Result<bool, String> {
    match v.trim() {
        "true" => Ok(true),
        "false" => Ok(false),
        other => Err(format!("{}: expected true/false, got {:?}", what, other)),
    }
}

fn parse_string_array(v: &str, what: &str) -> Result<Vec<String>, String> {
    let v = v.trim();
    if !v.starts_with('[') || !v.ends_with(']') {
        return Err(format!("{}: expected [ ... ] array", what));
    }
    let inner = v[1..v.len() - 1].trim();
    if inner.is_empty() {
        return Ok(Vec::new());
    }
    // Split on commas that are outside quoted strings.
    let mut parts = Vec::new();
    let mut cur = String::new();
    let mut in_quote = false;
    let mut escaped = false;
    for ch in inner.chars() {
        if escaped {
            cur.push(ch);
            escaped = false;
            continue;
        }
        if in_quote && ch == '\\' {
            cur.push(ch);
            escaped = true;
            continue;
        }
        if ch == '"' {
            in_quote = !in_quote;
            cur.push(ch);
            continue;
        }
        if ch == ',' && !in_quote {
            if !cur.trim().is_empty() {
                parts.push(cur.trim().to_string());
            }
            cur.clear();
            continue;
        }
        cur.push(ch);
    }
    if in_quote {
        return Err(format!("{}: unterminated string in array", what));
    }
    if !cur.trim().is_empty() {
        parts.push(cur.trim().to_string());
    }
    parts
        .into_iter()
        .map(|p| parse_string(&p))
        .collect()
}

impl Config {
    pub fn load(path: &Path) -> Result<Config, String> {
        let mut cfg = Config::default();
        cfg.path = path.to_path_buf();
        let content = match fs::read_to_string(path) {
            Ok(c) => c,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
                validate_config(&cfg)?;
                return Ok(cfg);
            }
            Err(e) => return Err(format!("cannot read {}: {}", path.display(), e)),
        };
        let raw = parse_raw(&content)?;

        if let Some(v) = raw.get("general", "profile") {
            let p = parse_string(&v)?;
            if !cfg.profiles.contains_key(&p) {
                return Err(format!("general.profile: unknown profile {:?}", p));
            }
            cfg.default_profile = p;
        }
        if let Some(v) = raw.get("general", "dry_run") {
            cfg.dry_run = parse_bool(&v, "general.dry_run")?;
        }
        if let Some(v) = raw.get("daemon", "poll_charging_ms") {
            cfg.poll_charging_ms = parse_u64(&v, "daemon.poll_charging_ms")?;
        }
        if let Some(v) = raw.get("daemon", "poll_battery_ms") {
            cfg.poll_battery_ms = parse_u64(&v, "daemon.poll_battery_ms")?;
        }
        if let Some(v) = raw.get("daemon", "poll_battery_profile_ms") {
            cfg.poll_battery_profile_ms = parse_u64(&v, "daemon.poll_battery_profile_ms")?;
        }
        if let Some(v) = raw.get("daemon", "poll_paused_ms") {
            cfg.poll_paused_ms = parse_u64(&v, "daemon.poll_paused_ms")?;
        }
        if let Some(v) = raw.get("daemon", "target_min_age_ms") {
            cfg.target_min_age_ms = parse_u64(&v, "daemon.target_min_age_ms")?;
        }
        if let Some(v) = raw.get("daemon", "dead_targets_rebuild") {
            cfg.dead_targets_rebuild = parse_u64(&v, "daemon.dead_targets_rebuild")? as usize;
        }
        if let Some(v) = raw.get("daemon", "foreign_retry_s") {
            cfg.foreign_retry_s = parse_u64(&v, "daemon.foreign_retry_s")?;
        }
        if let Some(v) = raw.get("adaptive", "thrash_swapin_mib_s") {
            cfg.thrash_swapin_mib_s = parse_u64(&v, "adaptive.thrash_swapin_mib_s")?;
        }
        if let Some(v) = raw.get("adaptive", "thrash_psi_mem_avg60") {
            cfg.thrash_psi_mem_avg60 = parse_f64(&v, "adaptive.thrash_psi_mem_avg60")?;
        }
        if let Some(v) = raw.get("adaptive", "hold_s") {
            cfg.adaptive_hold_s = parse_u64(&v, "adaptive.hold_s")?;
        }
        if let Some(v) = raw.get("adaptive", "recover_s") {
            cfg.adaptive_recover_s = parse_u64(&v, "adaptive.recover_s")?;
        }
        if let Some(v) = raw.get("protected", "comms") {
            cfg.protected_comms = parse_string_array(&v, "protected.comms")?;
        }
        if let Some(v) = raw.get("protected", "prefixes") {
            cfg.protected_prefixes = parse_string_array(&v, "protected.prefixes")?;
        }

        for name in ["balanced", "aggressive", "battery"] {
            let section = format!("profiles.{}", name);
            let profile = cfg
                .profiles
                .get_mut(name)
                .ok_or_else(|| format!("internal default profile {} missing", name))?;
            apply_profile(&raw, &section, profile)?;
        }
        // Reject names in [profiles.*] that are not one of the three supported profiles.
        for sec in raw.sections.keys() {
            if let Some(name) = sec.strip_prefix("profiles.") {
                if !cfg.profiles.contains_key(name) {
                    return Err(format!("unknown profile section [profiles.{}]", name));
                }
            }
        }
        validate_config(&cfg)?;
        Ok(cfg)
    }

    pub fn profile(&self, name: &str) -> Result<&Profile, String> {
        self.profiles
            .get(name)
            .ok_or_else(|| format!("unknown profile {:?}", name))
    }

    pub fn active_profile_name(&self) -> String {
        let path = util::active_profile_path();
        if let Ok(text) = fs::read_to_string(&path) {
            let name = text.trim();
            if self.profiles.contains_key(name) {
                return name.to_string();
            }
        }
        if self.profiles.contains_key(&self.default_profile) {
            self.default_profile.clone()
        } else {
            "balanced".to_string()
        }
    }
}

fn apply_profile(raw: &RawTable, section: &str, p: &mut Profile) -> Result<(), String> {
    macro_rules! get_u64 {
        ($key:expr, $field:expr) => {
            if let Some(v) = raw.get(section, $key) {
                $field = parse_u64(&v, &format!("{}.{}", section, $key))?;
            }
        };
    }
    get_u64!("sample_ms", p.sample_ms);
    get_u64!("aggregation_ms", p.aggregation_ms);
    get_u64!("update_ms", p.update_ms);
    get_u64!("min_age_s", p.min_age_s);
    get_u64!("max_nr_accesses", p.max_nr_accesses);
    get_u64!("min_region_bytes", p.min_region_bytes);
    get_u64!("quota_ms", p.quota_ms);
    get_u64!("budget_mib_s", p.budget_mib_s);
    get_u64!("reset_interval_ms", p.reset_interval_ms);
    get_u64!("min_target_anon_mib", p.min_target_anon_mib);
    get_u64!("target_refresh_s", p.target_refresh_s);
    get_u64!("battery_scale_permil", p.battery_scale_permil);
    if let Some(v) = raw.get(section, "max_targets") {
        p.max_targets = parse_u64(&v, &format!("{}.max_targets", section))? as usize;
    }
    Ok(())
}

fn validate_config(cfg: &Config) -> Result<(), String> {
    if cfg.protected_comms.iter().any(|s| s.is_empty()) {
        return Err("protected.comms contains an empty string".to_string());
    }
    if cfg.poll_charging_ms < 200
        || cfg.poll_battery_ms < 200
        || cfg.poll_battery_profile_ms < 200
        || cfg.poll_paused_ms < 200
    {
        return Err("daemon poll intervals must be >= 200 ms".to_string());
    }
    if cfg.thrash_psi_mem_avg60 < 0.0 {
        return Err("adaptive.thrash_psi_mem_avg60 must be >= 0".to_string());
    }
    if cfg.adaptive_hold_s == 0 {
        return Err("adaptive.hold_s must be > 0".to_string());
    }
    for (name, p) in &cfg.profiles {
        if p.sample_ms == 0 || p.aggregation_ms == 0 || p.update_ms == 0 {
            return Err(format!("profile {}: intervals must be > 0", name));
        }
        if p.sample_ms > p.aggregation_ms {
            return Err(format!("profile {}: sample_ms must be <= aggregation_ms", name));
        }
        if p.aggregation_ms > p.update_ms {
            return Err(format!("profile {}: aggregation_ms must be <= update_ms", name));
        }
        if p.min_age_s == 0 {
            return Err(format!("profile {}: min_age_s must be > 0", name));
        }
        if p.min_region_bytes < 4096 || p.min_region_bytes % 4096 != 0 {
            return Err(format!("profile {}: min_region_bytes must be a multiple of 4096", name));
        }
        if p.reset_interval_ms == 0 {
            return Err(format!("profile {}: reset_interval_ms must be > 0", name));
        }
        if p.max_targets == 0 || p.max_targets > 512 {
            return Err(format!("profile {}: max_targets must be 1..512", name));
        }
        if p.target_refresh_s == 0 {
            return Err(format!("profile {}: target_refresh_s must be > 0", name));
        }
        if p.battery_scale_permil > 1000 {
            return Err(format!("profile {}: battery_scale_permil must be <= 1000", name));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_sections_and_arrays() {
        let raw = parse_raw(
            r#"
            # comment
            [general]
            profile = "aggressive" # inline comment
            dry_run = true
            [protected]
            comms = ["gnome-shell", "a#b"]
            prefixes = []
            "#,
        )
        .unwrap();
        assert_eq!(raw.get("general", "profile").as_deref(), Some("\"aggressive\""));
        assert_eq!(parse_bool(&raw.get("general", "dry_run").unwrap(), "x").unwrap(), true);
        assert_eq!(
            parse_string_array(&raw.get("protected", "comms").unwrap(), "x").unwrap(),
            vec!["gnome-shell".to_string(), "a#b".to_string()]
        );
        assert!(parse_string_array(&raw.get("protected", "prefixes").unwrap(), "x").unwrap().is_empty());
    }

    #[test]
    fn age_is_converted_to_aggregation_intervals() {
        let cfg = Config::default();
        let p = cfg.profile("balanced").unwrap();
        assert_eq!(p.aggregation_ms, 100);
        assert_eq!(p.age_min_intervals(), 600);
        let b = cfg.profile("battery").unwrap();
        assert_eq!(b.aggregation_ms, 200);
        assert_eq!(b.age_min_intervals(), 600);
        let a = cfg.profile("aggressive").unwrap();
        assert_eq!(a.age_min_intervals(), 300);
    }
}
