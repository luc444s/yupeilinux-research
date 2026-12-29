# Resultados de validación — Fase 9.0 (`yupei-zramd`)

Todas las pruebas se ejecutaron en la Xiaomi Pad 8 (`yupei`), Debian 13 ARM64,
kernel 6.6.118-4k, 8 GiB RAM, `zram0` 8 GiB ZSTD prioridad 100, sin swap en UFS,
con Firefox ESR real y el demonio compilado nativamente en la tablet.

## 1. Prueba activa con Firefox real (5 pestañas Wikipedia)

Ventana: 2026-12-21 14:30:49Z → 14:32:19Z (90 s), perfil `balanced`, daemon
activo, 17 procesos Firefox+containerd monitorizados por DAMON. Snapshots:
`evidence/bench-active-before.txt` / `evidence/bench-active-after.txt`.

| Métrica | Antes | Después | Δ / tasa |
|---|---:|---:|---:|
| MemAvailable | 3,829,044 KiB | 3,814,492 KiB | −14,552 KiB |
| AnonPages | 1,598,980 KiB | 1,603,836 KiB | +4,856 KiB |
| zram orig_data_size | 132,153,344 B | 133,337,088 B | **+1.129 MiB** |
| zram mem_used_total | 35,041,280 B | 35,041,280 B | 0 B (sin crecimiento físico neto) |
| zram saved_net (`orig−mem_used`) al final | 97,112,064 B | 98,279,424 B | +1.167 MB |
| `pswpin` | 10,767 | 10,822 | +55 págs → **2.50 KiB/s** |
| `pswpout` | 184,939 | 185,292 | +353 págs → **16.1 KiB/s** |
| fallos mayores (`pgmajfault`) | 14,734 | 14,790 | +56 (0.62/s) |
| `workingset_refault_anon` | 9,863 | 9,918 | +55 |
| PSI memoria some avg10/avg60 | 0 / 0 | 0 / 0 | sin presión |
| PSI CPU some avg10 | 4.81 | 4.99 | +0.18 |
| DAMON `nr_tried` / `sz_tried` | 68 / 2,113,929,216 | 159 / 5,100,273,664 | +91 / +2.99 GB |
| DAMON `nr_applied` / `sz_applied` | 54 / 1,745,756,160 | 132 / 4,358,524,928 | +78 / **+2.61 GB** |
| DAMON `qt_exceeds` | 62 | 151 | +89 |
| CPU daemon (utime+stime) | 4+19 ticks | 7+28 ticks | 12 ticks/90 s = **0.13 % de 1 core** |
| CPU kdamond | 0+90 ticks | 0+122 ticks | 32 ticks/90 s = **0.36 % de 1 core** |
| RSS daemon | 256 pág = 1 MiB | 256 pág = 1 MiB | estable |
| Batería | Charging 89 % | Charging 89 % | USB NCM alimentando; mW no útil para descarga |

**Hallazgo crítico**: `sz_applied` de DAMON (2.61 GB en 90 s) es el tamaño de las
regiones a las que se *intentó* `MADV_PAGEOUT`, no bytes comprimidos. El
crecimiento real de ZRAM fue 1.13 MiB y el ahorro físico neto ~1.17 MB en esa
ventana. La carga CPU total del daemon + kdamond fue ~0.49 % de un solo core
(~0.06 % de la capacidad de 8 cores).

Durante la ventana se añadieron targets nuevos en vivo (p. ej. un proceso más
de Firefox) sin reconstruir el kdamond (`rebuild_count=1` desde el arranque).

## 2. Ventana comparativa con daemon pausado (mismo Firefox inactivo)

Ventana: 2026-12-21 14:33:21Z → 14:34:52Z (91 s), `yupei-zramd pause`
(`state=paused`, kdamond `off`, sin CPU de daemon ni kdamond). Snapshots:
`evidence/bench-paused-before.txt` / `evidence/bench-paused-after.txt`.

| Métrica | Pausado (91 s) | Activo (90 s, §1) |
|---|---:|---:|
| `pswpout` delta | **0 págs (0 B/s)** | +353 págs (16.1 KiB/s) |
| `pswpin` delta | +266 págs (11.7 KiB/s) | +55 págs (2.50 KiB/s) |
| `zram.orig_data_size` delta | −1.05 MB | +1.13 MB |
| `zram.mem_used_total` delta | −4 KiB | 0 B |
| `pgmajfault` delta | +273 (3.0/s) | +56 (0.62/s) |
| `workingset_refault_anon` | +257 | +55 |
| MemAvailable delta | −120,988 KiB | −14,552 KiB |
| AnonPages delta | −38,684 KiB | +4,856 KiB |
| PSI memoria | 0 / 0 | 0 / 0 |
| CPU daemon / kdamond | 0 / 0 (off) | 0.13 % / 0.36 % de 1 core |

Interpretación: con el daemon activo hubo escrituras a ZRAM (+353 páginas,
~1.4 MB) y aumento de `orig_data_size` (+1.13 MiB) ausentes en pausa; el
swap-in y los fallos mayores también fueron menores durante la ventana activa,
aunque el resto de actividad del sistema (y la lectura de páginas ya
intercambiadas) introduce ruido. El beneficio medido en esta ventana concreta
es modesto (~1 MB neto), no los 2.6 GB que sugiere `sz_applied`; con datos
reales de Firefox el ahorro físico neto de ZRAM en 90 s fue ~1.2 MB y el coste
CPU combinado ~0.5 % de un core. El PoC con 512 MiB sintéticos mostraba mucho
más ahorro porque era altamente compresible; no debe extrapolarse.

## 3. Perfiles, pausa/reanudación y huella

- `aggressive` verificado en sysfs: `sample_us=5000`, `aggr_us=100000`,
  `update_us=1000000`, `age/min=300`, `quotas/ms=40`,
  `quotas/bytes=67108864`, 19 targets, `state=on`.
- `battery` verificado: `sample_us=10000`, `aggr_us=200000`,
  `update_us=2000000`, `age/min=600`, `quotas/ms=8`,
  `quotas/bytes=8388608`, 11 targets, `state=on`.
- `balanced` restaurado: 20 ms/s, 32 MiB/s, `age/min=600` (60 s reales).
- `pause`: `state=paused`, kdamond `off`/pid −1; `resume`: reconstruye
  kdamond `on` y vuelve a `active` con los 17 targets.
- Cierre limpio (`systemctl stop`): `nr_kdamonds=0`, directorio
  `kdamonds/` vacío, ownership eliminado, snapshot `state=stopped`.
- Huella del daemon: 1080 KiB RSS (≈256 páginas), 463,584 bytes de binario,
  ~0.1–0.2 % CPU en carga normal; kdamond ~0.36 % de un core con 5 ms/100 ms.
- Evidencia: `evidence/profiles-pause-suspend.txt`.

## 4. Integración con suspensión s2idle

Prueba real el 2026-12-21: alarma RTC a +20 s y `systemctl suspend` con el
hook `/usr/lib/systemd/system-sleep/yupei-zramd` instalado. El hook de radio del
sistema durmió de 14:36:56Z a 14:37:20Z; al despertar:

- `yupei-zramd` volvió a `state=active`, kdamond nuevo `on` (pid 94223),
  `owned=1`, 17 targets vivos; flag `/run/yupei-zramd/suspended` eliminado.
- `suspend-pre`/`suspend-post` manuales también dejaron kdamond `off` durante
  la suspensión lógica y `on` tras reanudar.
- No se observaron errores de suspensión ni wakeups atribuibles al daemon; en
  pausa el bucle usa `poll_paused_ms=5000` y `nanosleep` interrumpible.
- Evidencia: `evidence/suspend-s2idle-hook.txt`.

## 5. Compilación Rust y recuperación de aplicación inactiva

### Compilación Rust nativa

Compilación limpia (`rm -rf target; cargo build --release --locked`) del propio
`yupei-zramd` en la tablet, con Firefox y 17 targets en segundo plano:

| Condición | real | user | sys | wall_ms |
|---|---:|---:|---:|---:|
| daemon activo (balanced) | 3.632 s | 3.441 s | 0.167 s | 3633 |
| daemon pausado | 3.613 s | 3.452 s | 0.142 s | 3613 |

Diferencia ≈0.02 s (ruido). `rustc` dura ~3.6 s, menos que
`target_min_age_ms=10 s` y mucho menos que `min_age_s=60 s`, así que no entra
como target; no hay interferencia medible de DAMON en compilaciones cortas.
Evidencia: `evidence/rust-build-times.txt`, `rust-build-rc.txt`.

### Recuperación de páginas realmente comprimidas

- `scripts/mem_probe.c` (64 MiB de texto anónimo real, 110 s): el primer toque
  residente de referencia fue **0.2 ms**; en la prueba activa el proceso
  terminó con `resume_touch_ms=0.3 ms`, pero su `VmSwap` a los 86 s era 0 kB
  (no llegó a ser paginado en esa ventana), por lo que no se usó como prueba de
  page-in. Es un recordatorio de que `pageout` no garantiza comprimir todo lo
  frío en un plazo corto.
- Se midió la latencia real de páginas **swapadas de Firefox** con
  `scripts/measure_resume.py` (pagemap + `/proc/<pid>/mem`, 600 páginas
  swapadas + 200 residentes por proceso):

| Proceso Firefox | VmSwap inicial | Páginas swap | avg | mediana | p95 | máx | MB/s efectivo |
|---|---:|---:|---:|---:|---:|---:|---:|
| pid 90026 (`Isolated Web Co`) | 9,932 kB | 600 | 8.1 µs | 8.1 µs | 10.0 µs | 55.9 µs | 472 MB/s |
| pid 90040 (`Isolated Web Co`) | 9,528 kB | 600 | 7.9 µs | 8.0 µs | 10.8 µs | 135.7 µs | 483 MB/s |
| residentes (ambos) | — | 200 | 1.3 µs | 1.2 µs | 1.5–1.6 µs | 8–10 µs | — |

Cada página swapada cuesta ~6–7 µs adicionales frente a residente; la
recuperación de 2.4 MB de páginas frías de Firefox fue ~5 ms. Tras el
envejecimiento y los ciclos de perfil/reanudación, ZRAM pasó de 133.3 MB a
187.6 MB de `orig_data_size` (≈+54 MB reales de Firefox) con `mem_used_total`
de 42 MB y ahorro neto estimado ~47 MB sobre los ~136 MB finales
(`zram_saved_bytes`), mientras `VmSwap` de los procesos Firefox quedó en
~8–10 MB cada uno. Evidencia: `evidence/resume-latency-1.txt`,
`resume-latency-2.txt`.

## 6. Consumo energético y wakeups

Ventanas de 20 s con el dispositivo cargando por USB NCM (enlace de control):

| Métrica | Activo (20 s) | Pausado (21 s) |
|---|---:|---:|
| CPU daemon | 2 ticks = 20 ms → 0.10 % de 1 core | 0 ticks |
| CPU kdamond | 29 ticks = 290 ms → 1.45 % de 1 core (ventana post-rebuild) | ausente (0) |
| RSS daemon | ~1 MiB (256 págs) | ~1 MiB |
| `voluntary_ctxt_switches` daemon | +51 → **2.55/s** | +12 → **0.57/s** |
| `nonvoluntary_ctxt_switches` | +33 | +5 |
| `current_now` gauge | 73–97 mA | 101–522 mA (fluctúa por carga/charger) |
| `voltage_now` | ~4.273–4.276 V | ~4.270–4.277 V |

- En la ventana larga de 90 s el coste combinado fue 0.13 % (daemon) + 0.36 %
  (kdamond) de un solo core; el pico de 1.45 % de kdamond en 20 s se explica
  por la reconstrucción reciente y el muestreo de 5 ms sobre 17 targets.
- Latencia y wakeups en pausa son bajos (≈0.57 wakeups/s, bucle cada 5 s);
  activo ≈2.55 wakeups/s (bucle 1.5 s + refresco de targets).
- **Limitación energética**: la tablet sólo fue accesible por USB NCM, que la
  mantiene en `Charging` con `usb.online=1`; la corriente del gauge incluye la
  carga y no permite aislar un consumo neto en mW del daemon en descarga. Se
  requieren pruebas desenchufado (Wi-Fi/SSH o uso normal) para validar mW y
  autonomía; por eso el perfil `battery` y el escalado a batería ya están
  implementados y verificados en sysfs, pero la medida de autonomía real queda
  pendiente. Evidencia: `evidence/wake-active.txt`, `wake-paused.txt`.

## 7. Conclusión y propuesta

- `yupei-zramd` cumple el MVP: binario Rust nativo sin crates, 1 MiB RSS,
  DAMON `vaddr`+`pageout`, targets dinámicos con protección de PID y lista de
  procesos críticos, adaptación a thrash, perfiles, CLI, systemd y hook de
  suspensión; compilado y validado en hardware real, con suspensión s2idle y
  reanudación funcionales.
- El ahorro real medido con Firefox en reposo es modesto pero positivo
  (~1 MB en una ventana de 90 s; ~47 MB netos acumulados tras varios minutos de
  inactividad y recargas de perfil), sin swap-in anómalo ni presión PSI. La
  cifra `sz_applied` de DAMON (GB) **no** es ahorro físico y no debe usarse
  como métrica de éxito.
- Limitaciones clave antes de producción: (1) `anon` exclusivo no está
  disponible con `vaddr` (filtro anon sólo en `paddr`, `CONFIG_DAMON_PADDR`
  ausente; `MADV_PAGEOUT` puede tocar páginas file-backed limpias del target);
  (2) coexistencia con otros usuarios de `nr_kdamonds` no es posible en sysfs
  6.6 sin coordinación; (3) falta validación de autonomía en descarga real.
- **Aprobación y habilitación permanente**: tras la aprobación explícita del
  usuario se ejecutó `systemctl enable --now yupei-zramd.service` (más
  `systemctl start` explícito); estado verificado **enabled + active**, perfil
  `balanced`, kdamond propio `on`, targets dinámicos y `doctor` sin fallos.
- Propuesta abierta (no aplicada): parche kernel anon-only del README §8 y una
  prueba de 24 h desenchufado para mW/wakeups y recuperación de apps reales.
  Mantener el hook de suspensión y `yupei-auto-suspend` ya validados.
- Estado final: servicio **enabled y active**; `active-profile=balanced`;
  kdamond DAMON propio activo (índice 0, propiedad de `yupei-zramd`); binario
  `/usr/local/sbin/yupei-zramd` SHA-256
  `9d0ea486e986a507d49051db738344fc61ede8bc8096c08009417279428c943c`;
  ZRAM intacto (no se hizo swapoff ni reset).
