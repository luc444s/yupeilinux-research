# YUPEI_WALT_INTERNALS — Ingeniería inversa de WALT (Xiaomi Pad 8 / SM8735)

**Dispositivo auditado:** Xiaomi Pad 8 `yupei`, Snapdragon 8s Gen 4 `SM8735P`, kernel observado `6.6.118-android15-8-g0908354dac1b-ab16143355-4k`, HyperOS 4 (`OS4.0.1.1.XPZMI` en la captura inicial; `OS4.0.2.0.XPZMIXM` al reconectar ADB).
**Sin root**, bootloader bloqueado. Datos de runtime: `HYPEROS_POWER_ARCHITECTURE.md` (sysfs, `/proc`, tracefs listado, `dumpsys`).

## 0. Fuentes de código y nivel de evidencia

| Etiqueta | Fuente | Versión | Uso |
|----------|--------|---------|-----|
| **[YUPEI-SRC]** | `github.com/MiCode/Xiaomi_Kernel_OpenSource`, rama **`yupei-w-oss`** | `Makefile` 6.6.**57** | Árbol oficial Xiaomi para `yupei`; base más antigua que el kernel del dispositivo. Contiene marcas `MIUI ADD` / `MIUI_ADD`. |
| **[ONYX-SRC]** | `github.com/xiaomi-onyx-dev/android_kernel_xiaomi_sm8735`, rama **`seventeen`** | 6.6.**144** | Otro dispositivo Xiaomi SM8735 con árbol más nuevo, más cercano en fecha a 6.6.118. Usado para ver evolución y diferencias. |
| **[NOTHING-SRC]** | `github.com/NothingOSS/android_kernel_msm-6.6_nothing_sm8735`, rama `sm8735/v/mr` | 6.6.x SM8735 | Tercer árbol SM8735 para contraste (no descargado completo; solo verificado que comparte drivers). |
| **[OBS]** | Salidas reales de `/proc`, `/sys`, `/proc/config.gz`, `dumpsys` del `yupei` | 6.6.118 | Lo que realmente está activo en el dispositivo. |
| **[INF]** | Inferencia a partir de código+observación | — | Marcada explícitamente. |
| **[?]** | Desconocido / requiere root | — | No verificado. |

> **Advertencia de versión.** No existe todavía un tag público que corresponda exactamente a `6.6.118-android15-8-g0908354dac1b-ab16143355-4k`. `yupei-w-oss` (6.6.57) es el árbol del mismo dispositivo pero anterior; `onyx` (6.6.144) es posterior. El diff de `kernel/sched/walt/` entre ambos da **16 archivos distintos, +421/−779 líneas**, más `penalty.c` presente solo en `yupei` (luego eliminado en `onyx`). Por tanto todo lo afirmado abajo se etiqueta con la fuente; los valores runtime concretos del dispositivo solo se afirman cuando son **[OBS]**.

Rutas citadas (relativas a la raíz del kernel):
`kernel/sched/walt/*`, `include/linux/sched/walt.h`, `kernel/sched/fair.c`, `kernel/sched/core.c`, `kernel/sched/sched.h`, `kernel/sched/pelt.c`.

---

## 1. Archivos, estructuras y puntos de integración

### 1.1 Archivos principales **[YUPEI-SRC]/[ONYX-SRC]**

| Archivo | Papel |
|---------|-------|
| `kernel/sched/walt/walt.c` (~160 KB) | Núcleo: ventana RAVG, contabilidad de demanda, rollover, predicción, topología de clústeres, `walt_update_task_ravg`, `walt_core_utilization`, `walt_cpu_frequency_limits`, hooks de ciclo. |
| `kernel/sched/walt/walt_cfs.c` (~47 KB) | Integración con CFS: `walt_select_task_rq_fair` (hook vendor), `walt_find_energy_efficient_cpu`, `walt_find_best_target`, `walt_compute_energy`, `create_util_to_cost`, fastpaths, MVP task. |
| `kernel/sched/walt/cpufreq_walt.c` (~47 KB) | Gobernador `walt`: `waltgov_next_freq_shared`, `get_next_freq`, `walt_map_util_freq`, `waltgov_walt_adjust`, `waltgov_update_freq`, sysfs de tunables. |
| `kernel/sched/walt/walt_lb.c` (~31 KB) | Load balancing WALT (`walt_find_busiest_queue`, `walt_newidle_balance`, `walt_active_load_balance`, migración por energía en balance). |
| `kernel/sched/walt/walt_rt.c` (~12 KB) | Hook `select_task_rq_rt` para tareas RT. |
| `kernel/sched/walt/pipeline.c` (~30 KB) | “Pipeline” de tareas top-app/UI: detección de tareas pesadas, fijación temporal a CPUs preferidas, sincronización de frecuencia CPU grande↔prime. |
| `kernel/sched/walt/smart_freq.c` (~25 KB) | `smart_freq`: límites de frecuencia por IPC/razones (legacy), usado por el gobernador. |
| `kernel/sched/walt/boost.c`, `input-boost.c`, `core_ctl.c`, `walt_halt.c`, `sysctl.c`, `walt_config.c`, `fixup.c`, `sched_avg.c`, `penalty.c` (solo `yupei`), `walt_cycles.c`, `cpufreq cycle counter drivers` | Boosts, input boost, hotplug asistido, pausa/halt de CPUs (térmica y otros clientes), tablas sysctl, defaults por SoC, fixups de contabilidad, penalización de tareas (yield/CamSched). |
| `kernel/sched/walt/walt.h` (~50 KB) | `walt_task_struct`, `walt_rq`, `walt_sched_cluster`, `walt_related_thread_group`, flags `WALT_CPUFREQ_*`, `CPUFREQ_REASON_*`, bits `MIUI_POWER_ENHANCE_*`. |
| `kernel/sched/walt/trace.h` (~68 KB) | Todos los `TRACE_EVENT` (p.ej. `sched_compute_energy`, `waltgov_next_freq`, `sched_load_to_gov`, `sched_update_task_ravg`). |

### 1.2 Integración con el scheduler genérico

- **No hay parches dispersos en `fair.c`**: en el árbol descargado `kernel/sched/fair.c` (6.6.144) no contiene la cadena `walt`. WALT se engancha mediante **vendor hooks de Android GKI**:
  - `register_trace_android_rvh_select_task_rq_fair(walt_select_task_rq_fair, NULL)` en `walt_cfs.c:1593` **[YUPEI-SRC]**.
  - `register_trace_android_rvh_select_task_rq_rt(walt_select_task_rq_rt, ...)` en `walt_rt.c:429`.
  - Hooks `android_vh_*`/`android_rvh_*` para tick, enqueue/dequeue, `nohz`, `is_cpu_allowed`, `cpu_idle_enter/exit`, `task_fork`, `sched_exit`, etc. (ver `walt.c`, `walt_cfs.c`, `walt_halt.c`, `walt_lb.c`).
- El estado WALT por tarea se almacena en **`p->android_vendor_data1`** (`struct walt_task_struct *wts`), no en `task_struct` upstream (`walt.h:620+`).
- Estado por CPU en `DEFINE_PER_CPU(struct walt_rq, walt_rq)` (`EXPORT_PER_CPU_SYMBOL_GPL`).
- `CONFIG_SCHED_WALT` compila el submódulo; en el dispositivo `sched_walt` aparece como módulo cargado (`/sys/module/sched_walt`, `holders` con `mist`, `rtg`, `vip_sched`, `socinfo`, `xr_qs`, `xr_qi`, `plat_common`) **[OBS]**. `/proc/config.gz` del dispositivo **no muestra** `CONFIG_SCHED_WALT` (probablemente fragmento vendor no exportado); el sysfs confirma que está activo **[OBS]**.
- `CONFIG_HZ=250`, `CONFIG_PREEMPT=y`, `CONFIG_UCLAMP_TASK=y`, `CONFIG_UCLAMP_TASK_GROUP=y`, `CONFIG_UCLAMP_BUCKETS_COUNT=20`, `CONFIG_SCHED_MC=y`, `CONFIG_SCHED_SMT` no, `CONFIG_ENERGY_MODEL=y`, `CONFIG_NO_HZ=y` **[OBS]**.

### 1.3 Estructuras clave **[YUPEI-SRC]**

```c
struct walt_task_struct {          // walt.h; en p->android_vendor_data1
    u64 mark_start;                // inicio del tramo no contabilizado
    u32 sum, demand;               // tiempo escalado en ventana actual / última
    u16 demand_scaled;             // demanda normalizada 0..1024
    u16 pred_demand_scaled;        // demanda predicha (buckets)
    u32 curr_window, prev_window;  // tiempo ejecutado en ventana actual/prev
    u32 prev_window_cpu[NR_CPUS];  // reparto por CPU (para PRS/energía)
    u16 sum_history[RAVG_HIST_SIZE];   // historial de demanda
    u16 sum_history_util[RAVG_HIST_SIZE];
    u8  buckets[NUM_BUSY_BUCKETS], ...; u16 bucket_bitmask;
    u64 cpu_cycles, last_cycle_update;
    struct walt_related_thread_group *grp;
    unsigned long flags;           // WALT_LOW_LATENCY_*, WALT_LRB_PIPELINE_BIT, ...
    int yield_state; ...
};

struct walt_rq {                   // per-CPU
    struct walt_sched_cluster *cluster;
    u64 window_start;
    u32 prev_window_size;
    u64 curr_runnable_sum, prev_runnable_sum;      // busy time escalado
    u64 nt_curr_runnable_sum, nt_prev_runnable_sum;
    struct group_cpu_time grp_time;                // por cgroup
    u64 avg_irqload, prev_irq_time;
    struct walt_sched_stats walt_stats;            // cumulative_runnable_avg_scaled, pred_demands_sum_scaled, nr_big_tasks...
    unsigned long uclamp_limit[UCLAMP_CNT];
    struct task_struct *ed_task;                   // early detection
    u64 lrb_pipeline_start_time;
    ...
};

struct walt_sched_cluster {
    struct cpumask cpus; int id;
    unsigned int cur_freq, max_possible_freq, max_freq, walt_internal_freq_limit;
    unsigned long util_to_cost[1024];   // tabla util -> coste EM precalculada
    struct smart_freq_cluster_info *smart_freq_info;
    int8_t sibling_cluster;
    u64 aggr_grp_load;
    ...
};
```

Constantes relevantes: `DEFAULT_SCHED_RAVG_WINDOW = 16.000.000 ns` (16 ms; si `HZ_300` sería ~16.666 ms), `MAX_SCHED_RAVG_WINDOW = 1 s`, ventanas alternativas 8/12/16/20/32 ms, `NUM_TRACKED_WINDOWS=2`, `NUM_LOAD_INDICES=1000`, `MAX_CLUSTERS` (hasta 5 en `penalty.c`), `WALT_NR_CPUS` (8) **[YUPEI-SRC]**.

---

## 2. Ventana temporal RAVG

### 2.1 Mecánica de ventana **[YUPEI-SRC]**

- Cada `walt_rq` tiene `window_start` y `prev_window_size`. La ventana global se fija con `sched_ravg_window` (por defecto **16 ms**) y `sysctl_sched_ravg_window_nr_ticks` (tics de `HZ/62.5`; con `HZ=250` son 4 ticks) **[INF a partir de walt_config.c]**.
- Existen dos ventanas deslizantes en paralelo (`NUM_TRACKED_WINDOWS=2`, `curr/prev`): los eventos de tarea (`TASK_WAKE`, `PICK_NEXT_TASK`, `PUT_PREV_TASK`, `TASK_MIGRATE`, `TASK_UPDATE`, `IRQ_UPDATE`) se contabilizan contra `window_start`; al cambiar la ventana se hace *rollover*.
- **Escalado de tiempo:** `scale_exec_time(delta, rq, wts)` convierte tiempo de pared en tiempo escalado por frecuencia/capacidad:
  `delta_scaled = delta * (freq_actual / freq_max) * (capacidad_orig / 1024)` (aprox.; el código usa `cpu_cur_freq` y `arch_scale_cpu_capacity` / `scale_cpu`). Se suma en `wts->sum`, limitado a `sched_ravg_window` (`add_to_task_demand`, `walt.c:2334+`).
- `scale_time_to_util(time)` convierte tiempo escalado (0..window) a utilización 0..1024 (`(time * 1024) / window`) y `scale_util_to_time()` al revés (`walt.c:2134+`).
- Al finalizar una ventana, `update_history(rq, p, runtime, nr_full_windows, event)` inserta la muestra en `sum_history[]` / `sum_history_util[]`, actualiza `demand` según `sysctl_sched_window_stats_policy`:
  - `WINDOW_STATS_RECENT` (última), `WINDOW_STATS_MAX`, `WINDOW_STATS_MAX_RECENT_AVG`, `WINDOW_STATS_AVG`. Default en `walt_config.c`: **`WINDOW_STATS_MAX_RECENT_AVG`** = máx(última, media reciente) para sobrerreaccionar ante picos **[YUPEI-SRC]**.
- **Rollover de CPU:** `rollover_cpu_window()`/`update_window_start()` ejecutan la rotación al inicio de ventana o por `walt_irq_work_rollover`; agregan `curr_runnable_sum -> prev_runnable_sum` y `curr -> prev` en `wts`, y alimentan `update_all_clusters_stats()` (utilización por clúster `cstats_util_pct[]`, `sched_get_cluster_util_pct`). `sched_get_nr_running_avg()` integra `nr_running`/`big_tasks`/`trailblazer` por ventana para usuarios como perfmgr/HAL **[YUPEI-SRC]**.
- Los **top tasks** se mantienen en `top_tasks[curr/prev][1000]` + bitmap, con índice `load_to_index(load) = load * (1000/window)`; `top_task_load(rq)` devuelve la carga de la tarea más pesada de la ventana previa y el gobernador la usa como suelo (`freq_policy_load`) **[YUPEI-SRC]**.

### 2.2 Pseudocódigo del accounting de demanda **[YUPEI-SRC, walt.c:2334-2470, 1473-1530]**

```text
update_task_demand(p, rq, event, wallclock):
    wts = p->walt; ws = rq->walt.window_start
    if not account_busy_for_task_demand(rq, p, event):
        if mark_start < ws: update_history(p, wts->sum, 1, event)
        return 0
    if mark_start >= ws:                       # evento dentro de una ventana
        return add_to_task_demand(p, wallclock - mark_start)
    # cruza >= 2 ventanas:
    delta = ws - mark_start
    n = delta / window_size
    ws0 = ws - n * window_size
    runtime = add_to_task_demand(p, ws0 - mark_start)
    update_history(p, wts->sum, 1, event)
    if n:
        sc = scale_exec_time(window_size)
        update_history(p, sc, n, event)
        runtime += n * sc
    runtime += add_to_task_demand(p, wallclock - ws)
    return runtime

add_to_task_demand(p, delta):
    delta = scale_exec_time(delta)             # por freq/capacidad de la CPU
    wts->sum = min(wts->sum + delta, window)
    return delta
```

`account_busy_for_task_demand` determina qué eventos cuentan: `TASK_WAKE` no; `PICK_NEXT_TASK`/`TASK_MIGRATE` solo si `SCHED_ACCOUNT_WAIT_TIME`; la primera tarea que sale del idle en `PICK_NEXT_TASK` no cuenta; `TASK_UPDATE` solo si `rq->curr == p` o `p` está encolada y `SCHED_ACCOUNT_WAIT_TIME`. Variables de compilación relevantes: `SCHED_FREQ_ACCOUNT_WAIT_TIME`, `SCHED_ACCOUNT_WAIT_TIME` **[YUPEI-SRC]**.

### 2.3 Observación en el dispositivo

- El listado `/proc/sys/walt` muestra `sched_ravg_window_nr_ticks`, `sched_window_stats_policy`, `sched_task_unfilter_period`, `sched_util_busy_hyst_*`, etc. **[OBS]**; **sus valores están denegados** a `shell` (`Permission denied`), por lo que no se puede confirmar si Xiaomi cambió la ventana a 8/12/16 ms o la política en runtime. Los defaults de `yupei-w-oss` son 16 ms / `MAX_RECENT_AVG`.

---

## 3. Predicción de carga futura (`pred_demand`)

### 3.1 Algoritmo de buckets **[YUPEI-SRC, walt.c:1330-1530]**

- `NUM_BUSY_BUCKETS` (16) buckets sobre la utilización normalizada 0..1023; `busy_to_bucket(u) = min(u >> (10-4), 15)`, con el bucket 0 fusionado con el 1.
- Cada tarea tiene `buckets[16]` (contadores u8 con saturación) y `bucket_bitmask`. En cada ventana completa, `bucket_increase(buckets, mask, idx)`:
  - buckete actual: `+= INC_STEP` (o `INC_STEP_BIG` si el contador ya era consistente);
  - resto: `-= DEC_STEP` hasta 0 (decaimiento exponencial por ventana).
- `get_pred_busy(p, start, runtime_scaled, bitmask)`:
  1. Si la tarea es nueva (`is_new_task(p)`), devuelve `runtime_scaled` sin predecir.
  2. Busca el primer bucket ocupado ≥ bucket actual (`ffs(mask >> start)`).
  3. Si no hay buckets superiores, predice `runtime_scaled`.
  4. Si hay, busca en `sum_history_util[]` la muestra más reciente dentro de ese bucket; si no existe, usa el punto medio del bucket; devuelve `max(runtime_scaled, ret)`.
- `update_task_pred_demand(rq,p,event)` solo **sube** `pred_demand_scaled` si `curr_window_scaled > pred_demand_scaled`, y actualiza `pred_demands_sum_scaled` en `walt_rq` (`fixup_walt_sched_stats_common`). La predicción se aplica en `update_task_pred_demand` tras cada evento contable.
- En el rollover se recalcula `pred_demand_scaled` de cada tarea y se actualiza `wrq->walt_stats.pred_demands_sum_scaled`.

### 3.2 Uso de la predicción

- El gobernador `walt` recibe `walt_load.pl = pred_demands_sum_scaled` y `nl = nt_prev_runnable_sum` (carga “new task” no filtrada). Con `tunables->pl = true` (conservative PL) compara `util` con `pl` y, si `sysctl_sched_conservative_pl` está activo, usa `mod_freq = fmax * pl / capacity` para el clúster (`cpufreq_walt.c`, `get_next_freq`, `waltgov_walt_adjust`).
- `find_energy_efficient_cpu`/`walt_find_best_target` usan `task_util(p)` (demanda actual escalada) y `wts->pred_demand` indirectamente a través de `cpu_util_next_walt_prs` (PRS = `predicted runnable sum`): en `cpu_util_next_walt_prs`, si `wts->prev_window` existe resta `prev_window_cpu[cpu]` y suma `prev_window` en el destino; si no, suma `wts->demand` (o `demand_scaled` en la variante usada por `walt_pd_compute_energy`: `prs[cpu]` + `wts->demand`). **[YUPEI-SRC, walt_cfs.c:593-656, 768-800]**
- Trazado disponible: `sched_update_pred_demand`, `sched_update_task_ravg`, `sched_update_history`, `walt_overutilized` **[OBS: nombres en tracefs]**.

---

## 4. Topología, capacidades 569/852/792/1024 y selección de CPU/clúster

### 4.1 Construcción de clústeres **[YUPEI-SRC, walt.c:2976-3350]**

- `walt_get_possible_siblings(cpuid, &cluster_cpus)` agrupa CPUs por `topology` (en este SoC: `{0,1}`, `{2,3,4}`, `{5,6}`, `{7}`) y `walt_update_cluster_topology()` crea `walt_sched_cluster` por grupo, asigna `id` 0..3 alineado con `cpufreq_policy`, guarda `max_possible_freq`, `max_freq` y `cur_freq`, y rellena `cpu_array[i][j]` (matriz de ordenación de clústeres usada por selección de CPU) con `build_cpu_array()`.
- Las capacidades **no se inventan en WALT**: se leen de `arch_scale_cpu_capacity(cpu)` / `capacity_orig_of(cpu)`, que el kernel obtiene del **Energy Model / tabla de capacidades del DT** (en este dispositivo **[OBS]**: cpu0-1=569, cpu2-4=852, cpu5-6=792, cpu7=1024). WALT las usa en:
  - `scale_exec_time()` (normaliza tiempo por capacidad y frecuencia) **[INF directa del código]**;
  - `cpu_util_freq_walt()` y `walt_pd_compute_energy()` (`scale_time_to_util`, `scale_cpu`);
  - `walt_em_cpu_energy()`: `scale_cpu = arch_scale_cpu_capacity(cpu)` para mapear `util` a frecuencia;
  - `walt_get_indicies()`/`task_demand_fits()` para decidir el clúster mínimo que aloja la tarea;
  - `arch_update_thermal_pressure()` (OBS: `dcvsh_freq_limit` por CPU en sysfs) reduce la capacidad efectiva por térmica.
- **[OBS]** `/sys/devices/system/cpu/cpu*/cpu_capacity` coincide exactamente con 569/852/792/1024; `core_id`/`cluster_id` observados: clúster 0={0,1}, 1={2,3,4}, 2={5,6}, 3={7}. En `walt_config.c` de `yupei-w-oss`, `socinfo_get_id_string()` ajusta defaults por SoC `sun` (SM8735) **[YUPEI-SRC]**.

### 4.2 Flujo de selección al despertar

1. **Wakeup** de la tarea → scheduler core (`try_to_wake_up` → `select_task_rq`) invoca el vendor hook `android_rvh_select_task_rq_fair`; WALT registra **`walt_select_task_rq_fair`** (`walt_cfs.c:1121`, `:1593`). Para RT existe `walt_select_task_rq_rt`.
2. `walt_select_task_rq_fair` llama a **`walt_find_energy_efficient_cpu(p, prev_cpu, sync, sibling_count_hint)`** (`walt_cfs.c:873+`) y escribe `*target_cpu`.
3. Dentro de `walt_find_energy_efficient_cpu`:
   - **Atajos tempranos:**
     - `walt_is_many_wakeup(sibling_count_hint)` (≥ `sysctl_sched_many_wakeup_threshold`, default 1000) y `prev_cpu` permitido → devolver `prev_cpu`.
     - **Pipeline** activo y la tarea actual de la CPU de pipeline es low-latency → asigna `pipeline_cpu` / restringe; si no, `best_energy_cpu = pipeline_cpu` y sale.
     - **Yield fastpath**: si `wts->yield_state >= MAX_YIELD_CNT_PER_TASK_THR` y `prev_cpu` es válido/idle → `prev_cpu`.
     - **Sync hint** (`sysctl_sched_sync_hint_enable`, default 1): si la tarea que despierta es RTG o `need_idle`, y el clúster de la CPU actual no tiene sibling → `best_energy_cpu = cpu`.
     - **`walt_find_best_target()`** calcula `candidates`, `first_cpu`, `order_index`, `end_index`, `fastpath`, `prs[]` (utilización predicha por CPU) y `force_energy_eval`. Determina si hace falta evaluar energía (`energy_eval_needed`); con `per_task_boost` alto, `full_throttle_boost`, `uclamp_boosted`, `SCHED_BOOST_ON_BIG`, tarea RTG/trailblazer o `task_boost_policy` se salta la evaluación y va directo al clúster mínimo/ordenado.
   - **Fastpaths de energía:** si `fastpath == CLUSTER_PACKING_FASTPATH` y `!force_energy_eval` → `first_cpu`; si hay tarea idle, `prev_cpu` o `max_spare_cpu` cumple, devuelve sin calcular EM; si `energy_eval_needed == false` y sin `force` → elige `max_spare_cpu` por capacidad sobrante (`capacity_spare_of`).
   - **Evaluación energética** (ver §5): calcula `walt_compute_energy(p, dst_cpu, pd, candidates, prs, &output)` para `prev_cpu` y para cada CPU candidata en los PD (performance domains) relevantes, y elige el mínimo. En empate usa `select_cpu_same_energy(cpu, best, prev_cpu)` (prefiere `prev_cpu`/más capacidad según reglas).
   - **Margen de histéresis energética:** si el destino no está idle o su `idle_exit_latency > 1`, y `best_energy_cpu != prev_cpu`, solo migra si `prev_energy - best_energy > prev_energy >> 5` (**~3.125 % de ahorro mínimo**); además comprueba `check_for_higher_capacity(prev_cpu, start_cpu)` (`walt_cfs.c` líneas ~1100-1120) **[YUPEI-SRC]**.
   - **`walt_get_idle_exit_latency()`** / `wake_to_idle()` (`wts->wake_up_idle` o tarea actual) favorecen despertar en CPU idle barata.
4. El resultado se usa como `target_cpu` del `rq`; la tarea se encola y WALT contabiliza `TASK_WAKE`/`PICK_NEXT_TASK` en `walt_update_task_ravg`.
5. En paralelo, **balanceo de carga** (`walt_lb.c`) usa `walt_find_busiest_queue`, `walt_newidle_balance` y migración por energía (`walt_find_energy_efficient_cpu(p, prev_cpu, 0, 1)` en `walt_lb.c:726`) para tareas ya encoladas; `sysctl_sched_skip_sp_newly_idle_lb` (default 1) evita lb en newly idle.

### 4.3 Diagrama de despertar → CPU → frecuencia

```text
 try_to_wake_up()
   └─ select_task_rq_fair
        └─ android_rvh_select_task_rq_fair  ──► walt_select_task_rq_fair()   [walt_cfs.c:1121]
             ├─ many_wakeup? → prev_cpu
             ├─ pipeline / sync / uclamp / boost checks
             ├─ walt_find_best_target()  → order_index, candidates, prs[], fastpath
             ├─ energy_eval_needed? → max_spare_cpu / first_cpu
             └─ walt_compute_energy() por PD (prev_cpu vs candidatos)
                  └─ walt_pd_compute_energy(): suma util actual + PRS
                       └─ walt_em_cpu_energy(): cost = util_to_cost[max_util+25%]; energy = cost*sum_util
             → mejor CPU con margen > prev_energy>>5
   └─ enqueue_task_fair → walt hooks → walt_update_task_ravg(event=TASK_WAKE)
        └─ contabilidad sum/curr_window/buckets/pred_demand
   └─ tick / rollover → update_cpu_busy_time → prev_runnable_sum
        └─ cpufreq update (WALT_CPUFREQ_ROLLOVER_BIT) → waltgov_update_freq()
             └─ cpu_util_freq_walt() = util(freq_policy_load(prev_runnable_sum, top_task, grp, ...))
                  └─ waltgov_next_freq_shared(): max util de la política + ajustes (boost/rtg/pl/nl)
                       └─ walt_map_util_freq(): util→freq para cpu con capacidad `cap`
                            └─ get_next_freq(): rtg_boost/hispeed/adaptive/smart_freq/caps/uclamp
                                 └─ cpufreq_driver_fast_switch() → qcom-cpufreq-hw: writel(index, perf_state)
```

---

## 5. Coste energético de una migración, `sched_compute_energy` y EM

### 5.1 Tabla `util_to_cost` **[YUPEI-SRC, walt_cfs.c:16-70]**

- `create_util_to_cost()` recorre los `perf_domain` (`rd->pd`) y, para cada `em_perf_domain`, rellena `cluster->util_to_cost[1024]`:
  - `fmax = em_table->state[nr_perf_states-1].frequency`, `scale_cpu = arch_scale_cpu_capacity(cpu)`.
  - Para cada `util` 0..1023: `f = fmax * util / scale_cpu`; busca el primer estado EM con `ps->frequency >= f` y guarda `ps->cost` (coste = potencia·fmax/(freq·capacidad) según EM estándar).
- `get_util_to_cost(cpu, util)` devuelve `cluster->util_to_cost[util]`; **si `cpu == 0` y `util > sysctl_em_inflate_thres`**, multiplica el coste por `sysctl_em_inflate_pct / 100` (defaults en `walt_config.c`: `em_inflate_pct=100` (sin efecto), `em_inflate_thres=1024`). Es un “inflado” del coste del clúster 0 para desincentivar migraciones a él bajo cierta carga; Xiaomi/Qualcomm pueden cambiarlo por sysctl en runtime **[INF directa; valores runtime ? ]**.
- En el dispositivo los nodos `/proc/sys/walt/sched_em_inflate_pct` y `sched_em_inflate_thres` existen **[OBS]**; sus valores no son legibles sin root.

### 5.2 `walt_em_cpu_energy()` **[YUPEI-SRC, walt_cfs.c:669-760]**

```c
cpu = cpumask_first(pd->cpus);
scale_cpu = arch_scale_cpu_capacity(cpu);
max_util = max_util + (max_util >> 2);                  // +25% ≈ margen TARGET_LOAD 80%
max_util = max(max_util, arch_scale_freq_capacity(cpu)*scale_cpu >> SCHED_CAPACITY_SHIFT);
if (max_util >= 1024) max_util = 1023;
cost = get_util_to_cost(cpu, max_util);
return cost * sum_util;                                 // energía relativa del PD
```

- `sum_util = Σ_{cpu∈pd∩online} cpu_util_next_walt(cpu, p, dst_cpu)`, con:
  - `util = wrq->walt_stats.cumulative_runnable_avg_scaled`;
  - si `p` está encolada y `task_cpu(p)==cpu` y `dst_cpu!=cpu`, resta `task_util(p)`;
  - si `dst_cpu==cpu`, suma `task_util(p)` (encolada o no);
  - clip a `capacity_orig_of(cpu)`.
- `max_util` se calcula con `cpu_util_next_walt_prs()` sobre `prs[]` (predicción por CPU), que suma/resta `wts->prev_window`, `prev_window_cpu[cpu]` o `wts->demand` según si el movimiento es intra-clúster; luego `scale_time_to_util(max_util)`.
- `walt_pd_compute_energy()` recorre el `perf_domain_span(pd)` (CPUs del clúster/PD) y llama a `walt_em_cpu_energy`; `walt_compute_energy()` suma los PD que intersectan `candidates` o contienen `task_cpu(p)`.
- El resultado es una **energía relativa en unidades de coste×utilización** (no julios); sirve para comparar destinos. `sched_compute_energy` (trace event) expone `pid, comm, util, prev_cpu, prev_energy, eval_cpu, eval_energy, best_energy_cpu, best_energy`, primer CPU y arrays `s0..s2` (sum_util), `m0..m2` (max_util), `c0..c2` (cost) por PD (hasta 3 clústeres en el evento) **[YUPEI-SRC, trace.h:1061-1110]**.

### 5.3 Cómo se usan las capacidades en la decisión

- Las capacidades 569/852/792/1024 determinan `task_demand_fits(p, dst_cpu)` (`walt_cfs.c:86`): una tarea con `task_util(p)` (escalado a 1024) no cabe en un clúster si supera su capacidad o si su `util` no deja margen (`sched_capacity_margin_up/down`, ~1078/1205 en `walt_cfs.c:52-64` para early up/down; `sysctl_sched_capacity_margin_up_pct=95`, `down_pct=85` en `walt_config.c`).
- `order_index` empieza en 0 (clúster 0, 569) y sube hasta que `task_demand_fits` o llega al máximo; `cpu_util_freq_walt` y `walt_em_cpu_energy` normalizan `util` contra `capacity_orig_of(cpu)` para mapear a frecuencia.
- El clúster X4 (1024) solo se usa cuando la demanda no cabe en los anteriores o por boost/rtg/uclamp/pipeline; los A720 de 3.01 GHz (852) y 2.8 GHz (792) se ordenan por capacidad y `cur_freq` en `cpu_array`.

---

## 6. Gobernador `walt`

### 6.1 Cálculo de utilización por CPU/clúster **[YUPEI-SRC, walt.c:616-865, cpufreq_walt.c]**

- `freq_policy_load(rq, reason)` parte de `wrq->prev_runnable_sum` (tiempo busy escalado de la ventana previa) + `grp_time.prev_runnable_sum` (o `aggr_grp_load` si `sched_freq_aggr_en`), y toma el **máximo** con:
  - `task_load(ksoftirqd)` si ksoftirqd está running;
  - `top_task_load(rq)` (tarea más pesada de la ventana);
  - `sched_user_hint` (si el clúster aloja top-app y `sched_freq_aggr_en` no está);
  - `ed_task` → `load *= (100 + sysctl_ed_boost_pct)/100` (early detection);
  - `lrb_pipeline_start_time` → `load *= (100 + sysctl_pipeline_busy_boost_pct)/100`;
  - `walt_rotation_enabled` o `trailblazer` → `load = window` (frecuencia máxima forzada).
- `__cpu_util_freq_walt` hace `util = scale_time_to_util(load)` limitado a `capacity_orig_of(cpu)`; guarda `walt_load {nl, pl, ws, rtgb_active, ed_active, trailblazer_state}`.
- `cpu_util_freq_walt` añade:
  - **load sync** (`enable_load_sync`, pipeline): si está activo, sincroniza la utilización de clústeres “other” vs “prime” con `PIPELINE_SYNC_VAL(first, second, pct)` y tablas `load_sync_*` (`other_sync_pct()`, `prime_sync_pct()`), de modo que el prime no se queda atrás cuando el clúster grande está cargado (y viceversa);
  - **asym_cap_sibling_cpus**: si hay clústeres de capacidad asimétrica, toma el máximo de utilización de los hermanos (para SoCs con A5xx; en `sun` el mask parece vacío por defecto **[INF]**).
- `waltgov_calc_avg_cap()` calcula `avg_cap` a partir de los ciclos/frecuencia media de la ventana (`curr_cycles / window`), usada por `hispeed_load` (default 90) y `hispeed_cond_util`.

### 6.2 `waltgov_next_freq_shared()` y `get_next_freq()` **[YUPEI-SRC, cpufreq_walt.c:275-690]**

Pseudocódigo de `get_next_freq` (versión `onyx`; `yupei` añade `target_loads`/`find_target_boost` que en `onyx` se eliminaron):

```text
next_freq(policy, util, max):
  thermal_isolated_now = cpus_halted_by_client(policy->related_cpus, PAUSE_THERMAL)
  if SoC thermal_halt_low_freq && thermal_isolated_now: freq = min_freq; goto out
  raw_freq = walt_map_util_freq(util, policy, max, driving_cpu)
  mod  = raw_freq
  if rtg_boost_flag:  mod = max(mod, tunables->rtg_boost_freq)   # para CPUs con flag
  if hispeed_flag:    mod = max(mod, tunables->hispeed_freq)
  if conservative_pl: mod = max(mod, fmax * walt_load.pl / cap)
  freq = mod
  if trailblazer_state && freq < trailblazer_floor_freq[cluster->id]: freq = floor
  if adaptive_high_freq && !skip(partial_halt&&state1):
       freq = clamp_adaptive(freq, level1, low, high)   # fuerza mínimos escalonados
  freq = get_smart_freq_limit(freq, ...)
  freq = min(freq, freq_cap[HIGH_PERF_CAP][cluster])
  freq = min(freq, freq_cap[PARTIAL_HALT_CAP][cluster])
  if uclamp active: reason |= UCLAMP
  if freq == cached_raw && !need_freq_update: return 0
  final = cpufreq_driver_resolve_freq(policy, freq)
  return waltgov_update_next_freq(...) ? final : 0
```

- **`walt_map_util_freq(util, policy, cap, cpu)`** (`cpufreq_walt.c:256`): `fmax = policy->cpuinfo.max_freq`, `util_boost_factor = fmax + fmax/4` (equivalente a asumir TARGET_LOAD 80 %), zona de inflado opcional `zone_util[MAX_ZONES]` (threshold→inflate_factor, sysfs `zone_max_util_pct`), y `freq = util * util_boost_factor / cap` (con `util = min(1024, util)`); el resultado se redondea con `cpufreq_driver_resolve_freq` a la OPP más cercana por encima.
- **`waltgov_walt_adjust`** por cada CPU de la política:
  - si `rtg_boost` activo y CPU no parcialmente halted → marca `rtg_boost_flag`;
  - `is_hiload = cpu_util >= avg_cap * hispeed_load/100`; si hiload y no es migración inter-clúster → `hispeed_flag`; si además `nl >= 75 % cpu_util` → usa `max` (NWD boost);
  - PL: si `tunables->pl`, o bien `conservative_pl_flag` (con `sysctl_sched_conservative_pl`) o bien `max(util, pl)` con reason `PL_BIT`;
  - aplica **`uclamp_rq_util_with(rq, util, NULL)`** y `util = max(min_util, util)`; `min_util` es el `util` previo (para no bajar tras uclamp).
- `waltgov_next_freq_shared` recorre todas las CPUs de la política, aplica `boost` (porcentaje entero `tunables->boost`: `util *= (boost+100)/100`) a `util` y `nl`, toma el máximo entre CPUs, llama `waltgov_walt_adjust` y finalmente `get_next_freq`.
- **Ratelimits y fast switch:** `up_rate_limit_us`, `down_rate_limit_us`, `min_rate_limit_ns`; si `policy->fast_switch_enabled` llama `cpufreq_driver_fast_switch()` (en `qcom-cpufreq-hw` escribe el índice en `reg_perf_state`), si no, `irq_work` + kthread. `waltgov_update_freq` se dispara por flags de WALT: `WALT_CPUFREQ_ROLLOVER_BIT` (nueva ventana), `CONTINUE`, `IC_MIGRATION` (fin de migración inter-clúster), `PL`, `EARLY_DET`, `BOOST_UPDATE`, `ASYM_FIX`, `SHARED_RAIL`, `TRAILBLAZER`, `SMART_FREQ`, `UCLAMP`, `PIPELINE_BUSY` **[YUPEI-SRC, walt.h:497-508]**.
- **UCLAMP:** además de `uclamp_rq_util_with`, el driver WALT consulta `wrq->uclamp_limit[UCLAMP_MIN/MAX]` para marcar razón; los cgroups `cpuctl` del dispositivo exponen `cpu.uclamp.min/max/latency_sensitive` **[OBS]**. `sysctl_sched_min_task_util_for_uclamp` (default 51) decide cuándo una tarea pequeña con uclamp recibe tratamiento de boost; `is_uclamp_boosted` en `walt_get_indicies` salta la evaluación energética y sube `order_index` **[YUPEI-SRC]**.

### 6.3 Boosts, histéresis y migración

- **`sched_boost`** (`boost.c`): tipos `NO_BOOST`, `FULL_THROTTLE_BOOST`, `CONSERVATIVE_BOOST`, `RESTRAINED_BOOST`, `STORAGE_BOOST`, `BALANCE_BOOST` (nombres en código); `sched_set_boost(type)` activa/desactiva flags globales que cambian `walt_get_indicies`, `task_demand_fits`, `walt_lb`, y pueden fijar `sched_boost_type` para `walt_find_best_target`. Expuesto en `/proc/sys/walt/sched_boost` **[OBS nombre]**.
- **Input boost** (`input-boost.c`): `sysctl_input_boost_ms` (default 40 ms en `walt_config.c`), `sysctl_input_boost_freq[cpu]`, `sysctl_sched_boost_on_input`, versiones powerkey/volkey; un notifier de input programa un delayed work que aplica `walt_boost`/frecuencia mínima temporal por CPU y la retira al expirar. En el dispositivo existe `/proc/sys/walt/input_boost/*` **[OBS]**.
- **RTG (related thread groups):** `struct walt_related_thread_group` con `rtg_boost_freq`, `preferred_cluster`, `sched_group_id`; tareas del mismo grupo se colocan juntas y reciben `rtg_boost` (frecuencia mínima `rtg_boost_freq`, límites de capacidad, `set_preferred_cluster`).
- **Colocation y histéresis:** `sched_coloc_downmigrate_ns`, `sched_coloc_busy_hyst_*`, `sched_busy_hyst`, `sched_util_busy_hyst_*`, `sched_hyst_min_coloc_ns`; temporizadores hrtimer (`busy_hyst_end_time`) que retrasan la bajada/migración cuando la CPU estuvo ocupada hace poco. Defaults `yupei`: `coloc_busy_hyst_enable_cpus=112` (0b1110000: cpu4-6), `util_busy_hyst_enable_cpus=255`, `coloc_busy_hyst_max_ms=5000`, `hyst_min_coloc_ns=80 ms`, por CPU `coloc_hyst=39 ms / 10 %`, `util_hyst=5 ms / 15 %` **[YUPEI-SRC walt_config.c]**.
- **Pipeline:** `sched_pipeline_cpus` (máscara), `sched_pipeline_special` (PID), `sched_pipeline_util_thres`, `sched_pipeline_busy_boost_pct`, `sched_pipeline_rearrange_delay_ms` (defaults `{100, 4}`), `sched_single_thread_pipeline`, `sched_pipeline_*pin_thres*`; `pipeline.c` identifica la tarea más pesada de top-app, la fija a un clúster preferido y reordena tareas para que la UI no migre entre clústeres; `enable_load_sync()` sincroniza frecuencias grande↔prime. Todos esos nodos aparecen en `/proc/sys/walt` del dispositivo **[OBS]**.
- **Core_ctl / halt:** `core_ctl.c` hotplug asistido (en el dispositivo `enable=0`, `max_cpus=2`, `min_cpus=1`, `active_cpus=2`, `need_cpus=2` **[OBS]**); `walt_halt.c` implementa `walt_pause_cpus()`/`walt_start_cpus()` (cliente `PAUSE_THERMAL` usado por el gobernador en `get_next_freq`), `cpu_halt_mask`/`cpu_partial_halt_mask`, y hooks `get_nohz_timer_target`, `rto_next_cpu`, `is_cpu_allowed` para mantener IRQs/timers en CPUs no halted.
- **Smart freq:** `smart_freq.c` define `default_freq_config[cluster]` con `smart_freq_ipc_participation_mask` y `legacy_reason_config` (razones: boost, sustained high util, big task count, trailblazer, SBT, pipeline FPS 60/90/120, thermal rotation) → `get_smart_freq_limit()` en el gobernador; `sched_cluster/status` expuesto por sysctl `sched_smart_freq_dump_*` **[YUPEI-SRC]**.

---

## 7. Modificaciones específicas de Xiaomi **[YUPEI-SRC]**

Búsqueda de marcas `MIUI ADD`/`MIUI_ADD` en `kernel/sched/walt/` de `yupei-w-oss` (29 coincidencias en 5 archivos):

| Archivo | Modificación |
|---------|--------------|
| `walt_config.c` | Declara `miui_power_enhance` (“Task_Attribute_Sched”) y lo inicializa a 0. |
| `walt.h` | Define bits `MIUI_POWER_ENHANCE_TRAILBLAZER` (BIT0), `IPC` (BIT1), `CLUSTER_PACKING` (BIT2), `MIUI_POWER_ENHANCE_HISPEED` (BIT3), `MIUI_POWER_DOMAIN_OPT` (BIT4), `AUDIO_PACKING` (BIT5) y macros `miui_power_enhance_feat*`; modificado `walt_get_packing_cpu()` (walt.h:1337): con `CLUSTER_PACKING`, en clústeres no-prime elige el segundo CPU del clúster si `task_util(p) >= sysctl_sched_idle_enough_clust[cluster]/2` y el segundo está permitido y menos cargado, favoreciendo empaquetar dos tareas pequeñas en lugar de abrir otro clúster. |
| `sysctl.c` | `sys_miui_power_enhance_handler`: al escribir `sys_miui_power_enhance`, si `TRAILBLAZER` está activo limpia `WALT_FEAT_TRAILBLAZER_BIT` de `debugfs_walt_features` (lo desactiva); si `IPC` está activo reprograma los umbrales de frecuencia `sysctl_ipc_freq_levels_cluster1[]` para el clúster prime (p.ej. 2.841.600 / 3.513.600 / 4.100.000 / 4.200.000 / INT_MAX) con `sched_smart_freq_level_update_by_cluser()`; si no, aplica los valores por defecto (3.513.600 / 3.800.000 / 4.100.000 …). |
| `smart_freq.c` | Añade `sched_smart_freq_level_update_by_cluser()` (actualiza `default_freq_config[cluster].legacy_reason_config[NO_REASON].freq_allowed` e `ipc_reason_config[]`, activa `IPC_PARTICIPATION`) — usado por el handler anterior. |
| `walt.c` | Bajo `#ifdef CONFIG_MI_CAM_WALT` (“Camera_CamSched”): hook `register_micam_cpu_cycles_calibration_hook()` aplicado en `walt_update_task_ravg` sobre `cycles_delta` para calibrar el contador de ciclos durante cámara. |
| `penalty.c` (solo `yupei-w-oss`; eliminado en `onyx` 6.6.144) | Módulo `sched-penalty` (Qualcomm 2023) con hooks de `sched_yield`/sueño de tareas clave (`pstatus[MAX_KEY_TASK]`, `frame_time_ns`, `penalty_headroom`, `sysctl_penalty_debug`, `yield_total`), orientado a detectar/yield de tareas de render. |

**Diferencias de versión `yupei` (6.6.57) → `onyx` (6.6.144)** (no implican que el dispositivo 6.6.118 tenga exactamente una u otra):
- `onyx` elimina `target_loads` y `find_target_boost()` del gobernador (`waltgov_tunables` y `waltgov_walt_adjust`) — es decir, en `yupei` el gobernador **infla util** con una tabla `target_loads` configurable y `util = max(util* (100+boost)/100, min_util)`; en `onyx` eso ya no está.
- `onyx` añade `pipeline_swap_util_th`, elimina `sysctl_sched_storage_boost_disable` y `miui_power_enhance` (los bits MIUI ya no aparecen en `onyx/kernel/sched/walt/walt.h`), y elimina `penalty.c`.
- `onyx` añade `autogroup.c`, `build_policy.c` y otros cambios de base Android 6.6.144; `walt_halt.c`, `walt_cfs.c`, `walt_lb.c`, `sysctl.c`, `walt.c`, `trace.h` tienen cambios sustanciales (+421/−779 en total).
- Conclusión: **Xiaomi mantiene parches propios en WALT (`miui_power_enhance`, `smart_freq` IPC thresholds, packing, CamSched)** en la base 6.6.57; la versión exacta del dispositivo (6.6.118) no está publicada, así que no se puede afirmar qué subconjunto está presente sin root/dump del kernel. En runtime el nodo `/proc/sys/walt/sys_miui_power_enhance` **existe en el dispositivo** **[OBS]**, lo que confirma que el parche Xiaomi está presente en el kernel 6.6.118.

---

## 8. Dependencias, interfaces y verificación pendiente

- **Kernel:** `CONFIG_SCHED_WALT`, `CONFIG_ENERGY_MODEL`, `CONFIG_UCLAMP_TASK(_GROUP)`, `CONFIG_SCHED_MC`, `CONFIG_NO_HZ`, vendor hooks GKI (`android_rvh_*`), `CONFIG_CPU_FREQ` + `qcom-cpufreq-hw`, `CONFIG_CPU_IDLE` + `qcom-cpu-lpm` (WALT expone `sched_lpm_disallowed_time()` usado por el governor idle, `sched_avg.c:361`).
- **Firmware:** el EM y las capacidades provienen de DT/firmware registrado por drivers (`qcom-cpufreq-hw`, OPP/EM); WALT en sí no habla con firmware salvo por el driver cpufreq y los cycle counters (`walt-cpufreq-cycle-cntr`, `walt-gclk-cycle-counter` **[OBS]**).
- **Android/userspace:** los valores sysctl se fijan en init/`perfmgr`/HAL; el dispositivo tiene los nodos pero `shell` no puede leer ni escribir. `perfmgr`, `msm_performance`, `poweropt`, `miperf2`, `uniperf` y la HAL `power` son los clientes probables de `sched_boost`, `sched_upmigrate/downmigrate`, `sched_pipeline*`, `input_boost`, `sched_user_hint`, `sys_miui_power_enhance`, `sched_em_inflate_*`, `sched_coloc_*` **[INF]**.
- **Verificación con root:** leer todos `/proc/sys/walt/*`; activar trazado `schedwalt/*` (`sched_compute_energy`, `waltgov_next_freq`, `sched_update_task_ravg`, `sched_find_best_target`, `sched_load_to_gov`, `walt_overutilized`, `update_cpu_capacity`); volcar `/sys/kernel/debug/energy_model`; medir con cargas 1/2/3/8 hilos y pantalla apagada; comparar valores antes/después de escribir `sys_miui_power_enhance` y `sched_boost`; leer `walt_config` real vía `/proc/kallsyms`/`/dev/mem` no necesario — basta sysctl y trazas.
- **Reutilización:** el código WALT/`waltgov`/`walt_cfs.c`/`pipeline.c` es GPL y está en árboles Xiaomi públicos; para Arch Linux ARM se podría portar como parche de scheduler sobre 6.6 LTS (requiere `CONFIG_SCHED_WALT`, `sched.h` vendor data o campo propio, hooks equivalentes en `select_task_rq_fair`/`enqueue`/`tick`, y el EM/OPP de `qcom-cpufreq-hw`). No es upstream; el esfuerzo de portabilidad es alto (detallado en `YUPEI_GOVERNOR_REUSE_FEASIBILITY.md`). Sin Android, WALT **sigue funcionando** en kernel: los valores por defecto de `walt_config.c` aplican; se pierde el ajuste dinámico de sysctl que hacían los servicios Android/HAL. La parte de `sched_compute_energy` necesita `CONFIG_ENERGY_MODEL` y un EM real poblado (en Arch habría que aportarlo por DT/EM estático o driver).
