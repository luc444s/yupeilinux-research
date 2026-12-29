use std::collections::BTreeMap;
use std::fs;
use std::path::Path;

use crate::config::{Config, Profile};
use crate::util;

#[derive(Clone, Debug, Default)]
pub struct MemInfo {
    pub mem_total_kib: u64,
    pub mem_free_kib: u64,
    pub mem_available_kib: u64,
    pub buffers_kib: u64,
    pub cached_kib: u64,
    pub swap_cached_kib: u64,
    pub active_kib: u64,
    pub inactive_kib: u64,
    pub active_anon_kib: u64,
    pub inactive_anon_kib: u64,
    pub active_file_kib: u64,
    pub inactive_file_kib: u64,
    pub anon_pages_kib: u64,
    pub shmem_kib: u64,
    pub slab_kib: u64,
    pub sreclaimable_kib: u64,
    pub sreclaimable_kib2: u64,
    pub swap_total_kib: u64,
    pub swap_free_kib: u64,
}

pub fn read_meminfo() -> MemInfo {
    let mut m = MemInfo::default();
    let text = fs::read_to_string("/proc/meminfo").unwrap_or_default();
    for line in text.lines() {
        let mut it = line.split_whitespace();
        let key = match it.next() {
            Some(k) => k.trim_end_matches(':'),
            None => continue,
        };
        let val = it.next().and_then(|v| v.parse::<u64>().ok()).unwrap_or(0);
        match key {
            "MemTotal" => m.mem_total_kib = val,
            "MemFree" => m.mem_free_kib = val,
            "MemAvailable" => m.mem_available_kib = val,
            "Buffers" => m.buffers_kib = val,
            "Cached" => m.cached_kib = val,
            "SwapCached" => m.swap_cached_kib = val,
            "Active" => m.active_kib = val,
            "Inactive" => m.inactive_kib = val,
            "Active(anon)" => m.active_anon_kib = val,
            "Inactive(anon)" => m.inactive_anon_kib = val,
            "Active(file)" => m.active_file_kib = val,
            "Inactive(file)" => m.inactive_file_kib = val,
            "AnonPages" => m.anon_pages_kib = val,
            "Shmem" => m.shmem_kib = val,
            "Slab" => m.slab_kib = val,
            "SReclaimable" => {
                m.sreclaimable_kib = val;
                m.sreclaimable_kib2 = val;
            }
            "SwapTotal" => m.swap_total_kib = val,
            "SwapFree" => m.swap_free_kib = val,
            _ => {}
        }
    }
    m
}

#[derive(Clone, Debug, Default)]
pub struct VmStat {
    pub pswpin: u64,
    pub pswpout: u64,
    pub pgmajfault: u64,
    pub workingset_refault_anon: u64,
    pub pgsteal_anon: u64,
    pub pgscan_anon: u64,
    pub oom_kill: u64,
    pub allocstall: u64,
}

pub fn read_vmstat() -> VmStat {
    let mut v = VmStat::default();
    let text = fs::read_to_string("/proc/vmstat").unwrap_or_default();
    for line in text.lines() {
        let mut it = line.split_whitespace();
        let key = match it.next() {
            Some(k) => k,
            None => continue,
        };
        let val = it.next().and_then(|x| x.parse::<u64>().ok()).unwrap_or(0);
        match key {
            "pswpin" => v.pswpin = val,
            "pswpout" => v.pswpout = val,
            "pgmajfault" => v.pgmajfault = val,
            "workingset_refault_anon" => v.workingset_refault_anon = val,
            "pgsteal_anon" => v.pgsteal_anon = val,
            "pgscan_anon" => v.pgscan_anon = val,
            "oom_kill" => v.oom_kill = val,
            "allocstall_normal" => v.allocstall = v.allocstall.saturating_add(val),
            "allocstall_movable" => v.allocstall = v.allocstall.saturating_add(val),
            "allocstall_dma32" => v.allocstall = v.allocstall.saturating_add(val),
            _ => {}
        }
    }
    v
}

#[derive(Clone, Debug, Default)]
pub struct Psi {
    pub some_avg10: f64,
    pub some_avg60: f64,
    pub some_avg300: f64,
    pub some_total_us: u64,
    pub full_avg10: f64,
    pub full_avg60: f64,
    pub full_avg300: f64,
    pub full_total_us: u64,
}

pub fn read_psi(path: &str) -> Psi {
    let mut p = Psi::default();
    let text = fs::read_to_string(path).unwrap_or_default();
    for line in text.lines() {
        let mut it = line.split_whitespace();
        let kind = match it.next() {
            Some(k) => k,
            None => continue,
        };
        let mut avg10 = 0.0;
        let mut avg60 = 0.0;
        let mut avg300 = 0.0;
        let mut total = 0u64;
        for tok in it {
            if let Some(v) = tok.strip_prefix("avg10=") {
                avg10 = v.parse().unwrap_or(0.0);
            } else if let Some(v) = tok.strip_prefix("avg60=") {
                avg60 = v.parse().unwrap_or(0.0);
            } else if let Some(v) = tok.strip_prefix("avg300=") {
                avg300 = v.parse().unwrap_or(0.0);
            } else if let Some(v) = tok.strip_prefix("total=") {
                total = v.parse().unwrap_or(0);
            }
        }
        if kind == "some" {
            p.some_avg10 = avg10;
            p.some_avg60 = avg60;
            p.some_avg300 = avg300;
            p.some_total_us = total;
        } else if kind == "full" {
            p.full_avg10 = avg10;
            p.full_avg60 = avg60;
            p.full_avg300 = avg300;
            p.full_total_us = total;
        }
    }
    p
}

#[derive(Clone, Debug, Default)]
pub struct Zram {
    pub orig_bytes: u64,
    pub compr_bytes: u64,
    pub mem_used_bytes: u64,
    pub mem_limit_bytes: u64,
    pub mem_used_max_bytes: u64,
    pub same_pages: u64,
    pub pages_compacted: u64,
    pub huge_pages: u64,
    pub huge_pages_since: u64,
    pub reads: u64,
    pub read_sectors: u64,
    pub writes: u64,
    pub write_sectors: u64,
    pub failed_reads: u64,
    pub failed_writes: u64,
    pub notify_free: u64,
    pub present: bool,
    pub algorithm: String,
    pub disksize_bytes: u64,
}

impl Zram {
    pub fn read() -> Zram {
        let mut z = Zram::default();
        let base = Path::new("/sys/block/zram0");
        if !base.exists() {
            return z;
        }
        z.present = true;
        z.algorithm = util::read_trim(&base.join("comp_algorithm")).unwrap_or_default();
        z.disksize_bytes = util::read_u64(&base.join("disksize")).unwrap_or(0);
        if let Ok(text) = fs::read_to_string(base.join("mm_stat")) {
            let vals: Vec<u64> = text
                .split_whitespace()
                .filter_map(|x| x.parse::<u64>().ok())
                .collect();
            if vals.len() >= 9 {
                z.orig_bytes = vals[0];
                z.compr_bytes = vals[1];
                z.mem_used_bytes = vals[2];
                z.mem_limit_bytes = vals[3];
                z.mem_used_max_bytes = vals[4];
                z.same_pages = vals[5];
                z.pages_compacted = vals[6];
                z.huge_pages = vals[7];
                z.huge_pages_since = vals[8];
            }
        }
        if let Ok(text) = fs::read_to_string(base.join("stat")) {
            let vals: Vec<u64> = text
                .split_whitespace()
                .filter_map(|x| x.parse::<u64>().ok())
                .collect();
            if vals.len() >= 8 {
                z.reads = vals[0];
                z.read_sectors = vals[2];
                z.writes = vals[4];
                z.write_sectors = vals[6];
            }
        }
        if let Ok(text) = fs::read_to_string(base.join("io_stat")) {
            let vals: Vec<u64> = text
                .split_whitespace()
                .filter_map(|x| x.parse::<u64>().ok())
                .collect();
            if vals.len() >= 4 {
                z.failed_reads = vals[0];
                z.failed_writes = vals[1];
                z.notify_free = vals[3];
            }
        }
        z
    }

    pub fn saved_bytes(&self) -> u64 {
        self.orig_bytes.saturating_sub(self.mem_used_bytes)
    }

    pub fn compression_ratio_permil(&self) -> u64 {
        if self.compr_bytes == 0 {
            0
        } else {
            self.orig_bytes.saturating_mul(1000) / self.compr_bytes
        }
    }

    pub fn effective_ratio_permil(&self) -> u64 {
        if self.mem_used_bytes == 0 {
            0
        } else {
            self.orig_bytes.saturating_mul(1000) / self.mem_used_bytes
        }
    }
}

#[derive(Clone, Debug, Default)]
pub struct SwapInfo {
    pub total_kib: u64,
    pub used_kib: u64,
    pub zram_entries: usize,
    pub non_zram_entries: usize,
    pub priority: Option<i64>,
    pub active: bool,
}

pub fn read_swaps() -> SwapInfo {
    let mut s = SwapInfo::default();
    let text = fs::read_to_string("/proc/swaps").unwrap_or_default();
    for (i, line) in text.lines().enumerate() {
        if i == 0 || line.trim().is_empty() {
            continue;
        }
        let fields: Vec<&str> = line.split_whitespace().collect();
        if fields.len() < 5 {
            continue;
        }
        let size = fields[2].parse::<u64>().unwrap_or(0);
        let used = fields[3].parse::<u64>().unwrap_or(0);
        let prio = fields[4].parse::<i64>().unwrap_or(0);
        s.total_kib = s.total_kib.saturating_add(size);
        s.used_kib = s.used_kib.saturating_add(used);
        if fields[0].contains("zram") {
            s.zram_entries += 1;
            s.active = true;
            s.priority = Some(prio);
        } else {
            s.non_zram_entries += 1;
        }
    }
    s
}

#[derive(Clone, Debug, Default)]
pub struct PowerInfo {
    pub ac_online: bool,
    pub status: String,
    pub capacity: Option<u64>,
    pub current_now_ua: Option<i64>,
    pub voltage_now_uv: Option<u64>,
    pub power_now_uw: Option<i64>,
}

impl PowerInfo {
    pub fn on_battery(&self) -> bool {
        if self.ac_online {
            return false;
        }
        match self.status.as_str() {
            "Charging" | "Full" => false,
            _ => true,
        }
    }

    pub fn power_mw(&self) -> Option<f64> {
        if let Some(p) = self.power_now_uw {
            return Some(p as f64 / 1000.0);
        }
        match (self.current_now_ua, self.voltage_now_uv) {
            (Some(i), Some(v)) => Some((i as f64 / 1_000_000.0) * (v as f64 / 1_000_000.0) * 1000.0),
            _ => None,
        }
    }
}

pub fn read_power() -> PowerInfo {
    let mut p = PowerInfo::default();
    let mut ac_online = false;
    if let Ok(rd) = fs::read_dir("/sys/class/power_supply") {
        for ent in rd.flatten() {
            let name = ent.file_name().to_string_lossy().to_string();
            if name != "usb" && !name.starts_with("ucsi") && name != "wireless" && !name.starts_with("ac") {
                continue;
            }
            if util::read_u64(&ent.path().join("online")).unwrap_or(0) > 0 {
                ac_online = true;
            }
        }
    }
    p.ac_online = ac_online;
    let base = Path::new("/sys/class/power_supply/battery");
    p.status = util::read_trim(&base.join("status")).unwrap_or_else(|_| "Unknown".to_string());
    p.capacity = util::read_u64(&base.join("capacity"));
    p.current_now_ua = util::read_i64(&base.join("current_now"));
    p.voltage_now_uv = util::read_u64(&base.join("voltage_now"));
    p.power_now_uw = util::read_i64(&base.join("power_now"));
    p
}

#[derive(Clone, Debug, Default)]
pub struct DamonSchemeStats {
    pub nr_tried: u64,
    pub sz_tried: u64,
    pub nr_applied: u64,
    pub sz_applied: u64,
    pub qt_exceeds: u64,
}

#[derive(Clone, Debug, Default)]
pub struct Rates {
    pub swapin_bytes_s: f64,
    pub swapout_bytes_s: f64,
    pub major_faults_s: f64,
    pub refault_anon_pages_s: f64,
    pub zram_read_bytes_s: f64,
    pub zram_write_bytes_s: f64,
    pub psi_mem_some_avg10: f64,
}

#[derive(Clone, Debug)]
pub struct RateTracker {
    last_epoch_ms: u64,
    last_vm: VmStat,
    last_zram: Zram,
}

impl RateTracker {
    pub fn new() -> RateTracker {
        RateTracker {
            last_epoch_ms: util::epoch_ms(),
            last_vm: read_vmstat(),
            last_zram: Zram::read(),
        }
    }

    pub fn sample(&mut self, now_ms: u64, vm: &VmStat, zram: &Zram) -> Rates {
        let mut r = Rates::default();
        if self.last_epoch_ms == 0 || now_ms <= self.last_epoch_ms {
            self.last_epoch_ms = now_ms;
            self.last_vm = vm.clone();
            self.last_zram = zram.clone();
            return r;
        }
        let dt = (now_ms - self.last_epoch_ms) as f64 / 1000.0;
        if dt <= 0.0 {
            return r;
        }
        // The first loop iteration runs right after startup; a sub-250ms
        // window can turn a single page event into a bogus MiB/s spike.
        // Re-baseline and report zero until a real measurement interval exists.
        if dt < 0.25 {
            self.last_epoch_ms = now_ms;
            self.last_vm = vm.clone();
            self.last_zram = zram.clone();
            return r;
        }
        let page = 4096.0;
        let d_swpin = vm.pswpin.saturating_sub(self.last_vm.pswpin) as f64 * page;
        let d_swpout = vm.pswpout.saturating_sub(self.last_vm.pswpout) as f64 * page;
        let d_maj = vm.pgmajfault.saturating_sub(self.last_vm.pgmajfault) as f64;
        let d_refault = vm
            .workingset_refault_anon
            .saturating_sub(self.last_vm.workingset_refault_anon) as f64;
        let d_zr = zram.read_sectors.saturating_sub(self.last_zram.read_sectors) as f64 * 512.0;
        let d_zw = zram.write_sectors.saturating_sub(self.last_zram.write_sectors) as f64 * 512.0;
        r.swapin_bytes_s = d_swpin / dt;
        r.swapout_bytes_s = d_swpout / dt;
        r.major_faults_s = d_maj / dt;
        r.refault_anon_pages_s = d_refault / dt;
        r.zram_read_bytes_s = d_zr / dt;
        r.zram_write_bytes_s = d_zw / dt;
        self.last_epoch_ms = now_ms;
        self.last_vm = vm.clone();
        self.last_zram = zram.clone();
        r
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Target {
    pub pid: u32,
    pub starttime: u64,
    pub comm: String,
    pub rss_anon_kib: u64,
}

#[derive(Clone, Debug)]
pub struct ScanContext {
    pub uptime_s: f64,
    pub self_pid: u32,
}

impl ScanContext {
    pub fn new() -> ScanContext {
        let uptime_s = fs::read_to_string("/proc/uptime")
            .ok()
            .and_then(|s| s.split_whitespace().next().and_then(|x| x.parse::<f64>().ok()))
            .unwrap_or(0.0);
        ScanContext {
            uptime_s,
            self_pid: std::process::id(),
        }
    }
}

#[derive(Clone, Debug, Default)]
struct ProcStatus {
    name: String,
    rss_kib: u64,
    rss_anon_kib: u64,
    rss_file_kib: u64,
    vm_swap_kib: u64,
}

fn read_proc_status(pid: u32) -> Option<ProcStatus> {
    let text = fs::read_to_string(format!("/proc/{}/status", pid)).ok()?;
    let mut st = ProcStatus::default();
    for line in text.lines() {
        let mut it = line.split_whitespace();
        let key = match it.next() {
            Some(k) => k.trim_end_matches(':'),
            None => continue,
        };
        if key == "Name" {
            st.name = it.next().unwrap_or("").to_string();
            continue;
        }
        let val = it.next().and_then(|x| x.parse::<u64>().ok()).unwrap_or(0);
        match key {
            "VmRSS" => st.rss_kib = val,
            "RssAnon" => st.rss_anon_kib = val,
            "RssFile" => st.rss_file_kib = val,
            "VmSwap" => st.vm_swap_kib = val,
            _ => {}
        }
    }
    Some(st)
}

fn read_stat_fields(pid: u32) -> Option<(String, u64)> {
    let text = fs::read_to_string(format!("/proc/{}/stat", pid)).ok()?;
    let open = text.find('(')?;
    let close = text.rfind(')')?;
    let comm = text[open + 1..close].to_string();
    let rest: Vec<&str> = text[close + 2..].split_whitespace().collect();
    // rest[0] is field 3 (state); field 22 (starttime) is rest[19].
    let starttime = rest.get(19)?.parse::<u64>().ok()?;
    Some((comm, starttime))
}

fn exe_basename(pid: u32) -> Option<String> {
    let exe = fs::read_link(format!("/proc/{}/exe", pid)).ok()?;
    exe.file_name().map(|s| s.to_string_lossy().to_string())
}

fn is_protected(cfg: &Config, pid: u32, comm: &str, exe: &Option<String>, self_pid: u32) -> bool {
    if pid == self_pid {
        return true;
    }
    let mut names = vec![comm.to_string()];
    if let Some(e) = exe {
        names.push(e.clone());
    }
    for name in &names {
        if cfg.protected_comms.iter().any(|p| p == name) {
            return true;
        }
        if cfg.protected_prefixes.iter().any(|p| name.starts_with(p)) {
            return true;
        }
        // Executables are sometimes named with a path-like prefix or suffix.
        if let Some(base) = name.rsplit('/').next() {
            if cfg.protected_comms.iter().any(|p| p == base) {
                return true;
            }
        }
    }
    false
}

pub fn process_age_ms(ctx: &ScanContext, starttime: u64) -> i64 {
    // Linux USER_HZ is 100 on arm64 as well.
    let start_s = starttime as f64 / 100.0;
    ((ctx.uptime_s - start_s) * 1000.0) as i64
}

pub fn process_starttime(pid: u32) -> Option<u64> {
    read_stat_fields(pid).map(|(_, s)| s)
}

pub fn process_comm(pid: u32) -> Option<String> {
    read_stat_fields(pid).map(|(c, _)| c)
}

pub fn scan_targets(cfg: &Config, profile: &Profile, ctx: &ScanContext) -> Vec<Target> {
    let min_anon_kib = profile.min_target_anon_mib.saturating_mul(1024);
    let mut out: Vec<Target> = Vec::new();
    let rd = match fs::read_dir("/proc") {
        Ok(rd) => rd,
        Err(_) => return out,
    };
    for ent in rd.flatten() {
        let name = ent.file_name();
        let name = match name.to_str() {
            Some(n) => n,
            None => continue,
        };
        let pid = match name.parse::<u32>() {
            Ok(p) if p > 1 => p,
            _ => continue,
        };
        if pid == ctx.self_pid {
            continue;
        }
        let (comm, starttime) = match read_stat_fields(pid) {
            Some(v) => v,
            None => continue,
        };
        let age_ms = process_age_ms(ctx, starttime);
        if age_ms < cfg.target_min_age_ms as i64 {
            continue;
        }
        let st = match read_proc_status(pid) {
            Some(s) => s,
            None => continue,
        };
        if st.rss_kib == 0 {
            // Kernel thread (no user mm) or zombie.
            continue;
        }
        if st.rss_anon_kib < min_anon_kib {
            continue;
        }
        let exe = exe_basename(pid);
        if is_protected(cfg, pid, &comm, &exe, ctx.self_pid) {
            continue;
        }
        out.push(Target {
            pid,
            starttime,
            comm: if comm.is_empty() { st.name } else { comm },
            rss_anon_kib: st.rss_anon_kib,
        });
    }
    out.sort_by(|a, b| {
        b.rss_anon_kib
            .cmp(&a.rss_anon_kib)
            .then_with(|| a.pid.cmp(&b.pid))
    });
    out.truncate(profile.max_targets);
    out
}

pub fn proc_total_rss_kib(pid: u32) -> Option<(ProcStatus,)> {
    read_proc_status(pid).map(|s| (s,))
}

pub fn parse_cpu_count() -> usize {
    fs::read_to_string("/proc/cpuinfo")
        .map(|s| s.lines().filter(|l| l.starts_with("processor")).count())
        .unwrap_or(1)
        .max(1)
}

pub fn key_value_file(path: &str) -> BTreeMap<String, String> {
    let text = fs::read_to_string(path).unwrap_or_default();
    util::parse_key_values(&text)
}
