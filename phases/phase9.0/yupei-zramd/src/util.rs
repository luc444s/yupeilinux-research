use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::io::AsRawFd;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

pub const ADMIN_DIR: &str = "/sys/kernel/mm/damon/admin";
pub const DEFAULT_CONFIG: &str = "/etc/yupei-zramd/config.toml";
pub const DEFAULT_RUN_DIR: &str = "/run/yupei-zramd";
pub const DAEMON_NAME: &str = "yupei-zramd";

pub const SIGHUP: i32 = 1;
pub const SIGINT: i32 = 2;
pub const SIGTERM: i32 = 15;
pub const LOCK_EX: i32 = 2;
pub const LOCK_NB: i32 = 4;

extern "C" {
    fn signal(signum: i32, handler: usize) -> usize;
    fn kill(pid: i32, sig: i32) -> i32;
    fn geteuid() -> u32;
    fn flock(fd: i32, operation: i32) -> i32;
    fn nanosleep(req: *const Timespec, rem: *mut Timespec) -> i32;
    fn __errno_location() -> *mut i32;
}

#[repr(C)]
struct Timespec {
    tv_sec: i64,
    tv_nsec: i64,
}

pub fn euid() -> u32 {
    unsafe { geteuid() }
}

pub fn config_path() -> PathBuf {
    PathBuf::from(std::env::var("YUPEI_ZRAMD_CONFIG").unwrap_or_else(|_| DEFAULT_CONFIG.to_string()))
}

pub fn active_profile_path() -> PathBuf {
    if let Ok(p) = std::env::var("YUPEI_ZRAMD_ACTIVE_PROFILE") {
        return PathBuf::from(p);
    }
    config_path().parent().unwrap_or_else(|| Path::new("/etc/yupei-zramd")).join("active-profile")
}

pub fn run_dir() -> PathBuf {
    PathBuf::from(std::env::var("YUPEI_ZRAMD_RUN_DIR").unwrap_or_else(|_| DEFAULT_RUN_DIR.to_string()))
}

pub fn admin_dir() -> PathBuf {
    PathBuf::from(std::env::var("YUPEI_ZRAMD_ADMIN_DIR").unwrap_or_else(|_| ADMIN_DIR.to_string()))
}

pub fn epoch_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

pub fn read_string(path: &Path) -> io::Result<String> {
    let mut s = String::new();
    File::open(path)?.read_to_string(&mut s)?;
    Ok(s)
}

pub fn read_trim(path: &Path) -> io::Result<String> {
    Ok(read_string(path)?.trim().to_string())
}

pub fn read_opt(path: &Path) -> Option<String> {
    read_string(path).ok()
}

pub fn read_u64(path: &Path) -> Option<u64> {
    read_trim(path).ok()?.parse::<u64>().ok()
}

pub fn read_i64(path: &Path) -> Option<i64> {
    read_trim(path).ok()?.parse::<i64>().ok()
}

pub fn read_trim_str(path: &str) -> Option<String> {
    read_trim(Path::new(path)).ok()
}

pub fn write_str(path: &Path, data: &str) -> io::Result<()> {
    let mut f = OpenOptions::new().write(true).open(path)?;
    f.write_all(data.as_bytes())?;
    f.flush()
}

pub fn write_sysfs(path: &Path, value: &str) -> io::Result<()> {
    let mut f = OpenOptions::new().write(true).open(path)?;
    let data = if value.ends_with('\n') { value.to_string() } else { format!("{}\n", value) };
    f.write_all(data.as_bytes())?;
    f.flush()
}

pub fn atomic_write(path: &Path, data: &str) -> io::Result<()> {
    let dir = path.parent().unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(dir)?;
    let tmp = dir.join(format!(".{}.tmp.{}", path.file_name().and_then(|n| n.to_str()).unwrap_or("file"), std::process::id()));
    {
        let mut f = File::create(&tmp)?;
        f.write_all(data.as_bytes())?;
        f.sync_all().ok();
    }
    fs::rename(&tmp, path)?;
    Ok(())
}

pub fn boot_id() -> String {
    read_trim(Path::new("/proc/sys/kernel/random/boot_id")).unwrap_or_else(|_| "unknown".to_string())
}

pub fn proc_comm(pid: u32) -> Option<String> {
    read_trim(Path::new(&format!("/proc/{}/comm", pid))).ok()
}

pub fn pid_alive_with_comm(pid: u32, comm: &str) -> bool {
    if pid == 0 {
        return false;
    }
    matches!(proc_comm(pid), Some(c) if c == comm)
}

pub fn daemon_pid(run_dir: &Path) -> Option<u32> {
    let pid = read_u64(&run_dir.join("daemon.pid"))? as u32;
    if pid_alive_with_comm(pid, DAEMON_NAME) {
        Some(pid)
    } else {
        None
    }
}

pub fn signal_pid(pid: u32, sig: i32) -> bool {
    unsafe { kill(pid as i32, sig) == 0 }
}

pub fn flock_exclusive_nonblock(file: &File) -> bool {
    unsafe { flock(file.as_raw_fd(), LOCK_EX | LOCK_NB) == 0 }
}

pub fn sleep_interruptible_ms(ms: u64) {
    if ms == 0 {
        return;
    }
    let req = Timespec {
        tv_sec: (ms / 1000) as i64,
        tv_nsec: ((ms % 1000) * 1_000_000) as i64,
    };
    let mut rem = Timespec { tv_sec: 0, tv_nsec: 0 };
    unsafe {
        nanosleep(&req, &mut rem);
    }
}

pub fn install_signal_handler(handler: usize) {
    unsafe {
        signal(SIGHUP, handler);
        signal(SIGINT, handler);
        signal(SIGTERM, handler);
    }
}

pub fn errno() -> i32 {
    unsafe { *__errno_location() }
}

pub fn parse_key_values(text: &str) -> std::collections::BTreeMap<String, String> {
    let mut map = std::collections::BTreeMap::new();
    for line in text.lines() {
        if let Some((k, v)) = line.split_once('=') {
            map.insert(k.trim().to_string(), v.trim().to_string());
        }
    }
    map
}

pub fn format_bytes(bytes: u64) -> String {
    if bytes >= 1024 * 1024 * 1024 {
        format!("{:.2} GiB", bytes as f64 / (1024.0 * 1024.0 * 1024.0))
    } else if bytes >= 1024 * 1024 {
        format!("{:.1} MiB", bytes as f64 / (1024.0 * 1024.0))
    } else if bytes >= 1024 {
        format!("{:.1} KiB", bytes as f64 / 1024.0)
    } else {
        format!("{} B", bytes)
    }
}
