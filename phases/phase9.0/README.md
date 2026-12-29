# Fase 9.0 — `yupei-zramd`: compresión proactiva de ZRAM con DAMON y Rust

Estado: **MVP implementado, compilado nativamente en la tablet, probado en
hardware real y habilitado de forma permanente con aprobación explícita del
usuario** (`yupei-zramd.service` enabled + active desde 2026-12-21).

## 1. Resumen

`yupei-zramd` es un daemon nativo AArch64 escrito en Rust (sin crates externos,
solo `std` y FFI directa a `signal`/`kill`/`flock`/`nanosleep`/`geteuid`) que
administra una instancia DAMON propia (`vaddr` + `pageout`) para enviar páginas
frías de procesos no protegidos a ZRAM antes de que exista presión de memoria.

- Configuración: `/etc/yupei-zramd/config.toml` (parser TOML mínimo propio).
- Binario: `/usr/local/sbin/yupei-zramd` (artefacto en `artifacts/`).
- Unidad systemd: `/etc/systemd/system/yupei-zramd.service` (instalada,
  **enabled y active** por aprobación explícita).
- Hook de suspensión: `/usr/lib/systemd/system-sleep/yupei-zramd` (event-driven,
  solo se ejecuta en `pre`/`post` de suspensión).
- Runtime: `/run/yupei-zramd/{daemon.pid,status,ownership,paused,suspended}`.
- Perfil activo persistente: `/etc/yupei-zramd/active-profile`.

## 2. Descubrimientos reales del kernel y de DAMON

Todo lo siguiente se verificó en vivo en la Xiaomi Pad 8 (Debian 13 ARM64,
kernel Android 6.6.118-4k), no asumido desde upstream:

1. **Interfaz disponible**:
   `/sys/kernel/mm/damon/admin/kdamonds/nr_kdamonds`, por instancia
   `state`, `pid`, `contexts/0/{avail_operations,operations,monitoring_attrs,...}`.
   `avail_operations = vaddr\nfvaddr` (confirmado).
2. **`CONFIG_DAMON_PADDR` no está activo**: `/proc/kallsyms` muestra símbolos
   `damon_va_*` pero ningún `damon_pa_*` (doctor: `damon_va=true damon_pa=false`).
3. **Filtros**: el kernel acepta sintácticamente los tipos `anon`, `memcg`,
   `addr` y `target` en `schemes/0/filters/0/type`; rechaza cualquier otro
   (`foo` → error). Sin embargo, en Linux 6.6 los filtros `anon` y `memcg` solo
   están implementados en las operaciones `paddr`; con `vaddr`/`fvaddr` el
   filtro `anon` es un no-op (y con `matching=N` filtraría todo). Por tanto
   **no existe filtrado anón-only fiable con la configuración actual del
   kernel**. Evidencia: `evidence/kernel-filter-and-kdamond-probe.txt`.
4. **`pageout` en `vaddr`** ejecuta `madvise(MADV_PAGEOUT)`. En Linux 6.6 esto
   puede reclamar también páginas limpias file-backed de mapeos privados
   escribibles del proceso objetivo (p. ej. raíz puede escribir muchos ficheros),
   no solo anónimas. El patrón DAMON de edad/ausencias limita el objetivo a
   regiones frías, pero no garantiza anonimato exclusivo. Se documenta como
   limitación y se propone parche separado si se quiere anon-only estricto
   (ver §8).
5. **Semántica de `nr_kdamonds`**: escribir `nr_kdamonds` recrea **todas** las
   instancias y falla con `EBUSY` si alguna está `on`. No existe API sysfs 6.6
   para añadir una instancia coexistente. El daemon:
   - detecta instancias ajenas y **se niega a tocarlas** (`blocked-foreign`,
     reintento lento cada `foreign_retry_s`);
   - solo crea la instancia 0 si `nr_kdamonds == 0`;
   - registra propiedad en `/run/yupei-zramd/ownership` con `boot_id` y PID de
     `kdamond`, y solo adopta/limpia lo que acredita como propio.
   En la prueba inicial existía un kdamond 0 residual del PoC manual (estado
   `off`, proceso Python objetivo ya terminado). Se archivó su configuración en
   `evidence/poc-damon-config-before.txt` y se retiró manualmente (`nr_kdamonds=0`)
   antes de las pruebas activas.
6. **Edad de DAMON**: `access_pattern/age/min` se expresa en número de
   intervalos de agregación, no en microsegundos ni milisegundos. El PoC usaba
   `age/min=100` con `aggr=100 ms` (≈10 s). El daemon convierte correctamente
   `min_age_s` a intervalos: `ceil(min_age_s*1000/aggregation_ms)`; por ejemplo
   60 s con 100 ms → `600` intervalos (`age/min=600`), verificado en sysfs.
7. **`commit` y targets dinámicos**: en 6.6 `commit` añade targets nuevos pero
   no elimina los ausentes; además incluir un target existente en la lista sysfs
   provoca `damon_set_regions(..., 0)` y reinicia sus regiones/edad. El daemon:
   - añade solo targets nuevos con una lista sysfs que contiene únicamente esos
     nuevos PIDs, seguido de `commit` (los existentes se preservan);
   - limpia la lista sysfs (`nr_targets=0`) antes de un `commit` de cuotas para
     no tocar regiones de targets existentes;
   - hace reconstrucción completa controlada al cambiar perfil, reanudar,
     eliminar un target vivo o acumular targets muertos.
8. **`zram0`**: `zstd` seleccionado (`[zstd]`), 8 GiB, swap prioridad 100, sin
   swap en UFS, sin zswap. `zram.writeback`/`backing_dev` no están configurados;
   el daemon nunca escribe en ellos.

## 3. Arquitectura

```
phases/phase9.0/
├── build-in-tablet.sh
├── yupei-zramd/
│   ├── Cargo.toml, Cargo.lock
│   ├── config.toml
│   ├── yupei-zramd.service
│   ├── yupei-zramd-sleep
│   ├── install-device.sh
│   └── src/
│       ├── main.rs      entrada
│       ├── cli.rs       status/stats/doctor/profile/pause/resume + suspend hooks
│       ├── config.rs    parser TOML propio, perfiles, protección, validación
│       ├── metrics.rs   /proc/meminfo,vmstat,pressure; zram mm_stat/stat/io_stat;
│       │                power_supply; escaneo /proc con starttime/RssAnon
│       ├── damon.rs     sysfs DAMON, propiedad, configure_full, add_targets_live,
│       │                update_quotas_live, stats
│       ├── daemon.rs    bucle principal, señales, targets dinámicos, adaptativo,
│       │                integración suspensión, snapshot de estado
│       └── util.rs      sysfs/procfs, atomic write, flock, señales, nanosleep
├── artifacts/           binario AArch64 compilado en la tablet + SHA-256
├── evidence/            capturas reales de auditoría y pruebas
└── scripts/bench-snapshot.sh
```

### Bucle del daemon

- Arranca en frío, reclama/crea su kdamond y configura `vaddr` + un esquema
  `pageout` con cuota de tiempo y bytes, patrón de frío (`nr_accesses.max=0`,
  `age.min` convertido) y pesos de cuota priorizando edad (`age_permil=1000`).
- `target_refresh_s`: escanea `/proc`, exige antigüedad mínima
  (`target_min_age_ms`), `RssAnon >= min_target_anon_mib`, y excluye procesos
  protegidos por `comm`/basename/prefijo y al propio daemon. Ordena por RssAnon.
- Protección contra reutilización de PID: guarda `starttime` (campo 22 de
  `/proc/<pid>/stat`) y `comm`; un PID con distinto `starttime` es otro proceso.
- Política adaptativa: calcula tasas de swap-in/swap-out, fallos mayores,
  refault anónimo, lecturas/escrituras zram, PSI de memoria/CPU y estado de
  batería. Si swap-in supera `thrash_swapin_mib_s` o PSI de memoria avg60 es
  alto con swap-in, baja niveles de cuota `100% → 50% → 25% → 0%` (con
  histéresis `hold_s`/`recover_s`). En 0% detiene kdamond; al recuperarse
  reconstruye con cuota reducida. **No usa la ocupación de ZRAM como objetivo**.
- Batería: `battery_scale_permil` reduce cuota de tiempo/bytes cuando
  `power_supply` indica descarga; además el bucle baja de frecuencia
  (`poll_battery_ms`) y el perfil `battery` usa muestreo más grueso. No se
  modifica `zgroup_enable` (no existe en este kernel) ni se hace `swapoff`.
- Suspensión: el hook systemd-sleep llama `yupei-zramd suspend-pre` (escribe flag,
  SIGHUP, espera a que kdamond quede `off`; fallback defensivo si el daemon no
  responde) y `suspend-post` (quita flag, SIGHUP, reconstruye al despertar). No
  impide s2idle ni usa temporizadores de alta frecuencia en pausa
  (`poll_paused_ms=5000`, `nanosleep` interrumpible por señal).
- Cierre limpo (SIGTERM/SIGINT): detiene su kdamond, escribe `nr_kdamonds=0`
  solo si es la única instancia propia y borra `ownership`/PID.

### CLI

```bash
yupei-zramd status
yupei-zramd stats
yupei-zramd doctor
yupei-zramd profile [balanced|aggressive|battery]
yupei-zramd pause
yupei-zramd resume
yupei-zramd run [--dry-run]      # interno/systemd
yupei-zramd suspend-pre|suspend-post  # hook
```

`profile <nombre>` escribe `active-profile` atómicamente y envía SIGHUP; el
daemon recarga y reconstruye la instancia con los nuevos parámetros. `pause`
crea `/run/yupei-zramd/paused`; `resume` lo elimina.

## 4. Perfiles iniciales

| Parámetro | balanced | aggressive | battery |
|---|---:|---:|---:|
| sample / aggr / update | 5 ms / 100 ms / 1 s | 5 ms / 100 ms / 1 s | 10 ms / 200 ms / 2 s |
| edad mínima | 60 s (600 int.) | 30 s (300 int.) | 120 s (600 int.) |
| nr_accesses.max | 0 | 0 | 0 |
| cuota tiempo | 20 ms/s | 40 ms/s | 8 ms/s |
| presupuesto bytes | 32 MiB/s | 64 MiB/s | 8 MiB/s |
| `RssAnon` mínimo target | 8 MiB | 4 MiB | 12 MiB |
| max targets | 32 | 48 | 24 |
| refresco targets | 5 s | 3 s | 10 s |
| escala en batería | 500‰ | 750‰ | 1000‰ |

Protegidos inicialmente (configurables): `gnome-shell`, `mutter`, `Xwayland`,
`Xorg`, `gjs`, `pipewire`, `pipewire-pulse`, `wireplumber`, `pulseaudio`,
`dbus-daemon`, `dbus-broker`, `systemd`, `systemd-*`, `gsd-*`, `yupei-*`,
`upowerd`, `colord`, `udisksd`, `yupei-zramd`, terminales/agentes interactivos
(`foot`, `zellij`, `opencode`, `nvim`, `vim`) y prefijos de hilos del kernel.
Cualquier cambio se puede hacer en `[protected]`.

## 5. Compilación nativa en la tablet

El binario se compiló **dentro de la tablet** (no cruzado), con el toolchain
Rust ya presente en `/root/.cargo`:

```sh
cd /root/Proyectos/yupei-zramd-build/yupei-zramd
HOME=/root CARGO_HOME=/root/.cargo RUSTUP_HOME=/root/.rustup \
PATH=/root/.cargo/bin:$PATH cargo build --release --locked
```

Resultado: `rustc 1.100.1`, `cargo 1.100.1`, target nativo
`aarch64-unknown-linux-gnu`, binario ELF AArch64 PIE stripped de 463 584 bytes,
SHA-256 `9d0ea486e986a507d49051db738344fc61ede8bc8096c08009417279428c943c`.
Copia en `artifacts/yupei-zramd-aarch64` (mismo SHA-256 que
`/usr/local/sbin/yupei-zramd` instalado).

## 6. Pruebas y resultados

### 6.1 Dry-run y auditoría

- `doctor` inicial: 0 fallos, 2 avisos esperados (PADDR ausente / filtro anon no
  disponible; kdamond residual del PoC ajeno). Ver `evidence/doctor-initial.txt`.
- Dry-run (6–10 s): sin escrituras en sysfs DAMON; `state=dry-run`, kdamond
  ajeno intacto; targets calculados dinámicamente (p. ej. `containerd` 10 MiB
  `RssAnon` en reposo), sin falsos picos de thrash tras corregir el primer
  intervalo de medida.

### 6.2 Prueba activa con Firefox real (5 pestañas)

Firefox ESR se abrió con 5 URLs reales de Wikipedia (Zram, Linux kernel, Mesa,
Android, Xiaomi). El daemon, ya activo con `containerd` como target, detectó y
añadió **15 procesos nuevos en vivo sin reconstruir** el kdamond (forkserver,
Socket Process, Isolated Web Content, RDD, WebExtensions, Utility, Web Content,
etc.), llegando a 17 targets. Captura a los ~60–120 s:

- DAMON: `nr_tried=19`, `sz_tried=576 MiB`, `nr_applied=13`,
  `sz_applied=416 MiB`, `qt_exceeds=17`.
- ZRAM: `orig_data_size` 120.9→125.3 MiB; `mem_used_total≈33.4 MiB`;
  `saved_net≈92 MiB`.
- Swap-in durante la ventana: 0 B/s; PSI memoria 0; sin fallos zram.
- Observación importante: `sz_applied` de DAMON (416 MiB) cuenta regiones a las
  que se intentó `MADV_PAGEOUT`, no bytes realmente escritos a ZRAM; el aumento
  real de datos ZRAM fue ~4.4 MiB. No debe interpretarse como ahorro directo.

(Resultados comparativos completos activo vs pausado, perfiles, suspensión,
compilación Rust y energía: ver `RESULTS.md` y `evidence/`.)

## 7. Limitaciones conocidas

1. **Anon-only estricto no es posible con `vaddr` en este kernel**:
   `CONFIG_DAMON_PADDR` está desactivado y los filtros `anon`/`memcg` solo los
   implementa `paddr`. `MADV_PAGEOUT` sobre `vaddr` puede reclamar páginas
   limpias file-backed de mapeos privados escribibles del target. Mitigación
   actual: patrón de región fría, targets de aplicación concretos, cuotas y
   lista de protegidos; no se usa `drop_caches` ni se toca caché global.
2. **Coexistencia DAMON**: `nr_kdamonds` global de 6.6 impide añadir una
   instancia junto a otra existente. El daemon bloquea (`blocked-foreign`) en
   lugar de sobrescribir; si otro servicio requiere DAMON simultáneamente, habría
   que coordinar un único gestor o parchear kernel/DAMON.
3. **Energía en descarga**: la tablet se controló por USB NCM, que también la
   carga (`status=Charging`). No fue posible una medida limpia de mW en descarga
   sin desconectar el enlace de control; se midieron consumo/CPU/wakeups del
   daemon y la potencia instantánea reportada por el gauge (afectada por carga).
   Validar autonomía en descarga real con Wi-Fi/uso normal queda pendiente.
4. **Recuperación de apps**: la latencia de resume de pestañas Firefox no se
   instrumentó con un arnés de UI; se documenta como pendiente o mediante la
   prueba controlada descrita en RESULTS si se realizó.
5. `vm.swappiness` actual observado en la tablet durante las pruebas: 200 (el
   arranque original de la fase indicaba 180); el daemon no modifica sysctls.

## 8. Propuesta de configuración permanente / posible parche

- **Aprobado e implementado**: `yupei-zramd.service` quedó habilitado
  (`multi-user.target.wants`) y activo con perfil `balanced`; usar `battery`
  para uso prolongado sin cargador y `aggressive` solo para pruebas de carga.
  El servicio tiene `Restart=on-failure`, arranca después de
  `yupei-zram.service` y no tiene dependencias externas.
- Mantener `yupei-auto-suspend` y el hook `yupei-zramd` ya instalados; el ciclo
  real de s2idle con alarma RTC ya fue validado antes de habilitar.
- Si se exige **anon-only estricto** o menos CPU de DAMON, proponer parche de
  kernel separado (sin recompilar ahora):
  1. opción mínima: habilitar `CONFIG_DAMON_PADDR` y usar operaciones `paddr`
     con filtro `anon` + `pageout` (mayor coste de direcciones físicas y cambios
     de configuración del daemon), o
  2. parche en `mm/damon/vaddr.c`: restringir `damon_va_apply_scheme` para
     `pageout` a folios anónimos (o implementar filtro anon en vaddr) y añadir
     test de no-regresión; mantener el resto del daemon igual.

## 9. Artefactos y reproducibilidad

- Fuente: `phases/phase9.0/yupei-zramd/`.
- Build en tablet: `phases/phase9.0/build-in-tablet.sh`.
- Instalación sin habilitar: `phases/phase9.0/yupei-zramd/install-device.sh`.
- Binario AArch64: `phases/phase9.0/artifacts/yupei-zramd-aarch64`.
- Evidencia cruda: `phases/phase9.0/evidence/`.
- `RESULTS.md` contiene las tablas comparativas y conclusiones de las ventanas
  de medición reales.
