use std::fs;
use std::path::{Path, PathBuf};

use crate::config::Profile;
use crate::metrics::{DamonSchemeStats, Target};
use crate::util;

#[derive(Clone, Debug)]
pub struct KdamondInfo {
    pub index: usize,
    pub state: String,
    pub pid: i64,
}

#[derive(Clone, Debug)]
pub struct KdamondList {
    pub nr: usize,
    pub items: Vec<KdamondInfo>,
}

#[derive(Clone, Debug, Default)]
pub struct Ownership {
    pub boot_id: String,
    pub index: usize,
    pub kdamond_pid: i64,
    pub created_epoch: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum OwnershipStatus {
    None,
    Ours,
    Foreign,
}

fn admin() -> PathBuf {
    util::admin_dir()
}

pub fn nr_kdamonds_path() -> PathBuf {
    admin().join("kdamonds/nr_kdamonds")
}

pub fn kdamond_dir(index: usize) -> PathBuf {
    admin().join(format!("kdamonds/{}", index))
}

pub fn context_dir(index: usize) -> PathBuf {
    kdamond_dir(index).join("contexts/0")
}

pub fn scheme_dir(index: usize) -> PathBuf {
    context_dir(index).join("schemes/0")
}

pub fn available() -> bool {
    nr_kdamonds_path().exists()
}

pub fn list() -> Result<KdamondList, String> {
    let nr_text = fs::read_to_string(nr_kdamonds_path())
        .map_err(|e| format!("read {}: {}", nr_kdamonds_path().display(), e))?;
    let nr = nr_text
        .trim()
        .parse::<usize>()
        .map_err(|_| format!("invalid nr_kdamonds {:?}", nr_text))?;
    let mut items = Vec::new();
    for i in 0..nr {
        let d = kdamond_dir(i);
        let state = util::read_trim(&d.join("state")).unwrap_or_else(|_| "unknown".to_string());
        let pid = util::read_i64(&d.join("pid")).unwrap_or(-1);
        items.push(KdamondInfo { index: i, state, pid });
    }
    Ok(KdamondList { nr, items })
}

pub fn read_ownership(run_dir: &Path) -> Option<Ownership> {
    let text = fs::read_to_string(run_dir.join("ownership")).ok()?;
    let map = util::parse_key_values(&text);
    Some(Ownership {
        boot_id: map.get("boot_id")?.clone(),
        index: map.get("kdamond_index")?.parse().ok()?,
        kdamond_pid: map.get("kdamond_pid").and_then(|x| x.parse().ok()).unwrap_or(0),
        created_epoch: map.get("created_epoch").and_then(|x| x.parse().ok()).unwrap_or(0),
    })
}

pub fn write_ownership(run_dir: &Path, own: &Ownership) -> Result<(), String> {
    let text = format!(
        "boot_id={}\nkdamond_index={}\nkdamond_pid={}\ncreated_epoch={}\n",
        own.boot_id, own.index, own.kdamond_pid, own.created_epoch
    );
    util::atomic_write(&run_dir.join("ownership"), &text).map_err(|e| format!("write ownership: {}", e))
}

pub fn clear_ownership(run_dir: &Path) {
    let _ = fs::remove_file(run_dir.join("ownership"));
}

pub fn classify(list: &KdamondList, own: &Option<Ownership>, current_boot: &str) -> OwnershipStatus {
    if list.nr == 0 {
        // A stale ownership file without a kdamond is not a live conflict.
        return OwnershipStatus::None;
    }
    let own = match own {
        Some(o) => o,
        None => return OwnershipStatus::Foreign,
    };
    if own.boot_id != current_boot {
        return OwnershipStatus::Foreign;
    }
    if own.index >= list.nr {
        return OwnershipStatus::Foreign;
    }
    let info = &list.items[own.index];
    if info.state == "on" && info.pid > 0 {
        if info.pid == own.kdamond_pid {
            return OwnershipStatus::Ours;
        }
        return OwnershipStatus::Foreign;
    }
    // Our stopped kdamond keeps state "off" and pid -1 while the context exists.
    if info.state == "off" {
        return OwnershipStatus::Ours;
    }
    OwnershipStatus::Foreign
}

pub fn create_single(run_dir: &Path, boot_id: &str) -> Result<Ownership, String> {
    let list = list()?;
    if list.nr != 0 {
        return Err(format!("cannot create kdamond: nr_kdamonds={} (foreign instances present)", list.nr));
    }
    let mut own = Ownership {
        boot_id: boot_id.to_string(),
        index: 0,
        kdamond_pid: 0,
        created_epoch: util::epoch_ms() / 1000,
    };
    // Write ownership first so a crash between creating the kdamond and
    // recording its pid still lets a later daemon recognize its own instance.
    write_ownership(run_dir, &own)?;
    if let Err(e) = util::write_sysfs(&nr_kdamonds_path(), "1") {
        clear_ownership(run_dir);
        return Err(format!("create kdamond: {}", e));
    }
    let after = self::list()?;
    if after.nr != 1 {
        clear_ownership(run_dir);
        return Err(format!("create kdamond: expected nr=1, got {}", after.nr));
    }
    own.index = 0;
    write_ownership(run_dir, &own)?;
    Ok(own)
}

pub fn update_owned_pid(run_dir: &Path, own: &mut Ownership) -> Result<(), String> {
    own.kdamond_pid = util::read_i64(&kdamond_dir(own.index).join("pid")).unwrap_or(-1);
    write_ownership(run_dir, own)
}

pub fn is_running(index: usize) -> bool {
    util::read_trim(&kdamond_dir(index).join("state"))
        .map(|s| s == "on")
        .unwrap_or(false)
}

pub fn stop(index: usize) -> Result<(), String> {
    let state = util::read_trim(&kdamond_dir(index).join("state")).unwrap_or_default();
    if state != "on" {
        return Ok(());
    }
    util::write_sysfs(&kdamond_dir(index).join("state"), "off")
        .map_err(|e| format!("stop kdamond {}: {}", index, e))
}

pub fn remove_owned(run_dir: &Path, own: &Ownership) -> Result<(), String> {
    let list = list()?;
    if list.nr == 1 && own.index == 0 {
        let _ = stop(0);
        util::write_sysfs(&nr_kdamonds_path(), "0").map_err(|e| format!("remove kdamond: {}", e))?;
    }
    clear_ownership(run_dir);
    Ok(())
}

pub fn read_avail_operations(index: usize) -> String {
    util::read_trim(&context_dir(index).join("avail_operations")).unwrap_or_default()
}

fn write_file(path: &Path, value: &str) -> Result<(), String> {
    util::write_sysfs(path, value).map_err(|e| format!("write {} <- {:?}: {}", path.display(), value, e))
}

pub fn configure_full(
    index: usize,
    profile: &Profile,
    targets: &[Target],
    quota_ms: u64,
    budget_bytes: u64,
) -> Result<(), String> {
    let kd = kdamond_dir(index);
    if !kd.exists() {
        return Err(format!("kdamond {} directory missing", index));
    }
    if is_running(index) {
        stop(index)?;
    }
    let ctx = context_dir(index);
    // Recreate the single context, scheme and target list from scratch.
    write_file(&kd.join("contexts/nr_contexts"), "1")?;
    let avail = read_avail_operations(index);
    if !avail.split_whitespace().any(|x| x == "vaddr") {
        return Err(format!(
            "required DAMON operation 'vaddr' unavailable (avail_operations={:?})",
            avail
        ));
    }
    write_file(&ctx.join("operations"), "vaddr")?;

    let attrs = ctx.join("monitoring_attrs");
    write_file(&attrs.join("intervals/sample_us"), &((profile.sample_ms * 1000).to_string()))?;
    write_file(&attrs.join("intervals/aggr_us"), &((profile.aggregation_ms * 1000).to_string()))?;
    write_file(&attrs.join("intervals/update_us"), &((profile.update_ms * 1000).to_string()))?;
    write_file(&attrs.join("nr_regions/min"), "10")?;
    write_file(&attrs.join("nr_regions/max"), "1000")?;

    write_file(&ctx.join("schemes/nr_schemes"), "1")?;
    let scheme = scheme_dir(index);
    write_file(&scheme.join("action"), "pageout")?;
    let ap = scheme.join("access_pattern");
    write_file(&ap.join("sz/min"), &profile.min_region_bytes.to_string())?;
    write_file(&ap.join("sz/max"), &u64::MAX.to_string())?;
    write_file(&ap.join("nr_accesses/min"), "0")?;
    write_file(&ap.join("nr_accesses/max"), &profile.max_nr_accesses.to_string())?;
    write_file(&ap.join("age/min"), &profile.age_min_intervals().to_string())?;
    write_file(&ap.join("age/max"), &u64::MAX.to_string())?;

    let quotas = scheme.join("quotas");
    write_file(&quotas.join("ms"), &quota_ms.to_string())?;
    write_file(&quotas.join("bytes"), &budget_bytes.to_string())?;
    write_file(&quotas.join("reset_interval_ms"), &profile.reset_interval_ms.to_string())?;
    write_file(&quotas.join("weights/sz_permil"), "0")?;
    write_file(&quotas.join("weights/nr_accesses_permil"), "0")?;
    write_file(&quotas.join("weights/age_permil"), "1000")?;

    let wm = scheme.join("watermarks");
    write_file(&wm.join("metric"), "none")?;
    write_file(&wm.join("interval_us"), "0")?;
    write_file(&wm.join("high"), "0")?;
    write_file(&wm.join("mid"), "0")?;
    write_file(&wm.join("low"), "0")?;
    // This kernel's vaddr/fvaddr DAMON operations ignore the anon filter
    // (only paddr implements it). Do not install a misleading no-op filter.
    write_file(&scheme.join("filters/nr_filters"), "0")?;

    write_file(&ctx.join("targets/nr_targets"), &targets.len().to_string())?;
    for (i, t) in targets.iter().enumerate() {
        write_file(
            &ctx.join(format!("targets/{}/pid_target", i)),
            &t.pid.to_string(),
        )?;
    }

    write_file(&kd.join("state"), "on")?;
    if !is_running(index) {
        return Err("kdamond did not report state=on after start".to_string());
    }
    Ok(())
}

/// Add new targets to a running kdamond via a sysfs target list containing
/// only the new targets, followed by "commit".
///
/// Linux 6.6 commit only adds targets; existing kernel targets are preserved
/// when they are omitted from the sysfs list. Including an existing target in
/// the sysfs list would call damon_set_regions(..., 0) and reset its regions.
pub fn add_targets_live(index: usize, new_targets: &[Target]) -> Result<(), String> {
    if new_targets.is_empty() {
        return Ok(());
    }
    if !is_running(index) {
        return Err("cannot add targets: kdamond is not running".to_string());
    }
    let ctx = context_dir(index);
    write_file(&ctx.join("targets/nr_targets"), &new_targets.len().to_string())?;
    for (i, t) in new_targets.iter().enumerate() {
        write_file(
            &ctx.join(format!("targets/{}/pid_target", i)),
            &t.pid.to_string(),
        )?;
    }
    write_file(&kdamond_dir(index).join("state"), "commit")?;
    Ok(())
}

pub fn clear_sysfs_targets(index: usize) -> Result<(), String> {
    write_file(&context_dir(index).join("targets/nr_targets"), "0")
}

/// Live quota update. The sysfs target list is cleared first so "commit"
/// does not re-apply regions to (and reset) existing kernel targets.
pub fn update_quotas_live(index: usize, quota_ms: u64, budget_bytes: u64, reset_interval_ms: u64) -> Result<(), String> {
    if !is_running(index) {
        return Err("cannot update quotas: kdamond is not running".to_string());
    }
    clear_sysfs_targets(index)?;
    let q = scheme_dir(index).join("quotas");
    write_file(&q.join("ms"), &quota_ms.to_string())?;
    write_file(&q.join("bytes"), &budget_bytes.to_string())?;
    write_file(&q.join("reset_interval_ms"), &reset_interval_ms.to_string())?;
    write_file(&kdamond_dir(index).join("state"), "commit")?;
    Ok(())
}

pub fn update_scheme_stats(index: usize) -> Result<DamonSchemeStats, String> {
    if !is_running(index) {
        return Err("kdamond not running".to_string());
    }
    write_file(&kdamond_dir(index).join("state"), "update_schemes_stats")?;
    let s = scheme_dir(index).join("stats");
    Ok(DamonSchemeStats {
        nr_tried: util::read_u64(&s.join("nr_tried")).unwrap_or(0),
        sz_tried: util::read_u64(&s.join("sz_tried")).unwrap_or(0),
        nr_applied: util::read_u64(&s.join("nr_applied")).unwrap_or(0),
        sz_applied: util::read_u64(&s.join("sz_applied")).unwrap_or(0),
        qt_exceeds: util::read_u64(&s.join("qt_exceeds")).unwrap_or(0),
    })
}

pub fn read_scheme_stats(index: usize) -> DamonSchemeStats {
    let s = scheme_dir(index).join("stats");
    DamonSchemeStats {
        nr_tried: util::read_u64(&s.join("nr_tried")).unwrap_or(0),
        sz_tried: util::read_u64(&s.join("sz_tried")).unwrap_or(0),
        nr_applied: util::read_u64(&s.join("nr_applied")).unwrap_or(0),
        sz_applied: util::read_u64(&s.join("sz_applied")).unwrap_or(0),
        qt_exceeds: util::read_u64(&s.join("qt_exceeds")).unwrap_or(0),
    }
}

pub fn probe_filter_support(index: usize) -> Result<(bool, bool), String> {
    // Read-only as far as the kernel is concerned, except creating the filter
    // directory is a write. Only call this from an explicit diagnostic/test
    // context while owning a stopped kdamond.
    let path = scheme_dir(index).join("filters");
    let nr = util::read_u64(&path.join("nr_filters")).unwrap_or(0);
    let type_file = path.join("0/type");
    let anon_type_available = type_file.exists();
    Ok((nr > 0, anon_type_available))
}

pub fn check_damon_config_hint() -> String {
    // kallsyms is read-only and available to root; this is used only by doctor.
    let text = fs::read_to_string("/proc/kallsyms").unwrap_or_default();
    let has_pa = text.lines().any(|l| l.contains("damon_pa_"));
    let has_va = text.lines().any(|l| l.contains("damon_va_"));
    format!("symbols: damon_va={} damon_pa={}", has_va, has_pa)
}
