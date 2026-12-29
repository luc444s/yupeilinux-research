use std::fs::{self, OpenOptions};
use std::path::PathBuf;
use std::process;
use std::sync::atomic::{AtomicBool, Ordering};

use crate::config::{Config, Profile};
use crate::damon::{self, Ownership, OwnershipStatus};
use crate::metrics::{
    self, DamonSchemeStats, MemInfo, PowerInfo, Psi, Rates, RateTracker, ScanContext, Target, Zram,
};
use crate::util;

static STOP: AtomicBool = AtomicBool::new(false);
static RELOAD: AtomicBool = AtomicBool::new(false);

extern "C" fn signal_handler(sig: i32) {
    match sig {
        util::SIGHUP => RELOAD.store(true, Ordering::SeqCst),
        util::SIGINT | util::SIGTERM => STOP.store(true, Ordering::SeqCst),
        _ => {}
    }
}

#[derive(Clone, Debug)]
struct KernelTarget {
    pid: u32,
    starttime: u64,
    comm: String,
    alive: bool,
}

impl KernelTarget {
    fn from_target(t: &Target) -> KernelTarget {
        KernelTarget {
            pid: t.pid,
            starttime: t.starttime,
            comm: t.comm.clone(),
            alive: true,
        }
    }

    fn key(&self) -> (u32, u64) {
        (self.pid, self.starttime)
    }
}

#[derive(Clone, Debug)]
struct Adaptive {
    level: usize,
    next_eval_ms: u64,
    thrash_events: u64,
    last_thrash_ms: u64,
    thrashing: bool,
}

impl Adaptive {
    fn new() -> Adaptive {
        Adaptive {
            level: 0,
            next_eval_ms: 0,
            thrash_events: 0,
            last_thrash_ms: 0,
            thrashing: false,
        }
    }

    fn pct(&self) -> u64 {
        match self.level {
            0 => 100,
            1 => 50,
            2 => 25,
            _ => 0,
        }
    }

    fn update(&mut self, thrash: bool, now_ms: u64, hold_ms: u64, recover_ms: u64) {
        self.thrashing = thrash;
        if thrash {
            if now_ms.saturating_sub(self.last_thrash_ms) >= 1000 {
                self.thrash_events = self.thrash_events.saturating_add(1);
                self.last_thrash_ms = now_ms;
            }
            if self.next_eval_ms == 0 {
                self.next_eval_ms = now_ms;
            }
            if now_ms >= self.next_eval_ms && self.level < 3 {
                self.level += 1;
                self.next_eval_ms = now_ms.saturating_add(hold_ms);
            }
        } else if self.level > 0 {
            if self.next_eval_ms == 0 {
                self.next_eval_ms = now_ms.saturating_add(recover_ms);
            }
            if now_ms >= self.next_eval_ms {
                self.level -= 1;
                self.next_eval_ms = now_ms.saturating_add(if self.level == 0 { 0 } else { recover_ms });
            }
        } else {
            self.next_eval_ms = 0;
        }
    }
}

struct Effective {
    throttle_pct: u64,
    battery_pct: u64,
    combined_pct: u64,
    quota_ms: u64,
    budget_bytes: u64,
}

struct Daemon {
    cfg: Config,
    config_path: PathBuf,
    run_dir: PathBuf,
    dry_run: bool,
    profile_name: String,
    profile: Profile,
    boot_id: String,
    self_pid: u32,
    start_ms: u64,

    owns: bool,
    own: Option<Ownership>,
    index: Option<usize>,
    blocked_foreign: bool,
    last_discovery_ms: u64,
    need_rebuild: bool,
    throttled_off: bool,
    applied_quota_ms: u64,
    applied_budget_bytes: u64,
    kernel_targets: Vec<KernelTarget>,
    desired_targets: Vec<Target>,
    last_scan_ms: u64,
    last_scan_ctx: Option<ScanContext>,
    adaptive: Adaptive,
    tracker: RateTracker,
    rebuild_count: u64,
    ws_fail_count: u64,
    last_error: String,
    last_scheme_stats: DamonSchemeStats,
    last_rates: Rates,
}

pub fn run(dry_run_flag: bool) -> i32 {
    if util::euid() != 0 {
        eprintln!("yupei-zramd: root privileges are required to run the daemon");
        return 3;
    }
    let config_path = util::config_path();
    let cfg = match Config::load(&config_path) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("yupei-zramd: configuration error: {}", e);
            return 2;
        }
    };
    let dry_run = dry_run_flag || cfg.dry_run;
    let run_dir = util::run_dir();
    if let Err(e) = fs::create_dir_all(&run_dir) {
        eprintln!("yupei-zramd: cannot create {}: {}", run_dir.display(), e);
        return 1;
    }
    let lock_path = run_dir.join("daemon.lock");
    let lock_file = match OpenOptions::new().create(true).read(true).write(true).open(&lock_path) {
        Ok(f) => f,
        Err(e) => {
            eprintln!("yupei-zramd: cannot open {}: {}", lock_path.display(), e);
            return 1;
        }
    };
    if !util::flock_exclusive_nonblock(&lock_file) {
        eprintln!("yupei-zramd: another instance is already running");
        return 1;
    }
    let _ = util::atomic_write(&run_dir.join("daemon.pid"), &format!("{}\n", process::id()));
    util::install_signal_handler(signal_handler as usize);

    let profile_name = cfg.active_profile_name();
    let profile = match cfg.profile(&profile_name) {
        Ok(p) => p.clone(),
        Err(e) => {
            eprintln!("yupei-zramd: profile error: {}", e);
            return 2;
        }
    };
    let mut daemon = Daemon {
        cfg,
        config_path,
        run_dir: run_dir.clone(),
        dry_run,
        profile_name,
        profile,
        boot_id: util::boot_id(),
        self_pid: process::id(),
        start_ms: util::epoch_ms(),
        owns: false,
        own: None,
        index: None,
        blocked_foreign: false,
        last_discovery_ms: 0,
        need_rebuild: true,
        throttled_off: false,
        applied_quota_ms: 0,
        applied_budget_bytes: 0,
        kernel_targets: Vec::new(),
        desired_targets: Vec::new(),
        last_scan_ms: 0,
        last_scan_ctx: None,
        adaptive: Adaptive::new(),
        tracker: RateTracker::new(),
        rebuild_count: 0,
        ws_fail_count: 0,
        last_error: String::new(),
        last_scheme_stats: DamonSchemeStats::default(),
        last_rates: Rates::default(),
    };
    daemon.log(&format!(
        "starting: profile={} dry_run={} daemon_pid={}",
        daemon.profile_name, daemon.dry_run, daemon.self_pid
    ));
    if !daemon.dry_run {
        daemon.discover_or_claim();
    } else {
        daemon.discovery_readonly();
    }
    let rc = daemon.loop_forever();
    let _ = fs::remove_file(run_dir.join("daemon.pid"));
    daemon.log("stopped");
    rc
}

impl Daemon {
    fn log(&self, msg: &str) {
        eprintln!("yupei-zramd: {}", msg);
    }

    fn status_path(&self) -> PathBuf {
        self.run_dir.join("status")
    }

    fn discovery_readonly(&mut self) {
        if let Ok(list) = damon::list() {
            if list.nr == 0 {
                self.last_error = "dry-run: no kdamond exists (would create index 0)".to_string();
            } else {
                let own = damon::read_ownership(&self.run_dir);
                let st = damon::classify(&list, &own, &self.boot_id);
                if st == OwnershipStatus::Foreign {
                    self.last_error = format!("dry-run: {} existing kdamond(s), foreign/not owned", list.nr);
                }
            }
        } else {
            self.last_error = "dry-run: DAMON admin interface unavailable".to_string();
        }
    }

    fn discover_or_claim(&mut self) {
        self.last_discovery_ms = util::epoch_ms();
        if !damon::available() {
            self.blocked_foreign = true;
            self.last_error = "DAMON sysfs admin interface not available".to_string();
            return;
        }
        let list = match damon::list() {
            Ok(l) => l,
            Err(e) => {
                self.last_error = e;
                return;
            }
        };
        let own = damon::read_ownership(&self.run_dir);
        let state = damon::classify(&list, &own, &self.boot_id);
        match state {
            OwnershipStatus::None => {
                match damon::create_single(&self.run_dir, &self.boot_id) {
                    Ok(o) => {
                        self.own = Some(o);
                        self.owns = true;
                        self.index = Some(0);
                        self.blocked_foreign = false;
                        self.need_rebuild = true;
                        self.throttled_off = false;
                        self.log("claimed kdamond index 0");
                    }
                    Err(e) => {
                        self.last_error = e;
                        self.blocked_foreign = true;
                    }
                }
            }
            OwnershipStatus::Ours => {
                let o = own.unwrap();
                self.index = Some(o.index);
                self.own = Some(o);
                self.owns = true;
                self.blocked_foreign = false;
                self.need_rebuild = true;
                self.log("adopting previously owned kdamond");
            }
            OwnershipStatus::Foreign => {
                self.owns = false;
                self.index = None;
                self.own = None;
                self.blocked_foreign = true;
                let pids: Vec<String> = list
                    .items
                    .iter()
                    .map(|k| format!("#{}:{}:{}", k.index, k.state, k.pid))
                    .collect();
                self.last_error = format!(
                    "foreign DAMON instance(s) present ({}); refusing to overwrite",
                    pids.join(",")
                );
                self.log(&self.last_error.clone());
            }
        }
    }

    fn reload(&mut self) {
        match Config::load(&self.config_path) {
            Ok(c) => {
                self.cfg = c;
                self.log("configuration reloaded");
            }
            Err(e) => {
                self.last_error = format!("config reload failed: {}", e);
                self.log(&self.last_error.clone());
            }
        }
        let name = self.cfg.active_profile_name();
        match self.cfg.profile(&name) {
            Ok(p) => {
                if p != &self.profile || name != self.profile_name {
                    self.profile = p.clone();
                    self.profile_name = name;
                    self.log(&format!("active profile -> {}", self.profile_name));
                }
                self.need_rebuild = true;
                self.last_scan_ms = 0;
            }
            Err(e) => {
                self.last_error = format!("profile selection error: {}", e);
            }
        }
    }

    fn effective(&self, throttle_pct: u64, on_battery: bool) -> Effective {
        let battery_pct = if on_battery {
            self.profile.battery_scale_permil
        } else {
            1000
        };
        let combined_pct = throttle_pct.saturating_mul(battery_pct) / 1000;
        let quota_ms = self.profile.quota_ms.saturating_mul(combined_pct) / 100;
        let budget_bytes = self.profile.budget_bytes().saturating_mul(combined_pct) / 100;
        Effective {
            throttle_pct,
            battery_pct,
            combined_pct,
            quota_ms,
            budget_bytes,
        }
    }

    fn full_rebuild(&mut self, targets: &[Target], eff: &Effective) -> Result<(), String> {
        let index = self.index.ok_or_else(|| "no kdamond index".to_string())?;
        damon::stop(index).ok();
        damon::configure_full(
            index,
            &self.profile,
            targets,
            eff.quota_ms,
            eff.budget_bytes,
        )?;
        if let Some(own) = self.own.as_mut() {
            damon::update_owned_pid(&self.run_dir, own)?;
        }
        self.kernel_targets = targets.iter().map(KernelTarget::from_target).collect();
        self.applied_quota_ms = eff.quota_ms;
        self.applied_budget_bytes = eff.budget_bytes;
        self.throttled_off = false;
        self.need_rebuild = false;
        self.ws_fail_count = 0;
        self.rebuild_count = self.rebuild_count.saturating_add(1);
        self.last_error.clear();
        Ok(())
    }

    fn refresh_targets_if_due(&mut self, now_ms: u64, force: bool) {
        let due = force
            || self.last_scan_ms == 0
            || now_ms >= self.last_scan_ms.saturating_add(self.profile.target_refresh_s.saturating_mul(1000));
        if !due {
            return;
        }
        let ctx = ScanContext::new();
        let targets = metrics::scan_targets(&self.cfg, &self.profile, &ctx);
        self.desired_targets = targets;
        self.last_scan_ms = now_ms;
        self.last_scan_ctx = Some(ctx);
    }

    fn sync_targets_live(&mut self, eff: &Effective) -> Result<(), String> {
        let index = match self.index {
            Some(i) => i,
            None => return Ok(()),
        };
        let now = util::epoch_ms();
        let desired = self.desired_targets.clone();
        let mut removed_alive = false;
        let mut dead_count = 0usize;
        for kt in self.kernel_targets.iter_mut() {
            let alive = metrics::process_starttime(kt.pid).map(|s| s == kt.starttime).unwrap_or(false);
            kt.alive = alive;
            if !alive {
                dead_count += 1;
            } else if !desired
                .iter()
                .any(|t| t.pid == kt.pid && t.starttime == kt.starttime)
            {
                removed_alive = true;
            }
        }
        if !damon::is_running(index) {
            return self.full_rebuild(&desired, eff);
        }
        if removed_alive || dead_count >= self.cfg.dead_targets_rebuild.max(1) {
            self.log(&format!(
                "full target refresh (removed_alive={} dead={})",
                removed_alive, dead_count
            ));
            return self.full_rebuild(&desired, eff);
        }
        let new_targets: Vec<Target> = desired
            .iter()
            .filter(|t| {
                !self
                    .kernel_targets
                    .iter()
                    .any(|k| k.pid == t.pid && k.starttime == t.starttime)
            })
            .cloned()
            .collect();
        if !new_targets.is_empty() {
            damon::add_targets_live(index, &new_targets)?;
            for t in &new_targets {
                self.kernel_targets.push(KernelTarget::from_target(t));
            }
            self.log(&format!(
                "added {} DAMON target(s) live at loop_ms={}",
                new_targets.len(),
                now
            ));
        }
        Ok(())
    }

    fn control_paused(&self) -> (bool, bool) {
        (
            self.run_dir.join("paused").exists(),
            self.run_dir.join("suspended").exists(),
        )
    }

    fn poll_ms(&self, paused: bool, on_battery: bool) -> u64 {
        if paused {
            return self.cfg.poll_paused_ms;
        }
        if self.profile_name == "battery" {
            return if on_battery {
                self.cfg.poll_battery_profile_ms
            } else {
                (self.cfg.poll_battery_profile_ms * 3 / 4).max(1000)
            };
        }
        if on_battery {
            self.cfg.poll_battery_ms
        } else {
            self.cfg.poll_charging_ms
        }
    }

    fn loop_forever(&mut self) -> i32 {
        let exit_code = 0;
        loop {
            if STOP.load(Ordering::SeqCst) {
                break;
            }
            if RELOAD.swap(false, Ordering::SeqCst) {
                self.reload();
            }
            let loop_ms = util::epoch_ms();
            let (paused_user, paused_suspend) = self.control_paused();
            let paused = paused_user || paused_suspend;

            if !paused && !self.dry_run {
                if self.blocked_foreign
                    && loop_ms
                        >= self.last_discovery_ms
                            .saturating_add(self.cfg.foreign_retry_s.saturating_mul(1000))
                {
                    self.discover_or_claim();
                }
            } else if self.dry_run && loop_ms.saturating_sub(self.start_ms) < 2000 {
                // Keep the dry-run discovery note fresh on the first pass only.
            }

            let _ctx = ScanContext::new();
            let mem = metrics::read_meminfo();
            let vm = metrics::read_vmstat();
            let zram = Zram::read();
            let swap = metrics::read_swaps();
            let psi_mem = metrics::read_psi("/proc/pressure/memory");
            let psi_cpu = metrics::read_psi("/proc/pressure/cpu");
            let power = metrics::read_power();
            let now_ms = util::epoch_ms();
            let mut rates = self.tracker.sample(now_ms, &vm, &zram);
            rates.psi_mem_some_avg10 = psi_mem.some_avg10;
            self.last_rates = rates.clone();
            let on_battery = power.on_battery();

            let mut status_state = "unknown".to_string();
            let mut damon_stats = DamonSchemeStats::default();

            if paused {
                // Stop DAMON before suspend / while user-paused, but keep the
                // process alive and low-frequency so it can resume instantly.
                if self.owns && !self.dry_run {
                    if let Some(idx) = self.index {
                        if damon::is_running(idx) {
                            if let Err(e) = damon::stop(idx) {
                                self.last_error = e;
                            }
                        }
                    }
                }
                status_state = if paused_suspend { "suspended".to_string() } else { "paused".to_string() };
                damon_stats = self.read_last_stats();
            } else if self.dry_run {
                let thrash = self.is_thrashing(&rates, &psi_mem);
                self.adaptive.update(
                    thrash,
                    now_ms,
                    self.cfg.adaptive_hold_s * 1000,
                    self.cfg.adaptive_recover_s * 1000,
                );
                let eff = self.effective(self.adaptive.pct(), on_battery);
                self.refresh_targets_if_due(now_ms, false);
                status_state = "dry-run".to_string();
                damon_stats = self.read_last_stats();
                let _ = eff;
            } else if self.blocked_foreign || !self.owns {
                status_state = "blocked-foreign".to_string();
                damon_stats = self.read_last_stats();
            } else {
                match self.step_active(&mem, &vm, &psi_mem, &power, &rates, now_ms, on_battery, &mut damon_stats) {
                    Ok(state) => status_state = state,
                    Err(e) => {
                        self.last_error = e.clone();
                        self.log(&e);
                        status_state = "error".to_string();
                    }
                }
            }

            let eff = self.effective(self.adaptive.pct(), on_battery);
            self.write_status(
                loop_ms,
                &status_state,
                &mem,
                &zram,
                &swap,
                &psi_mem,
                &psi_cpu,
                &power,
                &rates,
                &eff,
                &damon_stats,
                paused_user,
                paused_suspend,
            );

            let sleep_ms = self.poll_ms(paused, on_battery);
            util::sleep_interruptible_ms(sleep_ms);
            if STOP.load(Ordering::SeqCst) {
                break;
            }
        }
        if self.owns && !self.dry_run {
            if let Some(own) = self.own.clone() {
                if let Err(e) = damon::remove_owned(&self.run_dir, &own) {
                    self.log(&format!("cleanup: {}", e));
                    let _ = damon::stop(own.index);
                    damon::clear_ownership(&self.run_dir);
                }
            }
        }
        // Mark the snapshot as stopped so CLI can distinguish cleanly.
        if let Some(text) = fs::read_to_string(self.status_path()).ok() {
            let updated = text
                .lines()
                .map(|l| {
                    if l.starts_with("state=") {
                        "state=stopped".to_string()
                    } else if l.starts_with("updated_epoch_ms=") {
                        format!("updated_epoch_ms={}", util::epoch_ms())
                    } else {
                        l.to_string()
                    }
                })
                .collect::<Vec<_>>()
                .join("\n");
            let _ = util::atomic_write(&self.status_path(), &(updated + "\n"));
        }
        exit_code
    }

    fn is_thrashing(&self, rates: &Rates, psi_mem: &Psi) -> bool {
        let thrash_bytes = self.cfg.thrash_swapin_mib_s as f64 * 1024.0 * 1024.0;
        if thrash_bytes > 0.0 && rates.swapin_bytes_s >= thrash_bytes {
            return true;
        }
        if psi_mem.some_avg60 >= self.cfg.thrash_psi_mem_avg60
            && rates.swapin_bytes_s >= 512.0 * 1024.0
        {
            return true;
        }
        false
    }

    #[allow(clippy::too_many_arguments)]
    fn step_active(
        &mut self,
        _mem: &MemInfo,
        _vm: &metrics::VmStat,
        psi_mem: &Psi,
        _power: &PowerInfo,
        rates: &Rates,
        now_ms: u64,
        on_battery: bool,
        damon_stats: &mut DamonSchemeStats,
    ) -> Result<String, String> {
        let thrash = self.is_thrashing(rates, psi_mem);
        self.adaptive.update(
            thrash,
            now_ms,
            self.cfg.adaptive_hold_s * 1000,
            self.cfg.adaptive_recover_s * 1000,
        );
        let eff = self.effective(self.adaptive.pct(), on_battery);
        let index = self.index.ok_or_else(|| "no kdamond index".to_string())?;

        // Throttle level 3 => stop kdamond entirely for the hold window.
        if eff.throttle_pct == 0 {
            if damon::is_running(index) {
                damon::stop(index)?;
                self.log("adaptive: pageout suspended during thrash hold window");
            }
            if !self.throttled_off {
                self.last_scan_ms = 0;
            }
            self.throttled_off = true;
            *damon_stats = self.last_scheme_stats.clone();
            return Ok("throttled".to_string());
        }

        let running = damon::is_running(index);
        let force_scan = self.need_rebuild || self.throttled_off || !running;
        self.refresh_targets_if_due(now_ms, force_scan);

        // With no eligible targets, starting vaddr kdamond would stop itself
        // immediately (kdamond_need_stop). Stay idle and wait for a target.
        if self.desired_targets.is_empty() {
            if running {
                damon::stop(index)?;
            }
            self.kernel_targets.clear();
            self.applied_quota_ms = 0;
            self.applied_budget_bytes = 0;
            self.throttled_off = false;
            self.need_rebuild = true;
            self.last_error.clear();
            *damon_stats = self.last_scheme_stats.clone();
            return Ok("idle-no-targets".to_string());
        }

        if self.need_rebuild || (self.throttled_off && !running) {
            let targets = self.desired_targets.clone();
            self.full_rebuild(&targets, &eff)?;
        } else if !running {
            // kdamond stopped unexpectedly (for example all targets exited or
            // an external manager turned it off). Rebuild our owned instance.
            self.log("owned kdamond stopped unexpectedly; rebuilding");
            let targets = self.desired_targets.clone();
            self.full_rebuild(&targets, &eff)?;
        } else {
            if let Err(e) = self.sync_targets_live(&eff) {
                self.ws_fail_count = self.ws_fail_count.saturating_add(1);
                self.last_error = format!("target sync: {}", e);
                // Fall back to a clean rebuild.
                let targets = self.desired_targets.clone();
                self.full_rebuild(&targets, &eff)?;
            }
            if eff.quota_ms != self.applied_quota_ms
                || eff.budget_bytes != self.applied_budget_bytes
            {
                if let Err(e) = damon::update_quotas_live(
                    index,
                    eff.quota_ms,
                    eff.budget_bytes,
                    self.profile.reset_interval_ms,
                ) {
                    self.last_error = format!("quota update: {}; rebuilding", e);
                    let targets = self.desired_targets.clone();
                    self.full_rebuild(&targets, &eff)?;
                } else {
                    self.applied_quota_ms = eff.quota_ms;
                    self.applied_budget_bytes = eff.budget_bytes;
                }
            }
        }

        if damon::is_running(index) {
            match damon::update_scheme_stats(index) {
                Ok(s) => {
                    let prev_applied = self.last_scheme_stats.sz_applied;
                    if s.sz_applied > prev_applied && s.nr_applied > self.last_scheme_stats.nr_applied {
                        // Observable pageout activity; retained in snapshot.
                    }
                    self.last_scheme_stats = s.clone();
                    *damon_stats = s;
                }
                Err(e) => {
                    self.last_error = format!("update_schemes_stats: {}", e);
                    *damon_stats = self.last_scheme_stats.clone();
                }
            }
        } else {
            *damon_stats = self.last_scheme_stats.clone();
        }

        let state = if eff.throttle_pct < 100 {
            format!("active(throttle={}%)", eff.throttle_pct)
        } else {
            "active".to_string()
        };
        Ok(state)
    }

    fn read_last_stats(&self) -> DamonSchemeStats {
        if let Some(idx) = self.index {
            let s = damon::read_scheme_stats(idx);
            if s.nr_applied > 0 || s.nr_tried > 0 || self.last_scheme_stats.nr_applied > 0 {
                return s;
            }
        }
        self.last_scheme_stats.clone()
    }

    #[allow(clippy::too_many_arguments)]
    fn write_status(
        &mut self,
        loop_start_ms: u64,
        state: &str,
        mem: &MemInfo,
        zram: &Zram,
        swap: &metrics::SwapInfo,
        psi_mem: &Psi,
        psi_cpu: &Psi,
        power: &PowerInfo,
        rates: &Rates,
        eff: &Effective,
        damon_stats: &DamonSchemeStats,
        paused_user: bool,
        paused_suspend: bool,
    ) {
        let now_ms = util::epoch_ms();
        let index = self.index;
        let kstate = index
            .map(|i| util::read_trim(&damon::kdamond_dir(i).join("state")).unwrap_or_default())
            .unwrap_or_default();
        let kpid = index
            .and_then(|i| util::read_i64(&damon::kdamond_dir(i).join("pid")))
            .unwrap_or(-1);
        let avail_ops = index.map(damon::read_avail_operations).unwrap_or_default();
        let alive_targets = self.kernel_targets.iter().filter(|t| t.alive).count();
        let mut lines: Vec<String> = Vec::new();
        lines.push("version=1".to_string());
        lines.push(format!("updated_epoch_ms={}", now_ms));
        lines.push(format!("daemon_pid={}", self.self_pid));
        lines.push(format!("boot_id={}", self.boot_id));
        lines.push(format!("dry_run={}", if self.dry_run { 1 } else { 0 }));
        lines.push(format!("state={}", state));
        lines.push(format!("profile={}", self.profile_name));
        lines.push(format!("paused_user={}", if paused_user { 1 } else { 0 }));
        lines.push(format!("paused_suspend={}", if paused_suspend { 1 } else { 0 }));
        lines.push(format!("owns_kdamond={}", if self.owns { 1 } else { 0 }));
        lines.push(format!("kdamond_index={}", index.map(|i| i.to_string()).unwrap_or_else(|| "-".to_string())));
        lines.push(format!("kdamond_state={}", if kstate.is_empty() { "-" } else { &kstate }));
        lines.push(format!("kdamond_pid={}", kpid));
        lines.push(format!("avail_operations={}", avail_ops.replace('\n', ",")));
        lines.push(format!("targets_desired={}", self.desired_targets.len()));
        lines.push(format!("targets_applied={}", self.kernel_targets.len()));
        lines.push(format!("targets_alive={}", alive_targets));
        lines.push(format!("targets_rebuild_threshold={}", self.cfg.dead_targets_rebuild));
        lines.push(format!("throttle_level={}", self.adaptive.level));
        lines.push(format!("throttle_pct={}", eff.throttle_pct));
        lines.push(format!("battery_scale_pct={}", eff.battery_pct));
        lines.push(format!("effective_scale_pct={}", eff.combined_pct));
        lines.push(format!("effective_quota_ms={}", eff.quota_ms));
        lines.push(format!("effective_budget_bytes={}", eff.budget_bytes));
        lines.push(format!("applied_quota_ms={}", self.applied_quota_ms));
        lines.push(format!("applied_budget_bytes={}", self.applied_budget_bytes));
        lines.push(format!("thrashing={}", if self.adaptive.thrashing { 1 } else { 0 }));
        lines.push(format!("thrash_events={}", self.adaptive.thrash_events));
        lines.push(format!("rebuild_count={}", self.rebuild_count));
        lines.push(format!("last_loop_ms={}", loop_start_ms));
        lines.push(format!("last_error={}", self.last_error.replace('\n', " ")));
        lines.push(format!("power_ac_online={}", if power.ac_online { 1 } else { 0 }));
        lines.push(format!("power_on_battery={}", if power.on_battery() { 1 } else { 0 }));
        lines.push(format!("battery_status={}", power.status));
        lines.push(format!("battery_capacity={}", power.capacity.map(|v| v.to_string()).unwrap_or_else(|| "NA".to_string())));
        lines.push(format!("battery_power_mw={}", power.power_mw().map(|v| format!("{:.1}", v)).unwrap_or_else(|| "NA".to_string())));
        lines.push(format!("mem_total_kib={}", mem.mem_total_kib));
        lines.push(format!("mem_free_kib={}", mem.mem_free_kib));
        lines.push(format!("mem_available_kib={}", mem.mem_available_kib));
        lines.push(format!("cached_kib={}", mem.cached_kib));
        lines.push(format!("anon_pages_kib={}", mem.anon_pages_kib));
        lines.push(format!("swap_total_kib={}", mem.swap_total_kib));
        lines.push(format!("swap_free_kib={}", mem.swap_free_kib));
        lines.push(format!("swaps_total_kib={}", swap.total_kib));
        lines.push(format!("swaps_used_kib={}", swap.used_kib));
        lines.push(format!("swaps_zram_entries={}", swap.zram_entries));
        lines.push(format!("swaps_non_zram_entries={}", swap.non_zram_entries));
        lines.push(format!("swaps_priority={}", swap.priority.map(|v| v.to_string()).unwrap_or_else(|| "NA".to_string())));
        lines.push(format!("psi_mem_some_avg10={:.2}", psi_mem.some_avg10));
        lines.push(format!("psi_mem_some_avg60={:.2}", psi_mem.some_avg60));
        lines.push(format!("psi_mem_full_avg10={:.2}", psi_mem.full_avg10));
        lines.push(format!("psi_cpu_some_avg10={:.2}", psi_cpu.some_avg10));
        lines.push(format!("psi_cpu_some_avg60={:.2}", psi_cpu.some_avg60));
        lines.push(format!("zram_present={}", if zram.present { 1 } else { 0 }));
        lines.push(format!("zram_algorithm={}", zram.algorithm.replace('\n', " ")));
        lines.push(format!("zram_disksize_bytes={}", zram.disksize_bytes));
        lines.push(format!("zram_orig_bytes={}", zram.orig_bytes));
        lines.push(format!("zram_compr_bytes={}", zram.compr_bytes));
        lines.push(format!("zram_mem_used_bytes={}", zram.mem_used_bytes));
        lines.push(format!("zram_mem_used_max_bytes={}", zram.mem_used_max_bytes));
        lines.push(format!("zram_saved_bytes={}", zram.saved_bytes()));
        lines.push(format!("zram_compression_ratio_permil={}", zram.compression_ratio_permil()));
        lines.push(format!("zram_effective_ratio_permil={}", zram.effective_ratio_permil()));
        lines.push(format!("zram_same_pages={}", zram.same_pages));
        lines.push(format!("zram_reads={}", zram.reads));
        lines.push(format!("zram_read_sectors={}", zram.read_sectors));
        lines.push(format!("zram_writes={}", zram.writes));
        lines.push(format!("zram_write_sectors={}", zram.write_sectors));
        lines.push(format!("zram_failed_reads={}", zram.failed_reads));
        lines.push(format!("zram_failed_writes={}", zram.failed_writes));
        lines.push(format!("zram_notify_free={}", zram.notify_free));
        lines.push(format!("swapin_bytes_s={:.0}", rates.swapin_bytes_s));
        lines.push(format!("swapout_bytes_s={:.0}", rates.swapout_bytes_s));
        lines.push(format!("major_faults_s={:.1}", rates.major_faults_s));
        lines.push(format!("refault_anon_pages_s={:.1}", rates.refault_anon_pages_s));
        lines.push(format!("zram_read_bytes_s={:.0}", rates.zram_read_bytes_s));
        lines.push(format!("zram_write_bytes_s={:.0}", rates.zram_write_bytes_s));
        lines.push(format!("damon_nr_tried={}", damon_stats.nr_tried));
        lines.push(format!("damon_sz_tried={}", damon_stats.sz_tried));
        lines.push(format!("damon_nr_applied={}", damon_stats.nr_applied));
        lines.push(format!("damon_sz_applied={}", damon_stats.sz_applied));
        lines.push(format!("damon_qt_exceeds={}", damon_stats.qt_exceeds));
        lines.push(format!("uptime_ms={}", now_ms.saturating_sub(self.start_ms)));
        for (i, t) in self.desired_targets.iter().enumerate() {
            lines.push(format!(
                "target.{}={}|{}|{}|{}",
                i, t.pid, t.starttime, t.comm.replace('|', "_"), t.rss_anon_kib
            ));
        }
        let content = lines.join("\n") + "\n";
        if let Err(e) = util::atomic_write(&self.status_path(), &content) {
            self.log(&format!("status write failed: {}", e));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adaptive_throttles_and_recovers_with_hysteresis() {
        let mut a = Adaptive::new();
        a.update(false, 0, 15_000, 30_000);
        assert_eq!(a.level, 0);
        assert_eq!(a.pct(), 100);

        a.update(true, 1_000, 15_000, 30_000);
        assert_eq!(a.level, 1);
        assert_eq!(a.pct(), 50);
        // Held until the hold interval elapses.
        a.update(true, 5_000, 15_000, 30_000);
        assert_eq!(a.level, 1);
        a.update(true, 16_000, 15_000, 30_000);
        assert_eq!(a.level, 2);
        assert_eq!(a.pct(), 25);
        a.update(true, 31_000, 15_000, 30_000);
        assert_eq!(a.level, 3);
        assert_eq!(a.pct(), 0);
        // Saturates at full suspension.
        a.update(true, 46_000, 15_000, 30_000);
        assert_eq!(a.level, 3);

        // Healthy before the hold ends: stays fully suspended.
        a.update(false, 32_000, 15_000, 30_000);
        assert_eq!(a.level, 3);
        // After the hold ends, recover one step and wait recover_ms.
        a.update(false, 46_000, 15_000, 30_000);
        assert_eq!(a.level, 2);
        assert_eq!(a.pct(), 25);
        a.update(false, 75_000, 15_000, 30_000);
        assert_eq!(a.level, 2);
        a.update(false, 76_000, 15_000, 30_000);
        assert_eq!(a.level, 1);
        a.update(false, 106_000, 15_000, 30_000);
        assert_eq!(a.level, 0);
        assert_eq!(a.pct(), 100);
    }
}
