use std::env;
use std::fs::{self, File, OpenOptions};
use std::io;
use std::os::unix::fs::FileExt;
use std::os::unix::io::AsRawFd;
use std::path::Path;

const VERSION: &str = env!("CARGO_PKG_VERSION");

// Códigos de salida estables
const EXIT_OK: i32 = 0;
const EXIT_ERROR: i32 = 1;
const EXIT_USAGE: i32 = 2;
const EXIT_PERMISSION: i32 = 3;

// Atributos A/B de Qualcomm en GPT (byte 54 del gpt_entry:
// ATTRIBUTE_FLAG_OFFSET=48, AB_FLAG_OFFSET=54).
// Valores tomados de hardware/qcom/bootctrl/gpt-utils/gpt-utils.h
const AB_FLAG_OFFSET: usize = 54;
const AB_PARTITION_ATTR_SLOT_ACTIVE: u8 = 0x04;
const AB_PARTITION_ATTR_BOOT_SUCCESSFUL: u8 = 0x40;
const AB_PARTITION_ATTR_UNBOOTABLE: u8 = 0x80;
const AB_SLOT_ACTIVE_VAL: u8 = 0x3F;

const AB_PTN_LIST: &[&str] = &[
    "xbl", "xbl_config", "multiimgoem", "multiimgqti", "tme_fw", "tme_seq_patch",
    "tme_cfg", "xbl_ac_cfg", "sbl1", "rpm", "tz", "aboot", "abl", "hyp", "lksecapp",
    "keymaster", "cmnlib", "cmnlib32", "cmnlib64", "pmic", "apdp", "devcfg", "hosd",
    "keystore", "msadp", "mdtp", "mdtpsecapp", "dsp", "aop", "qupfw", "vbmeta", "dtbo",
    "imagefv", "ImageFv", "vm-bootsys", "shrm", "cpucp", "uefi", "aop_config",
    "uefisecapp", "featenabler", "vendor_boot", "recovery", "qweslicstore", "xbl_ramdump",
    "init_boot", "cpucp_dtb", "pvmfw", "spuservice", "soccp_debug", "soccp_dcd", "pdp",
    "pdp_cdb", "dcp", "secretkeeper", "soccp", "tz_ac_config", "tz_qti_config",
    "hyp_ac_config", "ipafw", "fsg", "vbmeta_system", "prov", "spss", "storsec", "logo",
    "mdm1m9kefs3", "nvdef", "oem", "storesec", "systeminfo", "hidden", "cda", "dto",
    "aes", "laf", "splash", "bootlocker", "boot", "system", "vendor", "odm", "modem",
    "bluetooth",
];

const ROOTFS_PARTITION_NAME: &str = "yupeilinux";
const MISC_SYSTEM_SPACE_OFFSET: u64 = 32 * 1024;
const VIRTUAL_AB_MAGIC: u32 = 0x56740ab0;

#[derive(Debug)]
struct CliError {
    code: i32,
    msg: String,
}

impl CliError {
    fn new(code: i32, msg: impl Into<String>) -> Self {
        Self { code, msg: msg.into() }
    }
    fn err(msg: impl Into<String>) -> Self {
        Self::new(EXIT_ERROR, msg)
    }
    fn usage(msg: impl Into<String>) -> Self {
        Self::new(EXIT_USAGE, msg)
    }
    fn permission(msg: impl Into<String>) -> Self {
        Self::new(EXIT_PERMISSION, msg)
    }
}

type CliResult<T> = Result<T, CliError>;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Slot {
    A,
    B,
}

impl Slot {
    fn suffix(self) -> &'static str {
        match self {
            Slot::A => "_a",
            Slot::B => "_b",
        }
    }
    fn char(self) -> char {
        match self {
            Slot::A => 'a',
            Slot::B => 'b',
        }
    }
    fn index(self) -> usize {
        match self {
            Slot::A => 0,
            Slot::B => 1,
        }
    }
    fn os_name(self) -> &'static str {
        match self {
            Slot::A => "Debian/YupeiLinux",
            Slot::B => "Android/HyperOS",
        }
    }
    fn ufs_boot_lun(self) -> u8 {
        // BOOT_LUN_A_ID=1, BOOT_LUN_B_ID=2 (Qualcomm UFS boot LUN).
        match self {
            Slot::A => 1,
            Slot::B => 2,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum OsKind {
    Debian,
    Android,
    Unknown,
}

impl OsKind {
    fn label(self) -> &'static str {
        match self {
            OsKind::Debian => "Debian/YupeiLinux",
            OsKind::Android => "Android/HyperOS",
            OsKind::Unknown => "desconocido",
        }
    }
    fn expected_slot(self) -> Option<Slot> {
        match self {
            OsKind::Debian => Some(Slot::A),
            OsKind::Android => Some(Slot::B),
            OsKind::Unknown => None,
        }
    }
}

fn le_u32(b: &[u8], off: usize) -> u32 {
    u32::from_le_bytes([b[off], b[off + 1], b[off + 2], b[off + 3]])
}
fn le_u64(b: &[u8], off: usize) -> u64 {
    u64::from_le_bytes([
        b[off], b[off + 1], b[off + 2], b[off + 3], b[off + 4], b[off + 5], b[off + 6],
        b[off + 7],
    ])
}
fn put_le_u32(b: &mut [u8], off: usize, v: u32) {
    b[off..off + 4].copy_from_slice(&v.to_le_bytes());
}

fn crc32(data: &[u8]) -> u32 {
    let mut crc: u32 = 0xffff_ffff;
    for &byte in data {
        crc ^= byte as u32;
        for _ in 0..8 {
            crc = if (crc & 1) != 0 { (crc >> 1) ^ 0xedb8_8320 } else { crc >> 1 };
        }
    }
    !crc
}

#[derive(Clone, Debug)]
struct GptHeader {
    header_size: u32,
    crc: u32,
    current_lba: u64,
    backup_lba: u64,
    first_usable: u64,
    last_usable: u64,
    disk_guid: [u8; 16],
    entries_lba: u64,
    num_entries: u32,
    entry_size: u32,
    entries_crc: u32,
}

impl GptHeader {
    fn parse(sector: &[u8], sector_size: usize) -> Result<Self, String> {
        if sector.len() < 92 || &sector[0..8] != b"EFI PART" {
            return Err("firma GPT ausente".into());
        }
        let header_size = le_u32(sector, 12);
        if header_size < 92 || header_size as usize > sector_size {
            return Err(format!("header_size GPT inválido: {}", header_size));
        }
        let num_entries = le_u32(sector, 80);
        let entry_size = le_u32(sector, 84);
        if num_entries == 0
            || num_entries > 4096
            || entry_size < 128
            || entry_size > 4096
            || !entry_size.is_power_of_two()
        {
            return Err(format!(
                "tabla GPT inválida: {} entradas de {} bytes",
                num_entries, entry_size
            ));
        }
        let mut disk_guid = [0u8; 16];
        disk_guid.copy_from_slice(&sector[56..72]);
        Ok(Self {
            header_size,
            crc: le_u32(sector, 16),
            current_lba: le_u64(sector, 24),
            backup_lba: le_u64(sector, 32),
            first_usable: le_u64(sector, 40),
            last_usable: le_u64(sector, 48),
            disk_guid,
            entries_lba: le_u64(sector, 72),
            num_entries,
            entry_size,
            entries_crc: le_u32(sector, 88),
        })
    }
    fn validate_crc(&self, sector: &[u8]) -> bool {
        let mut tmp = sector[..self.header_size as usize].to_vec();
        tmp[16..20].fill(0);
        crc32(&tmp) == self.crc
    }
    fn table_len(&self) -> Result<usize, String> {
        let len = self.num_entries as usize * self.entry_size as usize;
        if len > 4 * 1024 * 1024 {
            return Err("tabla GPT demasiado grande".into());
        }
        Ok(len)
    }
}

#[derive(Clone, Debug)]
struct GptDisk {
    sysname: String,
    path: String,
    sector_size: usize,
    p_hdr: GptHeader,
    s_hdr: GptHeader,
    p_header_raw: Vec<u8>,
    s_header_raw: Vec<u8>,
    p_table: Vec<u8>,
    s_table: Vec<u8>,
    secondary_issue: Option<String>,
}

fn block_path(sysname: &str) -> Option<String> {
    for base in ["/dev/block/", "/dev/"] {
        let p = format!("{base}{sysname}");
        if Path::new(&p).exists() {
            return Some(p);
        }
    }
    None
}

fn read_sector_size(sysname: &str) -> usize {
    fs::read_to_string(format!(
        "/sys/class/block/{sysname}/queue/logical_block_size"
    ))
    .ok()
    .and_then(|s| s.trim().parse::<usize>().ok())
    .filter(|v| *v >= 512 && v.is_power_of_two() && *v <= 8192)
    .unwrap_or(4096)
}

fn candidate_sysnames() -> Vec<String> {
    let mut names = Vec::new();
    if let Ok(rd) = fs::read_dir("/sys/class/block") {
        for ent in rd.flatten() {
            let name = ent.file_name().to_string_lossy().into_owned();
            if let Some(rest) = name.strip_prefix("sd") {
                if !rest.is_empty() && rest.chars().all(|c| c.is_ascii_lowercase()) {
                    names.push(name);
                }
            }
        }
    }
    names.sort();
    names
}

impl GptDisk {
    fn read(sysname: &str) -> Result<Self, String> {
        let path = block_path(sysname)
            .ok_or_else(|| format!("no existe nodo de bloque para {}", sysname))?;
        let sector_size = read_sector_size(sysname);
        let f = File::open(&path).map_err(|e| format!("abrir {}: {}", path, e))?;

        let mut p_header_raw = vec![0u8; sector_size];
        f.read_exact_at(&mut p_header_raw, sector_size as u64)
            .map_err(|e| format!("leer cabecera GPT primaria de {}: {}", path, e))?;
        if p_header_raw.len() < 8 || &p_header_raw[0..8] != b"EFI PART" {
            return Err("sin firma GPT primaria".into());
        }
        let p_hdr = GptHeader::parse(&p_header_raw, sector_size)?;
        if p_hdr.current_lba != 1 {
            return Err(format!("GPT primaria current_lba inesperado: {}", p_hdr.current_lba));
        }
        if !p_hdr.validate_crc(&p_header_raw) {
            return Err(format!("CRC de cabecera GPT primaria incorrecto en {}", sysname));
        }
        if p_hdr.backup_lba < 2 {
            return Err("backup_lba GPT inválido".into());
        }
        let table_len = p_hdr.table_len()?;
        let mut p_table = vec![0u8; table_len];
        f.read_exact_at(
            &mut p_table,
            p_hdr.entries_lba.checked_mul(sector_size as u64)
                .ok_or_else(|| "offset tabla GPT desbordado".to_string())?,
        )
        .map_err(|e| format!("leer tabla GPT primaria de {}: {}", path, e))?;
        if crc32(&p_table) != p_hdr.entries_crc {
            return Err(format!("CRC de tabla GPT primaria incorrecto en {}", sysname));
        }

        let s_hdr_off = p_hdr.backup_lba
            .checked_mul(sector_size as u64)
            .ok_or_else(|| "offset cabecera GPT secundaria desbordado".to_string())?;
        let mut s_header_raw = vec![0u8; sector_size];
        f.read_exact_at(&mut s_header_raw, s_hdr_off)
            .map_err(|e| format!("leer cabecera GPT secundaria de {}: {}", path, e))?;
        let s_hdr = GptHeader::parse(&s_header_raw, sector_size)?;
        if !s_hdr.validate_crc(&s_header_raw) {
            return Err(format!("CRC de cabecera GPT secundaria incorrecto en {}", sysname));
        }
        if s_hdr.current_lba != p_hdr.backup_lba
            || s_hdr.backup_lba != p_hdr.current_lba
            || s_hdr.disk_guid != p_hdr.disk_guid
        {
            return Err(format!("cabecera GPT secundaria incoherente en {}", sysname));
        }
        let s_table_len = s_hdr.table_len()?;
        if s_table_len != table_len {
            return Err("tamaño de tabla GPT primaria/secundaria distinto".into());
        }
        let mut s_table = vec![0u8; table_len];
        f.read_exact_at(
            &mut s_table,
            s_hdr.entries_lba.checked_mul(sector_size as u64)
                .ok_or_else(|| "offset tabla GPT secundaria desbordado".to_string())?,
        )
        .map_err(|e| format!("leer tabla GPT secundaria de {}: {}", path, e))?;
        let mut secondary_issue = None;
        if crc32(&s_table) != s_hdr.entries_crc {
            secondary_issue = Some("CRC de tabla GPT secundaria incorrecto".to_string());
        } else if p_table != s_table {
            secondary_issue = Some("tablas GPT primaria y secundaria difieren".to_string());
        }

        Ok(Self {
            sysname: sysname.to_string(),
            path,
            sector_size,
            p_hdr,
            s_hdr,
            p_header_raw,
            s_header_raw,
            p_table,
            s_table,
            secondary_issue,
        })
    }

    fn entry_size(&self) -> usize {
        self.p_hdr.entry_size as usize
    }
    fn num_entries(&self) -> usize {
        self.p_hdr.num_entries as usize
    }
    fn find(&self, name: &str) -> Option<usize> {
        find_entry(&self.p_table, self.entry_size(), self.num_entries(), name)
    }
    fn find_both(&self, name: &str) -> Option<usize> {
        // La GPT primaria es la fuente canónica. La secundaria puede quedar
        // desincronizada tras un arranque (el bootloader actualiza la primaria)
        // y se reconstruye al escribir.
        self.find(name)
    }
    fn first_lba(&self, idx: usize) -> u64 {
        le_u64(&self.p_table, idx * self.entry_size() + 32)
    }
    fn last_lba(&self, idx: usize) -> u64 {
        le_u64(&self.p_table, idx * self.entry_size() + 40)
    }
    fn entry_type(&self, idx: usize) -> [u8; 16] {
        let es = self.entry_size();
        let mut g = [0u8; 16];
        g.copy_from_slice(&self.p_table[idx * es..idx * es + 16]);
        g
    }
    fn entry_attr(&self, idx: usize) -> u8 {
        entry_attr_from(&self.p_table, idx, self.entry_size())
    }

    fn modify_entry_type_and_attr(&mut self, idx: usize, guid: &[u8; 16], attr: u8) {
        let es = self.entry_size();
        let off = idx * es;
        self.p_table[off..off + 16].copy_from_slice(guid);
        self.p_table[off + AB_FLAG_OFFSET] = attr;
        self.s_table[off..off + 16].copy_from_slice(guid);
        self.s_table[off + AB_FLAG_OFFSET] = attr;
    }

    fn recompute_crc(&mut self) -> Result<(), String> {
        let table_len = self.p_hdr.table_len()?;
        if self.p_table.len() != table_len || self.s_table.len() != table_len {
            return Err("longitud de tabla GPT inconsistente".into());
        }
        let entries_crc = crc32(&self.p_table);
        put_le_u32(&mut self.p_header_raw, 88, entries_crc);
        put_le_u32(&mut self.s_header_raw, 88, entries_crc);
        self.p_hdr.entries_crc = entries_crc;
        self.s_hdr.entries_crc = entries_crc;
        let hs = self.p_hdr.header_size as usize;
        if hs < 92 || hs > self.p_header_raw.len() {
            return Err("header_size GPT primario inválido al recalcular CRC".into());
        }
        self.p_header_raw[16..20].fill(0);
        let pc = crc32(&self.p_header_raw[..hs]);
        put_le_u32(&mut self.p_header_raw, 16, pc);
        self.p_hdr.crc = pc;
        let ss = self.s_hdr.header_size as usize;
        if ss < 92 || ss > self.s_header_raw.len() {
            return Err("header_size GPT secundario inválido al recalcular CRC".into());
        }
        self.s_header_raw[16..20].fill(0);
        let sc = crc32(&self.s_header_raw[..ss]);
        put_le_u32(&mut self.s_header_raw, 16, sc);
        self.s_hdr.crc = sc;
        Ok(())
    }

    fn commit(&self) -> Result<(), String> {
        let f = OpenOptions::new()
            .read(true)
            .write(true)
            .open(&self.path)
            .map_err(|e| format!("abrir {} en escritura: {}", self.path, e))?;
        let ss = self.sector_size as u64;
        // Primero la copia secundaria, luego la primaria. Cada tabla se escribe
        // antes que su cabecera; sync_all separa ambos GPT.
        let s_table_off = self
            .s_hdr
            .entries_lba
            .checked_mul(ss)
            .ok_or_else(|| "offset tabla secundaria desbordado".to_string())?;
        f.write_all_at(&self.s_table, s_table_off)
            .map_err(|e| format!("escribir tabla GPT secundaria en {}: {}", self.path, e))?;
        let s_hdr_off = self
            .s_hdr
            .current_lba
            .checked_mul(ss)
            .ok_or_else(|| "offset cabecera secundaria desbordado".to_string())?;
        f.write_all_at(&self.s_header_raw, s_hdr_off)
            .map_err(|e| format!("escribir cabecera GPT secundaria en {}: {}", self.path, e))?;
        f.sync_all()
            .map_err(|e| format!("fsync secundario en {}: {}", self.path, e))?;

        let p_table_off = self
            .p_hdr
            .entries_lba
            .checked_mul(ss)
            .ok_or_else(|| "offset tabla primaria desbordado".to_string())?;
        f.write_all_at(&self.p_table, p_table_off)
            .map_err(|e| format!("escribir tabla GPT primaria en {}: {}", self.path, e))?;
        let p_hdr_off = self
            .p_hdr
            .current_lba
            .checked_mul(ss)
            .ok_or_else(|| "offset cabecera primaria desbordado".to_string())?;
        f.write_all_at(&self.p_header_raw, p_hdr_off)
            .map_err(|e| format!("escribir cabecera GPT primaria en {}: {}", self.path, e))?;
        f.sync_all()
            .map_err(|e| format!("fsync primario en {}: {}", self.path, e))?;
        Ok(())
    }
}

fn entry_name_from(table: &[u8], idx: usize, entry_size: usize) -> String {
    let off = idx * entry_size;
    if off + 128 > table.len() {
        return String::new();
    }
    let mut units = Vec::with_capacity(36);
    for i in 0..36 {
        let u = u16::from_le_bytes([table[off + 56 + i * 2], table[off + 56 + i * 2 + 1]]);
        if u == 0 {
            break;
        }
        units.push(u);
    }
    String::from_utf16_lossy(&units)
}

fn find_entry(table: &[u8], entry_size: usize, num_entries: usize, name: &str) -> Option<usize> {
    (0..num_entries).find(|&i| entry_name_from(table, i, entry_size) == name)
}

fn entry_type_from(table: &[u8], idx: usize, entry_size: usize) -> [u8; 16] {
    let off = idx * entry_size;
    let mut g = [0u8; 16];
    g.copy_from_slice(&table[off..off + 16]);
    g
}

fn entry_attr_from(table: &[u8], idx: usize, entry_size: usize) -> u8 {
    table[idx * entry_size + AB_FLAG_OFFSET]
}

fn scan_disks() -> Result<(Vec<GptDisk>, Vec<String>), CliError> {
    let mut disks = Vec::new();
    let mut errors = Vec::new();
    for name in candidate_sysnames() {
        match GptDisk::read(&name) {
            Ok(d) => {
                if let Some(issue) = &d.secondary_issue {
                    errors.push(format!("{}: {} (se reparará al escribir)", name, issue));
                }
                disks.push(d);
            }
            Err(e) => {
                if e != "sin firma GPT primaria" {
                    errors.push(format!("{}: {}", name, e));
                }
            }
        }
    }
    if disks.is_empty() {
        return Err(CliError::err("no se encontró ningún disco con GPT válido en /dev/sd*"));
    }
    Ok((disks, errors))
}

#[derive(Clone, Copy, Debug)]
struct Pair {
    disk: usize,
    idx_a: usize,
    idx_b: usize,
}

fn ab_pairs(disks: &[GptDisk]) -> Vec<Pair> {
    let mut out = Vec::new();
    for (di, d) in disks.iter().enumerate() {
        for prefix in AB_PTN_LIST {
            let na = format!("{prefix}_a");
            let nb = format!("{prefix}_b");
            if let (Some(ia), Some(ib)) = (d.find_both(&na), d.find_both(&nb)) {
                out.push(Pair { disk: di, idx_a: ia, idx_b: ib });
            }
        }
    }
    out
}

fn active_slot(disks: &[GptDisk]) -> Result<(Slot, usize), String> {
    let pairs = ab_pairs(disks);
    if pairs.is_empty() {
        return Err("no se encontraron parejas A/B de Qualcomm en la GPT".into());
    }
    let mut a = 0usize;
    let mut b = 0usize;
    for p in &pairs {
        let d = &disks[p.disk];
        let aa = d.entry_attr(p.idx_a) & AB_PARTITION_ATTR_SLOT_ACTIVE != 0;
        let ba = d.entry_attr(p.idx_b) & AB_PARTITION_ATTR_SLOT_ACTIVE != 0;
        if aa == ba {
            let na = entry_name_from(&d.p_table, p.idx_a, d.entry_size());
            let nb = entry_name_from(&d.p_table, p.idx_b, d.entry_size());
            return Err(format!(
                "estado A/B inconsistente en {} ({}, {}): activo_a={} activo_b={}",
                d.sysname, na, nb, aa, ba
            ));
        }
        if aa {
            a += 1;
        } else {
            b += 1;
        }
    }
    if a > 0 && b > 0 {
        return Err(format!(
            "parejas A/B divididas entre slot A ({}) y slot B ({})",
            a, b
        ));
    }
    Ok((if a > 0 { Slot::A } else { Slot::B }, pairs.len()))
}

#[derive(Debug)]
struct SelectionPlan {
    from: Slot,
    to: Slot,
    pairs: usize,
    gvmq_bcb: bool,
    noop: bool,
}

fn mutate_set_active(disks: &mut [GptDisk], target: Slot) -> Result<usize, String> {
    let pairs = ab_pairs(disks);
    if pairs.is_empty() {
        return Err("no hay parejas A/B que actualizar".into());
    }
    for p in &pairs {
        let d = &mut disks[p.disk];
        let a_active = d.entry_attr(p.idx_a) & AB_PARTITION_ATTR_SLOT_ACTIVE != 0;
        let b_active = d.entry_attr(p.idx_b) & AB_PARTITION_ATTR_SLOT_ACTIVE != 0;
        if a_active == b_active {
            return Err("estado A/B inconsistente durante la planificación".into());
        }
        let (active_idx, inactive_idx) = if a_active {
            (p.idx_a, p.idx_b)
        } else {
            (p.idx_b, p.idx_a)
        };
        let active_guid = d.entry_type(active_idx);
        let inactive_guid = d.entry_type(inactive_idx);
        let (target_idx, other_idx) = match target {
            Slot::A => (p.idx_a, p.idx_b),
            Slot::B => (p.idx_b, p.idx_a),
        };
        let other_attr = d.entry_attr(other_idx) & !AB_PARTITION_ATTR_SLOT_ACTIVE;
        d.modify_entry_type_and_attr(target_idx, &active_guid, AB_SLOT_ACTIVE_VAL);
        d.modify_entry_type_and_attr(other_idx, &inactive_guid, other_attr);
    }
    // Recalcular CRC en discos tocados y, además, resincronizar la copia
    // secundaria desde la primaria si el bootloader la dejó desfasada.
    let mut touched = vec![false; disks.len()];
    for p in &pairs {
        touched[p.disk] = true;
    }
    for (di, d) in disks.iter_mut().enumerate() {
        if touched[di] || d.secondary_issue.is_some() {
            d.s_table = d.p_table.clone();
            d.recompute_crc()?;
            d.secondary_issue = None;
        }
    }
    Ok(pairs.len())
}

fn restore_disks(original: &[GptDisk], changed: &[usize]) -> Result<(), String> {
    let mut first_err: Option<String> = None;
    for &di in changed {
        if let Err(e) = original[di].commit() {
            if first_err.is_none() {
                first_err = Some(e);
            }
        }
    }
    if let Some(e) = first_err {
        Err(format!("fallo al restaurar GPT: {}", e))
    } else {
        Ok(())
    }
}

fn gvmq_enabled() -> bool {
    // mGvmqPlatform = (ro.vendor.bootctrl.enable == "true") en el HAL Qualcomm.
    let files = [
        "/vendor/build.prop",
        "/vendor/odm/etc/build.prop",
        "/odm/etc/build.prop",
        "/system/vendor/build.prop",
        "/product/etc/build.prop",
        "/prop.default",
    ];
    for f in files {
        if let Ok(s) = fs::read_to_string(f) {
            for line in s.lines() {
                let line = line.trim();
                if let Some(rest) = line.strip_prefix("ro.vendor.bootctrl.enable=") {
                    return rest.trim() == "true";
                }
            }
        }
    }
    false
}

fn find_partition<'a>(disks: &'a [GptDisk], name: &str) -> Option<(&'a GptDisk, usize)> {
    for d in disks {
        if let Some(i) = d.find_both(name) {
            return Some((d, i));
        }
    }
    None
}

fn read_partition_bytes(
    disks: &[GptDisk],
    name: &str,
    offset: u64,
    len: usize,
) -> Result<Vec<u8>, String> {
    let (d, idx) = find_partition(disks, name)
        .ok_or_else(|| format!("partición {} no encontrada en GPT", name))?;
    let f = File::open(&d.path).map_err(|e| format!("abrir {}: {}", d.path, e))?;
    let base = d
        .first_lba(idx)
        .checked_mul(d.sector_size as u64)
        .ok_or_else(|| "offset de partición desbordado".to_string())?;
    let mut buf = vec![0u8; len];
    f.read_exact_at(&mut buf, base + offset)
        .map_err(|e| format!("leer {} de {}: {}", name, d.path, e))?;
    Ok(buf)
}

fn write_misc_bcb(disks: &[GptDisk], buf: &[u8]) -> Result<(), String> {
    let (d, idx) = find_partition(disks, "misc")
        .ok_or_else(|| "partición misc no encontrada en GPT".to_string())?;
    let base = d
        .first_lba(idx)
        .checked_mul(d.sector_size as u64)
        .ok_or_else(|| "offset misc desbordado".to_string())?;
    let f = OpenOptions::new()
        .read(true)
        .write(true)
        .open(&d.path)
        .map_err(|e| format!("abrir {} en escritura: {}", d.path, e))?;
    f.write_all_at(buf, base)
        .map_err(|e| format!("escribir BCB en misc: {}", e))?;
    f.sync_all().map_err(|e| format!("fsync misc: {}", e))?;
    Ok(())
}

fn gvmq_write_for_switch(disks: &[GptDisk], from: Slot, to: Slot) -> Result<Vec<u8>, String> {
    let old = read_partition_bytes(disks, "misc", 0, 2048)?;
    let mut boot = vec![0u8; 2048];
    // bootloader_message.reserved comienza en offset 864.
    boot[864] = from.char() as u8;
    boot[865] = to.char() as u8;
    boot[866] = 0;
    write_misc_bcb(disks, &boot)?;
    Ok(old)
}

fn gvmq_restore_bcb(disks: &[GptDisk], old: &[u8]) -> Result<(), String> {
    write_misc_bcb(disks, old)
}

// ---------------- UFS BSG / boot LUN ----------------

#[repr(C)]
#[derive(Default, Clone, Copy)]
struct SgIoV4 {
    guard: i32,
    protocol: u32,
    subprotocol: u32,
    request_len: u32,
    request: u64,
    request_tag: u64,
    request_attr: u32,
    request_priority: u32,
    request_extra: u32,
    max_response_len: u32,
    response: u64,
    dout_iovec_count: u32,
    dout_xfer_len: u32,
    din_iovec_count: u32,
    din_xfer_len: u32,
    dout_xferp: u64,
    din_xferp: u64,
    timeout: u32,
    flags: u32,
    usr_ptr: u64,
    spare_in: u32,
    driver_status: u32,
    transport_status: u32,
    device_status: u32,
    retry_delay: u32,
    info: u32,
    duration: u32,
    response_len: u32,
    din_resid: i32,
    dout_resid: i32,
    generated_tag: u64,
    spare_out: u32,
    padding: u32,
}

extern "C" {
    fn ioctl(fd: i32, request: u64, ...) -> i32;
    fn geteuid() -> u32;
    fn sync();
}

fn find_ufs_bsg() -> Option<String> {
    let candidates = [
        "/dev/ufs-bsg",
        "/dev/ufs-bsg0",
        "/dev/bsg/ufs-bsg",
        "/dev/bsg/ufs-bsg0",
    ];
    for p in candidates {
        if Path::new(p).exists() {
            return Some(p.to_string());
        }
    }
    for dir in ["/dev", "/dev/bsg"] {
        if let Ok(rd) = fs::read_dir(dir) {
            let mut names: Vec<String> = rd
                .flatten()
                .map(|e| e.file_name().to_string_lossy().into_owned())
                .filter(|n| n.contains("ufs-bsg"))
                .collect();
            names.sort();
            if let Some(n) = names.into_iter().next() {
                return Some(format!("{dir}/{n}"));
            }
        }
    }
    None
}

fn ufs_query_attr(value: u32, write: bool) -> Result<u32, String> {
    let path = find_ufs_bsg().ok_or_else(|| "dispositivo UFS BSG no encontrado".to_string())?;
    let f = OpenOptions::new()
        .read(true)
        .write(write)
        .open(&path)
        .map_err(|e| format!("abrir {}: {}", path, e))?;
    let func: u8 = if write { 0x81 } else { 0x01 };
    let opcode: u8 = if write { 0x04 } else { 0x03 };
    let mut req = [0u8; 36];
    req[0..4].copy_from_slice(&0x16u32.to_ne_bytes()); // msgcode UPIU query
    req[4] = 0x16; // transaction code QUERY REQ
    req[9] = func; // query function (estándar read/write)
    req[16] = opcode;
    req[17] = 0x00; // QUERY_ATTR_IDN_BOOT_LU_EN
    req[24..28].copy_from_slice(&value.to_be_bytes());
    let mut rsp = [0u8; 40];
    let mut sg = SgIoV4::default();
    sg.guard = 'Q' as i32;
    sg.protocol = 0; // BSG_PROTOCOL_SCSI
    sg.subprotocol = 2; // BSG_SUB_PROTOCOL_SCSI_TRANSPORT
    sg.request_len = req.len() as u32;
    sg.request = req.as_ptr() as u64;
    sg.response = rsp.as_mut_ptr() as u64;
    sg.max_response_len = rsp.len() as u32;
    sg.timeout = 15000;
    let rc = unsafe { ioctl(f.as_raw_fd(), 0x2285, &mut sg as *mut SgIoV4) };
    if rc != 0 {
        return Err(format!(
            "ioctl SG_IO UFS falló en {}: {}",
            path,
            io::Error::last_os_error()
        ));
    }
    let result = i32::from_ne_bytes([rsp[0], rsp[1], rsp[2], rsp[3]]);
    if sg.info != 0 || result != 0 || sg.device_status != 0 || sg.transport_status != 0 || sg.driver_status != 0 {
        return Err(format!(
            "respuesta UFS BSG con error: info={} result={} device={} transport={} driver={}",
            sg.info, result, sg.device_status, sg.transport_status, sg.driver_status
        ));
    }
    if write {
        Ok(0)
    } else {
        Ok(u32::from_be_bytes([rsp[28], rsp[29], rsp[30], rsp[31]]))
    }
}

fn set_ufs_boot_lun(slot: Slot) -> Result<(), String> {
    ufs_query_attr(slot.ufs_boot_lun() as u32, true).map(|_| ())
}

fn query_ufs_boot_lun() -> Result<u8, String> {
    ufs_query_attr(0, false).map(|v| v as u8)
}

// ---------------- utilidades de sistema ----------------

#[cfg(target_arch = "aarch64")]
fn reboot_system() -> Result<(), String> {
    unsafe { sync() };
    let ret: isize;
    unsafe {
        core::arch::asm!(
            "svc #0",
            in("x8") 142usize,          // __NR_reboot
            in("x0") 0xfee1deadusize,   // LINUX_REBOOT_MAGIC1
            in("x1") 672274793usize,    // LINUX_REBOOT_MAGIC2 (0x28121969)
            in("x2") 0x01234567usize,   // LINUX_REBOOT_CMD_RESTART
            in("x3") 0usize,
            lateout("x0") ret,
            options(nostack)
        );
    }
    if ret != 0 {
        return Err(format!("reboot(2) falló: errno {}", -ret));
    }
    Ok(())
}

#[cfg(not(target_arch = "aarch64"))]
fn reboot_system() -> Result<(), String> {
    Err("reboot solo implementado para aarch64".into())
}

fn detect_os() -> OsKind {
    if Path::new("/etc/debian_version").exists() {
        OsKind::Debian
    } else if Path::new("/system/build.prop").exists() || Path::new("/system/bin/app_process64").exists() {
        OsKind::Android
    } else {
        OsKind::Unknown
    }
}

fn parse_slot_from_text(text: &str) -> Option<Slot> {
    for line in text.lines() {
        if let Some(pos) = line.find("slot_suffix") {
            let tail = &line[pos..];
            for tok in tail.split(|c: char| {
                c.is_whitespace() || c == '=' || c == '"' || c == '\'' || c == ':' || c == ','
            }) {
                match tok {
                    "a" | "_a" => return Some(Slot::A),
                    "b" | "_b" => return Some(Slot::B),
                    _ => {}
                }
            }
        }
    }
    None
}

fn detect_kernel_boot_slot() -> Option<Slot> {
    for p in ["/proc/cmdline", "/proc/bootconfig"] {
        if let Ok(s) = fs::read_to_string(p) {
            if let Some(slot) = parse_slot_from_text(&s) {
                return Some(slot);
            }
        }
    }
    for p in [
        "/proc/device-tree/firmware/android/slot-suffix",
        "/proc/device-tree/chosen/androidboot,slot-suffix",
    ] {
        if let Ok(b) = fs::read(p) {
            let s = String::from_utf8_lossy(&b);
            if let Some(slot) = parse_slot_from_text(&s) {
                return Some(slot);
            }
        }
    }
    None
}

#[derive(Debug)]
struct MiscInfo {
    command: String,
    reserved0: u8,
    reserved1: u8,
    reserved2: u8,
    virtual_ab_present: bool,
    virtual_ab_version: u8,
    merge_status: u8,
    source_slot: u8,
}

fn read_misc_info(disks: &[GptDisk]) -> Result<MiscInfo, String> {
    let head = read_partition_bytes(disks, "misc", 0, 2048)?;
    let sys = read_partition_bytes(disks, "misc", MISC_SYSTEM_SPACE_OFFSET, 64)?;
    let command_bytes = &head[0..32];
    let end = command_bytes.iter().position(|&b| b == 0).unwrap_or(32);
    let command = String::from_utf8_lossy(&command_bytes[..end]).trim().to_string();
    let magic = le_u32(&sys, 1);
    let virtual_ab_present = sys[0] == 2 && magic == VIRTUAL_AB_MAGIC;
    Ok(MiscInfo {
        command,
        reserved0: head[864],
        reserved1: head[865],
        reserved2: head[866],
        virtual_ab_present,
        virtual_ab_version: sys[0],
        // struct misc_virtual_ab_message empaquetado: version(1) magic(4)
        // merge_status(1) source_slot(1)
        merge_status: sys[5],
        source_slot: sys[6],
    })
}

fn merge_status_label(v: u8) -> &'static str {
    match v {
        0 => "NONE",
        1 => "UNKNOWN",
        2 => "MERGING",
        3 => "CANCELLED",
        _ => "DESCONOCIDO",
    }
}

fn boot_image_kind(disks: &[GptDisk], part: &str) -> Result<String, String> {
    let (d, idx) = find_partition(disks, part)
        .ok_or_else(|| format!("partición {} no encontrada", part))?;
    let f = File::open(&d.path).map_err(|e| format!("abrir {}: {}", d.path, e))?;
    let off = d
        .first_lba(idx)
        .checked_mul(d.sector_size as u64)
        .ok_or_else(|| "offset boot desbordado".to_string())?;
    let mut hdr = vec![0u8; 4096];
    f.read_exact_at(&mut hdr, off)
        .map_err(|e| format!("leer cabecera {}: {}", part, e))?;
    if &hdr[0..8] != b"ANDROID!" {
        return Ok("desconocida/sin cabecera Android".into());
    }
    let version = le_u32(&hdr, 40);
    let cmd_end = hdr[64..576].iter().position(|&b| b == 0).unwrap_or(512);
    let cmdline = String::from_utf8_lossy(&hdr[64..64 + cmd_end]);
    if cmdline.contains("deb-init")
        || cmdline.contains("yupei")
        || cmdline.contains("6bc33c29-f46b-4907-a02c-b2f598331a4a")
    {
        Ok(format!("Debian/YupeiLinux (boot v{}, cmdline YupeiLinux)", version))
    } else {
        Ok(format!("Android (boot v{})", version))
    }
}

fn rootfs_summary(disks: &[GptDisk]) -> Option<(String, u64, u64)> {
    let (d, idx) = find_partition(disks, ROOTFS_PARTITION_NAME)?;
    let first = d.first_lba(idx);
    let last = d.last_lba(idx);
    let sectors = last.saturating_sub(first) + 1;
    let bytes = sectors.saturating_mul(d.sector_size as u64);
    Some((d.sysname.clone(), first, bytes))
}

fn ensure_root() -> Result<(), CliError> {
    if unsafe { geteuid() } != 0 {
        Err(CliError::permission(
            "esta operación requiere root (GPT/UFS); usa sudo o Magisk su",
        ))
    } else {
        Ok(())
    }
}

fn validate_ready_for_switch(disks: &[GptDisk], allow_pending_merge: bool) -> Result<MiscInfo, String> {
    let misc = read_misc_info(disks)?;
    if !allow_pending_merge && (misc.merge_status == 1 || misc.merge_status == 2) {
        return Err(format!(
            "Virtual A/B merge_status={} ({}): actualización OTA en curso o estado desconocido; no se cambia de slot",
            misc.merge_status,
            merge_status_label(misc.merge_status)
        ));
    }
    Ok(misc)
}

fn cmd_status() -> CliResult<()> {
    let (disks, scan_errors) = scan_disks()?;
    let os = detect_os();
    let (slot, pairs) = active_slot(&disks).map_err(CliError::err)?;
    let kernel_slot = detect_kernel_boot_slot();
    let misc = read_misc_info(&disks).map_err(CliError::err)?;
    let ufs = query_ufs_boot_lun();

    println!("yupei-boot {}", VERSION);
    println!("SO en ejecución: {}", os.label());
    println!("Slot activo (GPT): {} ({})", slot.char(), slot.os_name());
    if let Some(ks) = kernel_slot {
        println!("Slot de arranque del kernel: {}", ks.char());
    } else {
        println!("Slot de arranque del kernel: no detectado en cmdline/bootconfig/DT");
    }
    println!("Parejas A/B Qualcomm: {} (sincronizadas)", pairs);
    println!(
        "LUN de arranque UFS: {}",
        match ufs {
            Ok(v) => format!("{} ({}; lectura vía BSG)", v, if v == 1 { "A" } else if v == 2 { "B" } else { "?" }),
            Err(e) => format!("no consultable ({})", e),
        }
    );
    match rootfs_summary(&disks) {
        Some((dev, first, bytes)) => println!(
            "Partición raíz Debian ({}): {} LBA {}, {:.2} GiB",
            ROOTFS_PARTITION_NAME,
            dev,
            first,
            bytes as f64 / 1024f64 / 1024f64 / 1024f64
        ),
        None => println!("Partición raíz Debian ({}): NO encontrada", ROOTFS_PARTITION_NAME),
    }
    match boot_image_kind(&disks, "boot_a") {
        Ok(v) => println!("boot_a: {}", v),
        Err(e) => println!("boot_a: no legible ({})", e),
    }
    match boot_image_kind(&disks, "boot_b") {
        Ok(v) => println!("boot_b: {}", v),
        Err(e) => println!("boot_b: no legible ({})", e),
    }
    if misc.virtual_ab_present {
        println!(
            "Virtual A/B: merge_status={} ({}), source_slot={}",
            misc.merge_status,
            merge_status_label(misc.merge_status),
            if misc.source_slot == 0 { "a" } else { "b" }
        );
    } else {
        println!("Virtual A/B: mensaje no inicializado o mágico ausente");
    }
    if misc.command.is_empty() {
        println!("BCB (misc): sin comando pendiente");
    } else {
        println!("BCB (misc): comando pendiente '{}'", misc.command);
    }
    if !scan_errors.is_empty() {
        for e in scan_errors {
            println!("Aviso GPT: {}", e);
        }
    }
    Ok(())
}

fn cmd_doctor() -> CliResult<()> {
    let (disks, scan_errors) = match scan_disks() {
        Ok(v) => v,
        Err(e) => {
            println!("[ERROR] {}", e.msg);
            return Ok(());
        }
    };
    let mut warnings = 0usize;
    let mut errors = 0usize;
    println!("yupei-boot {} — doctor (solo lectura)", VERSION);
    for e in &scan_errors {
        println!("[AVISO] GPT: {}", e);
        warnings += 1;
    }
    let os = detect_os();
    let active = active_slot(&disks);
    match &active {
        Ok((slot, pairs)) => {
            println!("[OK] GPT A/B coherente: slot activo {} ({}), {} parejas", slot.char(), slot.os_name(), pairs);
        }
        Err(e) => {
            println!("[ERROR] GPT A/B: {}", e);
            errors += 1;
        }
    }
    let kernel_slot = detect_kernel_boot_slot();
    if let Some(ks) = kernel_slot {
        println!("[INFO] kernel boot slot: {}", ks.char());
        if let Ok((slot, _)) = &active {
            if *slot != ks {
                println!("[AVISO] El slot activo GPT ({}) no coincide con el slot de arranque del kernel ({})", slot.char(), ks.char());
                warnings += 1;
            }
        }
    } else {
        println!("[INFO] kernel boot slot no expuesto en cmdline/bootconfig/DT");
    }
    if os == OsKind::Debian {
        if let Ok((slot, _)) = &active {
            if *slot == Slot::B {
                println!("[AVISO] Debian está arrancado temporalmente (probablemente fastboot boot) mientras GPT sigue activo en B/Android");
                warnings += 1;
            }
        }
    }
    // Comprobar provisión del slot A para Debian
    match boot_image_kind(&disks, "boot_a") {
        Ok(kind) => {
            println!("[INFO] boot_a: {}", kind);
            if !kind.contains("Debian/YupeiLinux") {
                println!("[AVISO] slot A aún no aprovisionado con el kernel de Debian (requiere aprobación para flashear boot_a)");
                warnings += 1;
            } else {
                println!("[OK] boot_a contiene kernel YupeiLinux");
            }
        }
        Err(e) => {
            println!("[ERROR] boot_a: {}", e);
            errors += 1;
        }
    }
    match boot_image_kind(&disks, "boot_b") {
        Ok(kind) => println!("[INFO] boot_b: {}", kind),
        Err(e) => {
            println!("[ERROR] boot_b: {}", e);
            errors += 1;
        }
    }
    for p in ["vendor_boot_a", "vendor_boot_b", "init_boot_a", "init_boot_b", "dtbo_a", "dtbo_b", "vbmeta_a", "vbmeta_b", "recovery_a", "recovery_b"] {
        if find_partition(&disks, p).is_none() {
            println!("[ERROR] falta partición {}", p);
            errors += 1;
        }
    }
    match rootfs_summary(&disks) {
        Some((dev, first, bytes)) => {
            println!("[OK] raíz Debian {} en {} LBA {}, {:.2} GiB", ROOTFS_PARTITION_NAME, dev, first, bytes as f64 / 1073741824.0);
            if bytes < 20 * 1024 * 1024 * 1024u64 {
                println!("[AVISO] partición raíz Debian inusualmente pequeña");
                warnings += 1;
            }
        }
        None => {
            println!("[ERROR] no existe partición raíz Debian {}", ROOTFS_PARTITION_NAME);
            errors += 1;
        }
    }
    match read_misc_info(&disks) {
        Ok(misc) => {
            if misc.virtual_ab_present {
                println!("[INFO] Virtual A/B: version={}, merge_status={} ({}), source_slot={}", misc.virtual_ab_version, misc.merge_status, merge_status_label(misc.merge_status), if misc.source_slot == 0 { "a" } else { "b" });
                if misc.merge_status == 1 || misc.merge_status == 2 {
                    println!("[ERROR] hay snapshot/merge OTA pendiente; no se debe cambiar de slot");
                    errors += 1;
                } else {
                    println!("[OK] sin merge Virtual A/B pendiente");
                }
            } else {
                println!("[AVISO] mensaje Virtual A/B no reconocido en misc+32KiB");
                warnings += 1;
            }
            if misc.command.is_empty() {
                println!("[OK] BCB de misc sin comando pendiente");
            } else {
                println!("[AVISO] BCB de misc contiene comando pendiente '{}'", misc.command);
                warnings += 1;
            }
            println!("[INFO] misc.reserved[0..2]={:#04x},{:#04x},{:#04x}", misc.reserved0, misc.reserved1, misc.reserved2);
        }
        Err(e) => {
            println!("[AVISO] no se pudo leer misc: {}", e);
            warnings += 1;
        }
    }
    match query_ufs_boot_lun() {
        Ok(lun) => {
            println!("[INFO] UFS boot LUN actual (lectura BSG): {}", lun);
            if let Ok((slot, _)) = &active {
                if lun != slot.ufs_boot_lun() {
                    println!("[AVISO] UFS boot LUN ({}) no coincide con el slot activo GPT ({})", lun, slot.char());
                    warnings += 1;
                } else {
                    println!("[OK] UFS boot LUN coincide con slot activo");
                }
            }
        }
        Err(e) => {
            println!("[AVISO] no se pudo consultar UFS boot LUN: {}", e);
            warnings += 1;
        }
    }
    println!("[INFO] ro.vendor.bootctrl.enable (GVMQ/BCB): {}", gvmq_enabled());
    println!("[INFO] uid efectivo actual: {}", unsafe { geteuid() });
    println!("Resumen doctor: {} error(es), {} aviso(s)", errors, warnings);
    if errors > 0 {
        Err(CliError::new(1, "doctor detectó errores"))
    } else {
        Ok(())
    }
}

fn do_set_active(disks: &[GptDisk], target: Slot, dry_run: bool) -> Result<SelectionPlan, CliError> {
    let (current, pairs_total) = active_slot(disks).map_err(CliError::err)?;
    if current == target {
        return Ok(SelectionPlan { from: current, to: target, pairs: pairs_total, gvmq_bcb: false, noop: true });
    }
    validate_ready_for_switch(disks, false).map_err(CliError::err)?;
    let mut work = disks.to_vec();
    let pairs_changed = mutate_set_active(&mut work, target).map_err(CliError::err)?;
    let gvmq = gvmq_enabled();
    let plan = SelectionPlan { from: current, to: target, pairs: pairs_changed, gvmq_bcb: gvmq, noop: false };
    if dry_run {
        return Ok(plan);
    }
    ensure_root()?;
    let original = disks.to_vec();
    let touched: Vec<usize> = (0..work.len()).filter(|&i| work[i].p_table != original[i].p_table).collect();
    for &di in &touched {
        if let Err(e) = work[di].commit() {
            let restore = restore_disks(&original, &touched);
            return Err(CliError::err(format!(
                "fallo escribiendo GPT en {}: {}{}",
                work[di].sysname,
                e,
                restore.err().map(|r| format!("; además {}", r)).unwrap_or_default()
            )));
        }
    }
    let old_bcb = if gvmq {
        match gvmq_write_for_switch(disks, current, target) {
            Ok(old) => Some(old),
            Err(e) => {
                let _ = restore_disks(&original, &touched);
                return Err(CliError::err(format!("fallo escribiendo BCB GVMQ: {}", e)));
            }
        }
    } else {
        None
    };
    if let Err(e) = set_ufs_boot_lun(target) {
        let mut msg = format!("fallo cambiando UFS boot LUN: {}", e);
        if let Some(old) = &old_bcb {
            if let Err(re) = gvmq_restore_bcb(disks, old) {
                msg.push_str(&format!("; fallo restaurando BCB: {}", re));
            }
        }
        if let Err(re) = restore_disks(&original, &touched) {
            msg.push_str(&format!("; fallo restaurando GPT: {}", re));
        }
        return Err(CliError::err(msg));
    }
    Ok(plan)
}

fn do_mark_successful(disks: &[GptDisk], dry_run: bool) -> CliResult<()> {
    let os = detect_os();
    let (slot, _) = active_slot(disks).map_err(CliError::err)?;
    if let Some(exp) = os.expected_slot() {
        if slot != exp {
            println!(
                "yupei-boot: no-op; slot activo {} no corresponde al SO en ejecución {}",
                slot.char(),
                os.label()
            );
            return Ok(());
        }
    } else {
        println!("yupei-boot: no-op; SO no reconocido");
        return Ok(());
    }
    if !dry_run {
        ensure_root()?;
    }
    let mut work = disks.to_vec();
    let mut pairs_marked = 0usize;
    let mut repaired_secondary = 0usize;
    let mut modified = vec![false; work.len()];
    for p in ab_pairs(&work) {
        let d = &mut work[p.disk];
        let idx = match slot {
            Slot::A => p.idx_a,
            Slot::B => p.idx_b,
        };
        let old = d.entry_attr(idx);
        if old & AB_PARTITION_ATTR_BOOT_SUCCESSFUL == 0 {
            let new = old | AB_PARTITION_ATTR_BOOT_SUCCESSFUL;
            let es = d.entry_size();
            let off = idx * es + AB_FLAG_OFFSET;
            d.p_table[off] = new;
            pairs_marked += 1;
            modified[p.disk] = true;
        }
    }
    for (di, d) in work.iter_mut().enumerate() {
        if d.secondary_issue.is_some() {
            repaired_secondary += 1;
            modified[di] = true;
        }
        if modified[di] {
            // La primaria es la fuente canónica; se replica completa en secundaria.
            d.s_table = d.p_table.clone();
            d.recompute_crc().map_err(CliError::err)?;
            d.secondary_issue = None;
        }
    }
    let changed = pairs_marked > 0 || repaired_secondary > 0;
    let gvmq = gvmq_enabled();
    let mut bcb_needs = false;
    let mut old_bcb = Vec::new();
    if gvmq {
        if let Ok(mut head) = read_partition_bytes(&work, "misc", 0, 2048) {
            if head[866] != b'y' {
                old_bcb = head.clone();
                head[866] = b'y';
                bcb_needs = true;
                if !dry_run {
                    write_misc_bcb(&work, &head).map_err(CliError::err)?;
                }
            }
        }
    }
    if !changed && !bcb_needs {
        println!("yupei-boot: slot {} ya marcado como exitoso; sin cambios", slot.char());
        return Ok(());
    }
    if dry_run {
        println!(
            "yupei-boot [dry-run]: se marcarían {} particiones del slot {} como exitosas, se resincronizarían {} GPT secundarias{}",
            pairs_marked,
            slot.char(),
            repaired_secondary,
            if bcb_needs { " y BCB GVMQ reserved[2]='y'" } else { "" }
        );
        return Ok(());
    }
    let original = disks.to_vec();
    let touched: Vec<usize> = (0..work.len())
        .filter(|&i| work[i].p_table != original[i].p_table || work[i].s_table != original[i].s_table)
        .collect();
    for &di in &touched {
        if let Err(e) = work[di].commit() {
            let _ = restore_disks(&original, &touched);
            if bcb_needs {
                let _ = write_misc_bcb(&work, &old_bcb);
            }
            return Err(CliError::err(format!("fallo marcando slot exitoso: {}", e)));
        }
    }
    println!(
        "yupei-boot: slot {} marcado como exitoso ({} particiones, {} GPT secundarias reparadas)",
        slot.char(), pairs_marked, repaired_secondary
    );
    Ok(())
}

fn do_recovery(disks: &[GptDisk], dry_run: bool) -> CliResult<()> {
    validate_ready_for_switch(disks, false).map_err(CliError::err)?;
    let plan = do_set_active(disks, Slot::B, dry_run)?;
    if dry_run {
        let (_, _) = active_slot(disks).map_err(CliError::err)?;
        println!(
            "yupei-boot [dry-run]: se seleccionaría Android/B (no-op={}) y se escribiría BCB 'boot-recovery' en misc; después reboot",
            plan.noop
        );
        return Ok(());
    }
    ensure_root()?;
    // tras do_set_active el estado GPT ya es B; recargar para localizar misc actualizado
    let (new_disks, _) = scan_disks()?;
    let old = read_partition_bytes(&new_disks, "misc", 0, 2048).map_err(CliError::err)?;
    let mut bcb = vec![0u8; 2048];
    let cmd = b"boot-recovery";
    bcb[..cmd.len()].copy_from_slice(cmd);
    write_misc_bcb(&new_disks, &bcb).map_err(CliError::err)?;
    println!("yupei-boot: BCB 'boot-recovery' escrito; reiniciando a recuperación Android (slot B)");
    if let Err(e) = reboot_system() {
        let _ = write_misc_bcb(&new_disks, &old);
        return Err(CliError::err(format!("fallo al reiniciar: {}; BCB restaurado", e)));
    }
    Ok(())
}

fn cmd_select(target: Slot, dry_run: bool, reboot: bool) -> CliResult<()> {
    let (disks, _) = scan_disks()?;
    let os = detect_os();
    let (before, _) = active_slot(&disks).map_err(CliError::err)?;
    let plan = do_set_active(&disks, target, dry_run)?;
    if dry_run {
        if plan.noop {
            println!(
                "yupei-boot [dry-run]: el slot {} ({}) ya es el activo; sin cambios GPT/UFS",
                target.char(), target.os_name()
            );
        } else {
            println!(
                "yupei-boot [dry-run]: cambiaría slot {}→{} ({} parejas), type GUID activo, byte attr 0x3F, UFS boot LUN {} (1=A,2=B), BCB GVMQ={}; {}",
                plan.from.char(), plan.to.char(), plan.pairs, target.ufs_boot_lun(),
                plan.gvmq_bcb,
                if reboot { "luego reiniciaría" } else { "sin reiniciar" }
            );
        }
        return Ok(());
    }
    if plan.noop {
        println!(
            "yupei-boot: slot {} ({}) ya está activo; no se modifica GPT/UFS",
            target.char(), target.os_name()
        );
    } else {
        println!(
            "yupei-boot: slot cambiado {}→{} ({} parejas GPT, UFS boot LUN {})",
            plan.from.char(), plan.to.char(), plan.pairs, target.ufs_boot_lun()
        );
    }
    if !reboot {
        if before != target {
            println!("yupei-boot: selección persistente guardada; se aplicará en el próximo arranque");
        }
        return Ok(());
    }
    let target_os = match target {
        Slot::A => OsKind::Debian,
        Slot::B => OsKind::Android,
    };
    if os == target_os && before == target {
        println!("yupei-boot: ya se está ejecutando {}; no hace falta reiniciar", target.os_name());
        return Ok(());
    }
    ensure_root()?;
    println!("yupei-boot: reiniciando para arrancar {}...", target.os_name());
    if let Err(e) = reboot_system() {
        return Err(CliError::err(format!(
            "fallo al reiniciar: {}. La selección GPT/UFS ya quedó guardada; reinicia manualmente",
            e
        )));
    }
    Ok(())
}

fn print_help() {
    println!(
        "yupei-boot {} — selector de arranque autónomo Android/Debian\n\
\n\
USO:\n\
  yupei-boot status                 Estado de solo lectura del arranque A/B\n\
  yupei-boot doctor                 Diagnóstico de solo lectura (GPT/UFS/misc/rootfs)\n\
  yupei-boot linux [--dry-run]      Selecciona Debian (slot A) y reinicia\n\
  yupei-boot android [--dry-run]    Selecciona Android (slot B) y reinicia\n\
  yupei-boot recovery [--dry-run]   Selecciona Android y reinicia a recuperación (BCB)\n\
  yupei-boot default linux|android  Guarda la selección persistente sin reiniciar\n\
  yupei-boot mark-boot-successful   Marca el slot actual como exitoso (servicio de arranque)\n\
  yupei-boot --help                 Muestra esta ayuda\n\
  yupei-boot --version              Muestra la versión\n\
\n\
REGLAS DE SEGURIDAD:\n\
  - status, doctor y cualquier --dry-run son estrictamente de solo lectura.\n\
  - Los cambios de slot escriben únicamente metadatos GPT A/B (CRC primario y\n\
    secundario), el LUN de arranque UFS vía ioctl BSG y, si aplica, el BCB GVMQ.\n\
  - No escriben imágenes ni contenido de particiones de firmware/arranque.\n\
  - Se niegan a cambiar de slot con un merge Virtual A/B desconocido o en curso.\n\
  - Requieren root para escribir (sudo en Debian; Magisk su en Android).",
        VERSION
    );
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    let res = dispatch(args);
    match res {
        Ok(()) => std::process::exit(EXIT_OK),
        Err(e) => {
            eprintln!("yupei-boot: {}", e.msg);
            std::process::exit(e.code);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn load_backup_lun(lun: &str) -> GptDisk {
        let base = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../../../backups/gpt-edges-20261219T185311Z");
        let pb = fs::read(base.join(format!("{}-primary-1MiB.bin", lun))).unwrap();
        let sb = fs::read(base.join(format!("{}-secondary-1MiB.bin", lun))).unwrap();
        let ss = 4096usize;
        let p_header_raw = pb[4096..8192].to_vec();
        let p_hdr = GptHeader::parse(&p_header_raw, ss).unwrap();
        assert!(p_hdr.validate_crc(&p_header_raw));
        let table_len = p_hdr.table_len().unwrap();
        let p_table = pb[8192..8192 + table_len].to_vec();
        assert_eq!(crc32(&p_table), p_hdr.entries_crc);
        let s_header_raw = sb[sb.len() - ss..].to_vec();
        let s_hdr = GptHeader::parse(&s_header_raw, ss).unwrap();
        assert!(s_hdr.validate_crc(&s_header_raw));
        let file_sectors = (sb.len() / ss) as u64;
        let file_start_lba = (s_hdr.current_lba + 1) - file_sectors;
        let rel = ((s_hdr.entries_lba - file_start_lba) as usize) * ss;
        let s_table = sb[rel..rel + table_len].to_vec();
        assert_eq!(p_hdr.disk_guid, s_hdr.disk_guid);
        assert_eq!(p_table, s_table);
        GptDisk {
            sysname: lun.to_string(),
            path: format!("/nonexistent/{}", lun),
            sector_size: ss,
            p_hdr,
            s_hdr,
            p_header_raw,
            s_header_raw,
            p_table,
            s_table,
            secondary_issue: None,
        }
    }

    #[test]
    fn commit_writes_valid_secondary_gpt() {
        let tmp = std::env::temp_dir().join(format!("yupei-gpt-test-{}.img", std::process::id()));
        let mut d = load_backup_lun("sde");
        let size = (d.p_hdr.backup_lba + 1) * d.sector_size as u64;
        let f = OpenOptions::new().create(true).read(true).write(true).truncate(true).open(&tmp).unwrap();
        f.set_len(size).unwrap();
        f.write_all_at(&d.p_header_raw, d.sector_size as u64).unwrap();
        f.write_all_at(&d.p_table, d.p_hdr.entries_lba * d.sector_size as u64).unwrap();
        f.write_all_at(&d.s_table, d.s_hdr.entries_lba * d.sector_size as u64).unwrap();
        f.write_all_at(&d.s_header_raw, d.s_hdr.current_lba * d.sector_size as u64).unwrap();
        drop(f);
        d.path = tmp.to_string_lossy().into_owned();
        let mut work = vec![d];
        mutate_set_active(&mut work, Slot::A).unwrap();
        work[0].commit().unwrap();
        let f = fs::File::open(&tmp).unwrap();
        let ss = work[0].sector_size as u64;
        let mut sh = vec![0u8; work[0].sector_size];
        f.read_exact_at(&mut sh, work[0].s_hdr.current_lba * ss).unwrap();
        let mut st = vec![0u8; work[0].s_table.len()];
        f.read_exact_at(&mut st, work[0].s_hdr.entries_lba * ss).unwrap();
        let stored = le_u32(&sh, 88);
        assert_eq!(stored, crc32(&st), "secondary entries_crc mismatch after commit");
        assert_eq!(st, work[0].p_table);
        let hdr_bad = sh[16..20].to_vec();
        sh[16..20].fill(0);
        assert_eq!(le_u32(&hdr_bad, 0), crc32(&sh[..le_u32(&sh, 12) as usize]));
        drop(f);
        let _ = fs::remove_file(&tmp);
    }

    #[test]
    fn gpt_ab_roundtrip_simulation() {
        let original = vec![load_backup_lun("sda"), load_backup_lun("sde")];
        let (slot, pairs) = active_slot(&original).unwrap();
        assert_eq!(slot, Slot::B);
        assert_eq!(pairs, 32);

        let sde = &original[1];
        let ia = sde.find("boot_a").unwrap();
        let ib = sde.find("boot_b").unwrap();
        let orig_type_a = sde.entry_type(ia);
        let orig_type_b = sde.entry_type(ib);
        let sda = &original[0];
        let cc_a = sda.find("countrycode_a").unwrap();
        let cc_b = sda.find("countrycode_b").unwrap();
        let cc_a_entry_before = sda.p_table[cc_a * sda.entry_size()..(cc_a + 1) * sda.entry_size()].to_vec();
        let cc_b_entry_before = sda.p_table[cc_b * sda.entry_size()..(cc_b + 1) * sda.entry_size()].to_vec();

        // B -> A
        let mut work = original.clone();
        let changed = mutate_set_active(&mut work, Slot::A).unwrap();
        assert_eq!(changed, 32);
        let (slot_a, _) = active_slot(&work).unwrap();
        assert_eq!(slot_a, Slot::A);
        let w = &work[1];
        assert_eq!(w.entry_type(ia), orig_type_b);
        assert_eq!(w.entry_type(ib), orig_type_a);
        assert_eq!(w.entry_attr(ia), AB_SLOT_ACTIVE_VAL);
        assert_eq!(w.entry_attr(ib) & AB_PARTITION_ATTR_SLOT_ACTIVE, 0);
        for d in &work {
            assert_eq!(d.p_table, d.s_table);
            assert_eq!(crc32(&d.p_table), d.p_hdr.entries_crc);
            assert!(d.p_hdr.validate_crc(&d.p_header_raw));
            assert!(d.s_hdr.validate_crc(&d.s_header_raw));
        }
        // countrycode no está en AB_PTN_LIST de Qualcomm: no debe cambiar.
        let sda_after = &work[0];
        assert_eq!(
            sda_after.p_table[cc_a * sda_after.entry_size()..(cc_a + 1) * sda_after.entry_size()],
            cc_a_entry_before[..]
        );
        assert_eq!(
            sda_after.p_table[cc_b * sda_after.entry_size()..(cc_b + 1) * sda_after.entry_size()],
            cc_b_entry_before[..]
        );

        // A -> B
        let mut back = work.clone();
        let changed_back = mutate_set_active(&mut back, Slot::B).unwrap();
        assert_eq!(changed_back, 32);
        let (slot_b, _) = active_slot(&back).unwrap();
        assert_eq!(slot_b, Slot::B);
        let wb = &back[1];
        assert_eq!(wb.entry_type(ia), orig_type_a);
        assert_eq!(wb.entry_type(ib), orig_type_b);
        assert_eq!(wb.entry_attr(ib), AB_SLOT_ACTIVE_VAL);
        assert_eq!(wb.entry_attr(ia) & AB_PARTITION_ATTR_SLOT_ACTIVE, 0);
        for d in &back {
            assert_eq!(d.p_table, d.s_table);
            assert_eq!(crc32(&d.p_table), d.p_hdr.entries_crc);
            assert!(d.p_hdr.validate_crc(&d.p_header_raw));
            assert!(d.s_hdr.validate_crc(&d.s_header_raw));
        }
    }
}

fn dispatch(args: Vec<String>) -> CliResult<()> {
    if args.is_empty() {
        print_help();
        return Err(CliError::usage("falta un comando"));
    }
    let mut dry_run = false;
    let mut filtered = Vec::new();
    for a in args {
        if a == "--dry-run" {
            dry_run = true;
        } else {
            filtered.push(a);
        }
    }
    if filtered.is_empty() {
        return Err(CliError::usage("falta un comando después de --dry-run"));
    }
    let cmd = filtered[0].as_str();
    match cmd {
        "--help" | "-h" | "help" => {
            print_help();
            Ok(())
        }
        "--version" | "-V" | "version" => {
            println!("yupei-boot {}", VERSION);
            Ok(())
        }
        "status" => {
            if filtered.len() != 1 {
                return Err(CliError::usage("status no acepta argumentos"));
            }
            cmd_status()
        }
        "doctor" => {
            if filtered.len() != 1 {
                return Err(CliError::usage("doctor no acepta argumentos"));
            }
            cmd_doctor()
        }
        "linux" => {
            if filtered.len() != 1 {
                return Err(CliError::usage("linux no acepta argumentos adicionales"));
            }
            cmd_select(Slot::A, dry_run, true)
        }
        "android" => {
            if filtered.len() != 1 {
                return Err(CliError::usage("android no acepta argumentos adicionales"));
            }
            cmd_select(Slot::B, dry_run, true)
        }
        "recovery" => {
            if filtered.len() != 1 {
                return Err(CliError::usage("recovery no acepta argumentos adicionales"));
            }
            let (disks, _) = scan_disks()?;
            do_recovery(&disks, dry_run)
        }
        "default" => {
            if filtered.len() != 2 {
                return Err(CliError::usage("uso: yupei-boot default linux|android"));
            }
            let slot = match filtered[1].as_str() {
                "linux" => Slot::A,
                "android" => Slot::B,
                other => return Err(CliError::usage(format!("objetivo predeterminado desconocido: {}", other))),
            };
            cmd_select(slot, dry_run, false)
        }
        "mark-boot-successful" => {
            if filtered.len() != 1 {
                return Err(CliError::usage("mark-boot-successful no acepta argumentos"));
            }
            let (disks, _) = scan_disks()?;
            do_mark_successful(&disks, dry_run)
        }
        other => Err(CliError::usage(format!(
            "comando desconocido '{}'; usa yupei-boot --help",
            other
        ))),
    }
}
