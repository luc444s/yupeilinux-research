use std::fs;
use std::path::{Path, PathBuf};

use crate::config::Config;
use crate::damon;
use crate::metrics::{self, Zram};
use crate::util;

const VERSION: &str = env!("CARGO_PKG_VERSION");

pub fn run(args: &[String]) -> i32 {
    match args.get(1).map(|s| s.as_str()) {
        None | Some("help") | Some("--help") | Some("-h") => {
            print_help();
            0
        }
        Some("version") | Some("--version") | Some("-V") => {
            println!("yupei-zramd {}", VERSION);
            0
        }
        Some("run") => {
            let mut dry_run = false;
            for a in &args[2..] {
                match a.as_str() {
                    "--dry-run" => dry_run = true,
                    other => {
                        eprintln!("yupei-zramd run: unknown argument {:?}", other);
                        return 2;
                    }
                }
            }
            crate::daemon::run(dry_run)
        }
        Some("status") => cmd_status(),
        Some("stats") => cmd_stats(),
        Some("doctor") => cmd_doctor(),
        Some("profile") => cmd_profile(args.get(2).map(|s| s.as_str())),
        Some("pause") => cmd_pause(),
        Some("resume") => cmd_resume(),
        Some("suspend-pre") => cmd_suspend_pre(),
        Some("suspend-post") => cmd_suspend_post(),
        Some(other) => {
            eprintln!("yupei-zramd: unknown command {:?}", other);
            print_help();
            2
        }
    }
}

fn print_help() {
    println!(
        "yupei-zramd {} — proactive ZRAM compression via DAMON\n\n\
USAGE:\n  yupei-zramd run [--dry-run]\n  yupei-zramd status\n  yupei-zramd stats\n\
  yupei-zramd doctor\n  yupei-zramd profile [balanced|aggressive|battery]\n\
  yupei-zramd pause\n  yupei-zramd resume\n  yupei-zramd version\n\n\
Internal suspend hook commands: suspend-pre, suspend-post",
        VERSION
    );
}

fn load_config() -> Result<Config, String> {
    Config::load(&util::config_path())
}

fn read_status(run_dir: &Path) -> Option<std::collections::BTreeMap<String, String>> {
    let text = fs::read_to_string(run_dir.join("status")).ok()?;
    Some(util::parse_key_values(&text))
}

fn kv<'a>(map: &'a std::collections::BTreeMap<String, String>, key: &str) -> &'a str {
    map.get(key).map(|s| s.as_str()).unwrap_or("?")
}

fn signal_daemon(run_dir: &Path, sig: i32) -> Option<u32> {
    let pid = util::daemon_pid(run_dir)?;
    util::signal_pid(pid, sig);
    Some(pid)
}

fn snapshot_age_ms(map: &std::collections::BTreeMap<String, String>) -> u64 {
    map.get("updated_epoch_ms")
        .and_then(|v| v.parse::<u64>().ok())
        .map(|t| util::epoch_ms().saturating_sub(t))
        .unwrap_or(u64::MAX)
}

fn cmd_status() -> i32 {
    let cfg = match load_config() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("yupei-zramd: configuration error: {}", e);
            return 1;
        }
    };
    let run_dir = util::run_dir();
    let alive_pid = util::daemon_pid(&run_dir);
    let status = read_status(&run_dir);
    match &status {
        Some(s) if alive_pid.is_some() => {
            let age = snapshot_age_ms(s);
            println!("daemon: running pid={} (snapshot age {:.1}s)", alive_pid.unwrap(), age as f64 / 1000.0);
            println!("state: {}   profile: {}   dry_run: {}", kv(s, "state"), kv(s, "profile"), kv(s, "dry_run"));
            println!(
                "kdamond: index={} state={} pid={} owned={}",
                kv(s, "kdamond_index"), kv(s, "kdamond_state"), kv(s, "kdamond_pid"), kv(s, "owns_kdamond")
            );
            println!(
                "targets: desired={} applied={} alive={}",
                kv(s, "targets_desired"), kv(s, "targets_applied"), kv(s, "targets_alive")
            );
            println!(
                "throttle: level={} pct={}% thrashing={} events={} effective_scale={}%",
                kv(s, "throttle_level"), kv(s, "throttle_pct"), kv(s, "thrashing"),
                kv(s, "thrash_events"), kv(s, "effective_scale_pct")
            );
            println!(
                "quotas: effective_ms={} effective_budget={} applied_ms={} applied_budget={}",
                kv(s, "effective_quota_ms"),
                util::format_bytes(kv(s, "effective_budget_bytes").parse().unwrap_or(0)),
                kv(s, "applied_quota_ms"),
                util::format_bytes(kv(s, "applied_budget_bytes").parse().unwrap_or(0))
            );
            println!(
                "power: {} capacity={}% power={} mW",
                kv(s, "battery_status"), kv(s, "battery_capacity"), kv(s, "battery_power_mw")
            );
            println!(
                "memory: MemAvailable={} anon={} zram_used={} saved={}",
                util::format_bytes(kv(s, "mem_available_kib").parse::<u64>().unwrap_or(0) * 1024),
                util::format_bytes(kv(s, "anon_pages_kib").parse::<u64>().unwrap_or(0) * 1024),
                util::format_bytes(kv(s, "zram_mem_used_bytes").parse::<u64>().unwrap_or(0)),
                util::format_bytes(kv(s, "zram_saved_bytes").parse::<u64>().unwrap_or(0))
            );
            println!(
                "rates: swapin={}/s swapout={}/s major_faults={}/s",
                util::format_bytes(kv(s, "swapin_bytes_s").parse::<u64>().unwrap_or(0)),
                util::format_bytes(kv(s, "swapout_bytes_s").parse::<u64>().unwrap_or(0)),
                kv(s, "major_faults_s")
            );
            if kv(s, "last_error") != "" && kv(s, "last_error") != "?" {
                println!("last_error: {}", kv(s, "last_error"));
            }
            if age > 20_000 {
                println!("warning: snapshot is stale ({:.1}s old)", age as f64 / 1000.0);
            }
        }
        Some(s) => {
            println!("daemon: not running");
            println!("last snapshot: state={} profile={} at_epoch_ms={}", kv(s, "state"), kv(s, "profile"), kv(s, "updated_epoch_ms"));
        }
        None => {
            println!("daemon: not running");
            println!("configured profile: {}", cfg.active_profile_name());
            println!("(no runtime snapshot at {})", run_dir.join("status").display());
        }
    }
    0
}

fn cmd_stats() -> i32 {
    let run_dir = util::run_dir();
    let status = read_status(&run_dir).unwrap_or_default();
    let alive = util::daemon_pid(&run_dir);
    let mem = metrics::read_meminfo();
    let vm = metrics::read_vmstat();
    let zram = Zram::read();
    let swap = metrics::read_swaps();
    let psi_mem = metrics::read_psi("/proc/pressure/memory");
    let psi_cpu = metrics::read_psi("/proc/pressure/cpu");
    let psi_io = metrics::read_psi("/proc/pressure/io");
    let power = metrics::read_power();

    println!("== yupei-zramd stats ==");
    println!(
        "daemon={} state={} profile={} dry_run={} kdamond={}/{}",
        alive.map(|p| p.to_string()).unwrap_or_else(|| "not-running".to_string()),
        kv(&status, "state"), kv(&status, "profile"), kv(&status, "dry_run"),
        kv(&status, "kdamond_state"), kv(&status, "kdamond_pid")
    );
    println!("updated_epoch_ms={} snapshot_age_ms={}", kv(&status, "updated_epoch_ms"), snapshot_age_ms(&status));

    println!("\n== memory (/proc/meminfo) ==");
    println!("MemTotal       {:>10} KiB", mem.mem_total_kib);
    println!("MemFree        {:>10} KiB", mem.mem_free_kib);
    println!("MemAvailable   {:>10} KiB  ({})", mem.mem_available_kib, util::format_bytes(mem.mem_available_kib * 1024));
    println!("Cached         {:>10} KiB", mem.cached_kib);
    println!("AnonPages      {:>10} KiB", mem.anon_pages_kib);
    println!("Shmem          {:>10} KiB", mem.shmem_kib);
    println!("SwapTotal      {:>10} KiB", mem.swap_total_kib);
    println!("SwapFree       {:>10} KiB", mem.swap_free_kib);
    println!("SwapUsed       {:>10} KiB  ({})", mem.swap_total_kib.saturating_sub(mem.swap_free_kib), util::format_bytes(mem.swap_total_kib.saturating_sub(mem.swap_free_kib) * 1024));

    println!("\n== swap ==");
    println!(
        "zram_entries={} non_zram_entries={} total={} KiB used={} KiB priority={:?}",
        swap.zram_entries, swap.non_zram_entries, swap.total_kib, swap.used_kib, swap.priority
    );

    println!("\n== zram0 ==");
    println!("present={} algorithm={} disksize={}", zram.present, zram.algorithm.trim(), util::format_bytes(zram.disksize_bytes));
    println!("orig_data_size={} ({})", zram.orig_bytes, util::format_bytes(zram.orig_bytes));
    println!("compr_data_size={} ({})", zram.compr_bytes, util::format_bytes(zram.compr_bytes));
    println!("mem_used_total={} ({})", zram.mem_used_bytes, util::format_bytes(zram.mem_used_bytes));
    println!("mem_used_max={} saved_net={} ({})", zram.mem_used_max_bytes, zram.saved_bytes(), util::format_bytes(zram.saved_bytes()));
    println!(
        "compression_ratio={:.2}x effective_ratio={:.2}x same_pages={} huge_pages={} failed_reads={} failed_writes={}",
        zram.compression_ratio_permil() as f64 / 1000.0,
        zram.effective_ratio_permil() as f64 / 1000.0,
        zram.same_pages, zram.huge_pages, zram.failed_reads, zram.failed_writes
    );
    println!("reads={} read_sectors={} writes={} write_sectors={}", zram.reads, zram.read_sectors, zram.writes, zram.write_sectors);

    println!("\n== PSI ==");
    println!("memory: some avg10={:.2} avg60={:.2} avg300={:.2} full avg10={:.2} avg60={:.2}", psi_mem.some_avg10, psi_mem.some_avg60, psi_mem.some_avg300, psi_mem.full_avg10, psi_mem.full_avg60);
    println!("cpu:    some avg10={:.2} avg60={:.2} avg300={:.2}", psi_cpu.some_avg10, psi_cpu.some_avg60, psi_cpu.some_avg300);
    println!("io:     some avg10={:.2} avg60={:.2} some_total={}", psi_io.some_avg10, psi_io.some_avg60, psi_io.some_total_us);

    println!("\n== vmstat ==");
    println!("pswpin={} pswpout={} pgmajfault={} workingset_refault_anon={} pgsteal_anon={} pgscan_anon={} oom_kill={} allocstall={}",
        vm.pswpin, vm.pswpout, vm.pgmajfault, vm.workingset_refault_anon, vm.pgsteal_anon, vm.pgscan_anon, vm.oom_kill, vm.allocstall);

    if !status.is_empty() {
        println!("\n== daemon snapshot ==");
        println!("state={} throttle_level={} throttle_pct={} thrashing={} events={}",
            kv(&status, "state"), kv(&status, "throttle_level"), kv(&status, "throttle_pct"), kv(&status, "thrashing"), kv(&status, "thrash_events"));
        println!("effective: quota_ms={} budget={} battery_scale={}% combined_scale={}%",
            kv(&status, "effective_quota_ms"),
            util::format_bytes(kv(&status, "effective_budget_bytes").parse::<u64>().unwrap_or(0)),
            kv(&status, "battery_scale_pct"), kv(&status, "effective_scale_pct"));
        println!("rates: swapin={}/s swapout={}/s major_faults={}/s refault_anon={}/s zram_read={}/s zram_write={}/s",
            util::format_bytes(kv(&status, "swapin_bytes_s").parse::<u64>().unwrap_or(0)),
            util::format_bytes(kv(&status, "swapout_bytes_s").parse::<u64>().unwrap_or(0)),
            kv(&status, "major_faults_s"), kv(&status, "refault_anon_pages_s"),
            util::format_bytes(kv(&status, "zram_read_bytes_s").parse::<u64>().unwrap_or(0)),
            util::format_bytes(kv(&status, "zram_write_bytes_s").parse::<u64>().unwrap_or(0)));
        println!("DAMON stats: nr_tried={} sz_tried={} nr_applied={} sz_applied={} qt_exceeds={}",
            kv(&status, "damon_nr_tried"), util::format_bytes(kv(&status, "damon_sz_tried").parse::<u64>().unwrap_or(0)),
            kv(&status, "damon_nr_applied"), util::format_bytes(kv(&status, "damon_sz_applied").parse::<u64>().unwrap_or(0)),
            kv(&status, "damon_qt_exceeds"));
        println!("targets: desired={} applied={} alive={} rebuild_count={}",
            kv(&status, "targets_desired"), kv(&status, "targets_applied"), kv(&status, "targets_alive"), kv(&status, "rebuild_count"));
        let mut targets = Vec::new();
        for (k, v) in &status {
            if k.starts_with("target.") {
                targets.push(v.clone());
            }
        }
        targets.sort_by_key(|v| v.split('|').next().and_then(|x| x.parse::<u32>().ok()).unwrap_or(0));
        for (i, t) in targets.iter().enumerate() {
            let parts: Vec<&str> = t.split('|').collect();
            if parts.len() >= 4 {
                println!("  target[{:02}] pid={} comm={} rss_anon={} KiB", i, parts[0], parts[2], parts[3]);
            }
        }
        if !kv(&status, "last_error").is_empty() {
            println!("last_error: {}", kv(&status, "last_error"));
        }
    }
    println!("\n== power ==");
    println!("ac_online={} battery={} capacity={:?}% current={:?}uA voltage={:?}uV power={:?}mW",
        power.ac_online, power.status, power.capacity, power.current_now_ua, power.voltage_now_uv, power.power_mw());
    0
}

struct Doctor {
    fails: usize,
    warns: usize,
}

impl Doctor {
    fn pass(&self, msg: &str) {
        println!("[PASS] {}", msg);
    }
    fn warn(&mut self, msg: &str) {
        self.warns += 1;
        println!("[WARN] {}", msg);
    }
    fn fail(&mut self, msg: &str) {
        self.fails += 1;
        println!("[FAIL] {}", msg);
    }
    fn info(&self, msg: &str) {
        println!("[INFO] {}", msg);
    }
}

fn cmd_doctor() -> i32 {
    let mut d = Doctor { fails: 0, warns: 0 };
    println!("== yupei-zramd doctor ==");

    let cfg = match load_config() {
        Ok(c) => {
            d.pass(&format!("configuration loaded from {}", util::config_path().display()));
            c
        }
        Err(e) => {
            d.fail(&format!("configuration error: {}", e));
            return 1;
        }
    };
    if util::euid() == 0 {
        d.pass("running as root (required for DAMON sysfs writes)");
    } else {
        d.fail("not running as root; daemon needs root for DAMON sysfs");
    }
    for required in ["balanced", "aggressive", "battery"] {
        match cfg.profile(required) {
            Ok(p) => d.pass(&format!(
                "profile {}: sample={}ms aggr={}ms update={}ms age={}s ({} intervals) quota={}ms/s budget={}MiB/s",
                required, p.sample_ms, p.aggregation_ms, p.update_ms, p.min_age_s,
                p.age_min_intervals(), p.quota_ms, p.budget_mib_s
            )),
            Err(e) => d.fail(&format!("profile {}: {}", required, e)),
        }
    }
    let protected_ok = ["gnome-shell", "mutter", "pipewire", "wireplumber", "systemd"]
        .iter()
        .all(|n| cfg.protected_comms.iter().any(|p| p == n));
    if protected_ok {
        d.pass("protected process list includes GNOME Shell/Mutter/PipeWire/WirePlumber/systemd");
    } else {
        d.warn("protected process list is missing one of the baseline protected names");
    }

    if !damon::available() {
        d.fail("DAMON sysfs admin interface missing (/sys/kernel/mm/damon/admin)");
    } else {
        d.pass("DAMON sysfs admin interface present");
        let hint = damon::check_damon_config_hint();
        d.info(&format!("DAMON symbols: {}", hint));
        if !hint.contains("damon_pa=true") {
            d.warn("CONFIG_DAMON_PADDR appears absent (damon_pa symbols not found): vaddr/fvaddr only; anon/memcg filters are not implemented for vaddr/fvaddr, so anon-only filtering is unavailable");
        }
        match damon::list() {
            Ok(list) => {
                let own = damon::read_ownership(&util::run_dir());
                let st = damon::classify(&list, &own, &util::boot_id());
                d.info(&format!("kdamonds: nr={} classify={:?}", list.nr, st));
                match st {
                    damon::OwnershipStatus::None => d.pass("no existing DAMON kdamonds; daemon can create its own index 0"),
                    damon::OwnershipStatus::Ours => d.pass("existing DAMON kdamond is owned by yupei-zramd (current boot)"),
                    damon::OwnershipStatus::Foreign => d.warn("foreign DAMON kdamond(s) present; daemon will refuse to overwrite them until they are gone"),
                }
                if let Some(k) = list.items.first() {
                    let avail = damon::read_avail_operations(k.index);
                    d.info(&format!("kdamond[{}] state={} pid={} avail_operations={}", k.index, k.state, k.pid, avail.replace('\n', ",")));
                    if !avail.is_empty() && !avail.split_whitespace().any(|x| x == "vaddr") {
                        d.fail("vaddr DAMON operation not available");
                    }
                    if !avail.is_empty() && avail.split_whitespace().any(|x| x == "paddr") {
                        d.warn("paddr operation unexpectedly available; daemon still uses vaddr");
                    }
                }
            }
            Err(e) => d.fail(&format!("cannot read DAMON kdamonds: {}", e)),
        }
    }

    let z = Zram::read();
    if !z.present {
        d.fail("zram0 block device missing");
    } else {
        if z.algorithm.contains("[zstd]") {
            d.pass(&format!("zram0 compression algorithm zstd selected ({})", z.algorithm.trim()));
        } else {
            d.fail(&format!("zram0 does not report [zstd] selected: {:?}", z.algorithm));
        }
        if z.disksize_bytes >= 8 * 1024 * 1024 * 1024 {
            d.pass(&format!("zram0 disksize={} ({} bytes)", util::format_bytes(z.disksize_bytes), z.disksize_bytes));
        } else {
            d.warn(&format!("zram0 disksize is only {} bytes", z.disksize_bytes));
        }
    }
    let swaps = metrics::read_swaps();
    if swaps.zram_entries > 0 {
        d.pass(&format!("zram swap active: {} entries priority={:?}", swaps.zram_entries, swaps.priority));
        if swaps.priority.unwrap_or(0) != 100 {
            d.warn(&format!("zram swap priority is {:?}, expected 100", swaps.priority));
        }
    } else {
        d.fail("no active zram swap in /proc/swaps");
    }
    if swaps.non_zram_entries > 0 {
        d.fail(&format!("{} non-zram swap entries present (disk swap must stay absent)", swaps.non_zram_entries));
    } else {
        d.pass("no disk/swapfile swap entries");
    }
    if Path::new("/sys/module/zswap").exists() {
        d.warn("zswap module present (CONFIG_ZSWAP was expected disabled)");
    } else {
        d.pass("zswap disabled/absent");
    }
    if Path::new("/sys/block/zram0/backing_dev").exists() {
        let bd = fs::read_to_string("/sys/block/zram0/backing_dev").unwrap_or_default();
        if !bd.trim().is_empty() && bd.trim() != "none" {
            d.warn(&format!("zram0 backing_dev is set: {:?}", bd.trim()));
        } else {
            d.pass("zram0 writeback/backing_dev not configured");
        }
    } else {
        d.pass("zram0 writeback/backing_dev sysfs absent (no UFS writeback path)");
    }
    let swappiness = fs::read_to_string("/proc/sys/vm/swappiness").unwrap_or_default();
    d.info(&format!("vm.swappiness={}", swappiness.trim()));
    let mem = metrics::read_meminfo();
    d.info(&format!("MemTotal={} KiB MemAvailable={} KiB ({})", mem.mem_total_kib, mem.mem_available_kib, util::format_bytes(mem.mem_available_kib * 1024)));

    let unit = PathBuf::from("/etc/systemd/system/yupei-zramd.service");
    if unit.exists() {
        d.pass("systemd unit installed at /etc/systemd/system/yupei-zramd.service");
        let enabled = Path::new("/etc/systemd/system/multi-user.target.wants/yupei-zramd.service").exists()
            || Path::new("/etc/systemd/system/graphical.target.wants/yupei-zramd.service").exists();
        if enabled {
            d.warn("yupei-zramd.service appears enabled; permanent enable requires explicit user approval");
        } else {
            d.pass("yupei-zramd.service is not enabled permanently");
        }
    } else {
        d.info("systemd unit not installed yet at /etc/systemd/system/yupei-zramd.service");
    }
    let hook_paths = [
        PathBuf::from("/usr/lib/systemd/system-sleep/yupei-zramd"),
        PathBuf::from("/etc/systemd/system-sleep/yupei-zramd"),
    ];
    if hook_paths.iter().any(|p| p.exists()) {
        d.pass("systemd sleep hook installed for suspend/resume coordination");
    } else {
        d.warn("systemd sleep hook yupei-zramd not installed");
    }
    let run_dir = util::run_dir();
    match util::daemon_pid(&run_dir) {
        Some(pid) => {
            d.pass(&format!("daemon running pid={}", pid));
            if let Some(s) = read_status(&run_dir) {
                let age = snapshot_age_ms(&s);
                if age <= 20_000 {
                    d.pass(&format!("runtime snapshot fresh ({:.1}s old), state={} profile={}", age as f64 / 1000.0, kv(&s, "state"), kv(&s, "profile")));
                } else {
                    d.warn(&format!("runtime snapshot stale ({:.1}s old)", age as f64 / 1000.0));
                }
                if kv(&s, "state") == "blocked-foreign" {
                    d.warn("daemon is blocked by a foreign DAMON instance");
                }
            } else {
                d.warn("daemon running but no snapshot yet");
            }
        }
        None => d.info("daemon not running"),
    }
    let power = metrics::read_power();
    d.info(&format!("power: ac_online={} battery_status={} capacity={:?}% power={:?}mW", power.ac_online, power.status, power.capacity, power.power_mw()));

    println!("\nresult: {} fail(s), {} warning(s)", d.fails, d.warns);
    if d.fails > 0 { 1 } else { 0 }
}

fn cmd_profile(arg: Option<&str>) -> i32 {
    let cfg = match load_config() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("yupei-zramd: configuration error: {}", e);
            return 1;
        }
    };
    let run_dir = util::run_dir();
    match arg {
        None | Some("show") | Some("status") => {
            let active = cfg.active_profile_name();
            println!("configured active profile: {}", active);
            if let Some(s) = read_status(&run_dir) {
                println!("daemon profile: {} (state={})", kv(&s, "profile"), kv(&s, "state"));
            }
            0
        }
        Some(name) => {
            let p = match cfg.profile(name) {
                Ok(p) => p,
                Err(e) => {
                    eprintln!("yupei-zramd profile: {}", e);
                    eprintln!("available profiles: balanced, aggressive, battery");
                    return 2;
                }
            };
            let path = util::active_profile_path();
            if let Err(e) = util::atomic_write(&path, &format!("{}\n", name)) {
                eprintln!("yupei-zramd profile: cannot write {}: {}", path.display(), e);
                return 1;
            }
            let signaled = signal_daemon(&run_dir, util::SIGHUP).is_some();
            println!(
                "active profile set to {} (age={}s, quota={}ms/s, budget={}MiB/s){}",
                name, p.min_age_s, p.quota_ms, p.budget_mib_s,
                if signaled { "; daemon reload signaled" } else { "; daemon not running" }
            );
            0
        }
    }
}

fn wait_for_snapshot<F: Fn(&std::collections::BTreeMap<String, String>) -> bool>(run_dir: &Path, predicate: F, timeout_ms: u64) -> bool {
    let start = util::epoch_ms();
    loop {
        if let Some(s) = read_status(run_dir) {
            if predicate(&s) {
                return true;
            }
        }
        if util::epoch_ms().saturating_sub(start) >= timeout_ms {
            return false;
        }
        util::sleep_interruptible_ms(50);
    }
}

fn cmd_pause() -> i32 {
    let run_dir = util::run_dir();
    if let Err(e) = fs::create_dir_all(&run_dir) {
        eprintln!("yupei-zramd pause: {}: {}", run_dir.display(), e);
        return 1;
    }
    let _ = util::atomic_write(&run_dir.join("paused"), &format!("{}\n", util::epoch_ms() / 1000));
    if signal_daemon(&run_dir, util::SIGHUP).is_some() {
        let ok = wait_for_snapshot(
            &run_dir,
            |s| {
                let st = kv(s, "state");
                (st == "paused" || st == "suspended") && kv(s, "kdamond_state") != "on"
            },
            2500,
        );
        if ok {
            println!("paused: DAMON monitoring stopped");
        } else {
            println!("pause requested; waiting for daemon to acknowledge");
        }
    } else {
        println!("pause flag recorded; daemon is not running");
    }
    0
}

fn cmd_resume() -> i32 {
    let run_dir = util::run_dir();
    let _ = fs::remove_file(run_dir.join("paused"));
    if signal_daemon(&run_dir, util::SIGHUP).is_some() {
        let ok = wait_for_snapshot(
            &run_dir,
            |s| kv(s, "state") != "paused" && kv(s, "paused_user") == "0",
            5000,
        );
        if ok {
            println!("resumed");
        } else {
            println!("resume requested; daemon has not acknowledged yet");
        }
    } else {
        println!("pause flag cleared; daemon is not running");
    }
    0
}

fn cmd_suspend_pre() -> i32 {
    let run_dir = util::run_dir();
    let _ = fs::create_dir_all(&run_dir);
    let _ = util::atomic_write(&run_dir.join("suspended"), &format!("{}\n", util::epoch_ms() / 1000));
    if signal_daemon(&run_dir, util::SIGHUP).is_some() {
        let ok = wait_for_snapshot(
            &run_dir,
            |s| kv(s, "kdamond_state") != "on" && (kv(s, "state") == "suspended" || kv(s, "state") == "paused"),
            2500,
        );
        if !ok {
            // Defensive fallback: stop our owned kdamond directly if the daemon
            // is slow or stuck, so suspend is never blocked by monitoring.
            if let Some(own) = damon::read_ownership(&run_dir) {
                if own.boot_id == util::boot_id() {
                    let _ = damon::stop(own.index);
                }
            }
            println!("suspend-pre: timeout waiting for daemon; forced owned kdamond off if present");
        } else {
            println!("suspend-pre: monitoring paused");
        }
    }
    0
}

fn cmd_suspend_post() -> i32 {
    let run_dir = util::run_dir();
    let _ = fs::remove_file(run_dir.join("suspended"));
    if signal_daemon(&run_dir, util::SIGHUP).is_some() {
        println!("suspend-post: resume signaled");
    }
    0
}
