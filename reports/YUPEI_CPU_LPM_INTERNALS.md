# YUPEI_CPU_LPM_INTERNALS — `qcom-cpu-lpm`, `psci_idle` y suspensión

**Dispositivo:** Xiaomi Pad 8 `yupei` (SM8735P, kernel 6.6.118 observado, sin root).
**Fuentes:** **[YUPEI-SRC]** `MiCode/Xiaomi_Kernel_OpenSource` rama `yupei-w-oss` (6.6.57) — `drivers/cpuidle/governors/qcom-lpm.c`, `qcom-lpm.h`, `qcom-lpm-sysfs.c`, `qcom-cluster-lpm.c`, `qcom-simple-lpm.c`, `drivers/cpuidle/cpuidle-psci.c`, `cpuidle-psci-domain.c`, `cpuidle.c`, `governor.c`, `governors/menu.c`, `governors/teo.c`; **[ONYX-SRC]** rama `seventeen` (6.6.144) para diferencias; **[OBS]** `HYPEROS_POWER_ARCHITECTURE.md` y lecturas sysfs del dispositivo; **[INF]** inferencias; **[?]** desconocido.

## 0. Resumen de lo observado en el dispositivo **[OBS]**

- `/sys/devices/system/cpu/cpuidle/current_driver` = **`psci_idle`**; `current_governor` = **`qcom-cpu-lpm`**; disponibles `menu teo qcom-cpu-lpm`.
- `/proc/config.gz`: `CONFIG_CPU_IDLE=y`, `CONFIG_CPU_IDLE_MULTIPLE_DRIVERS=y`, `CONFIG_ARM_PSCI_CPUIDLE=y`, `CONFIG_ARM_PSCI_CPUIDLE_DOMAIN=y`, `CONFIG_CPU_IDLE_GOV_MENU=y`, `CONFIG_CPU_IDLE_GOV_TEO=y`, `CONFIG_CPU_IDLE_GO_LADDER` no, `CONFIG_HZ=250`, `CONFIG_NO_HZ=y`, `CONFIG_PM_GENERIC_DOMAINS` implícito por `ARM_PSCI_CPUIDLE_DOMAIN`, `CONFIG_CPU_IDLE_THERMAL=y`, `CONFIG_DEVFREQ_THERMAL=y`.
- Estados por CPU (nombre, `exit_latency` µs, `target_residency` µs, `usage`, `time` µs; `disable=0`):
  - **cpu0/1 (clúster 0):** `state0 WFI` lat 1 res 1, usage 17.218.705, time 45.022.438.600; `state1 gold-cluster0-c` lat 1500 res 4011, usage 291.730, time 1.670.093.509; `state2 gold-cluster0-c` lat 1600 res 7951, usage 2.085.242, time 74.712.944.644.
  - **cpu2-4 (clúster 1):** `WFI`; `state1 gold-cluster1-c` lat 1500 res 4011, usage 16.372, time 79.722.784; `state2 gold-cluster1-c` lat 1600 res 7951, usage 324.341, time 128.805.315.926.
  - **cpu5/6 (clúster 2):** `WFI`; `state1 gold-cluster2-c` 1500/4011, usage 25.371, time 117.808.895; `state2` 1600/7951, usage 653.918, time 123.890.196.734.
  - **cpu7 (X4):** `WFI`; `state1 gold-plus-c3` lat 1650 res 6230, usage 700, time 2.973.579; `state2 gold-plus-clust` lat 1850 res 7480, usage 86.529, time 132.412.489.285.
- `/sys/devices/system/cpu/qcom_lpm/{cluster-pd,parameters}` existe (lectura de valores no accesible a `shell`).
- `/sys/power/{state,mem_sleep,wakeup_count,wake_lock,wake_unlock,suspend_stats/*}` → **Permission denied** para `shell`; `/sys/kernel/debug` vacío (debugfs no montado/restricted). `/sys/power/` muestra todos los atributos con modo `-?????????`.
- `dumpsys power`: `mWakefulness=Awake`, `mUseAutoSuspend=true`, `mHalAutoSuspendModeEnabled=false`, `mHalInteractiveModeEnabled=true`, último `mLastSleepReason=timeout` (pantalla), `mDozeAfterScreenOff=true`; no hay evidencia directa de tiempo en suspend-to-RAM (`mem`) sin `suspend_stats`/`dmesg` **[?]**.
- Módulos: `qcom_lpm`, `qcom_cpuss_sleep_stats_v4`, `qcom_cpuss_sleep_stats`, `cpuidle`, `cpu_hotplug`; `thermal_pause`; `/proc/modules` **[OBS]**.

---

## 1. Arquitectura de la pila idle

```text
  CPU idle loop (do_idle -> cpuidle_idle_call)
     │
     ├─ cpuidle_governor->select()  ──► qcom-cpu-lpm: lpm_select()
     │      ├─ tick_nohz_get_sleep_length()  → duration_ns hasta próximo timer/evento
     │      ├─ PM QoS: get_cpus_qos(cpumask_of(cpu)) → latency_req (min de todos los CPUs)
     │      ├─ lpm_disallowed(): suspend_in_progress / !cpu_active / sleep_disabled /
     │      │                     duration<0 / sched_lpm_disallowed_time() (WALT bias)
     │      └─ recorre estados de más profundo a más superficial:
     │           deshabilitado, latency_req < exit_latency, target_residency > duration,
     │           predicción (cpu_gov->predicted < target_residency) → siguiente más somero
     ├─ driver->enter() ──► psci_idle (cpuidle-psci.c):  ARM PSCI CPU_SUSPEND vía SMC/HVC
     │      └─ el firmware PSCI (EL3/TZ) decide retención/colapso según el state id y
     │         las condiciones del clúster (power domains).
     ├─ genpd del clúster (ARM_PSCI_CPUIDLE_DOMAIN + qcom-cluster-lpm):
     │      psci_pd_power_off() → PSCI_CPU_SUSPEND del dominio cuando todos los CPUs
     │      del genpd están idle; governor qcom-cluster-lpm decide estado/profundidad.
     └─ salida: lpm_idle_exit() → actualiza historial, cancela timers, traza, lpm_reflect()
```

- **psci_idle** es el driver (`drivers/cpuidle/cpuidle-psci.c` en mainline/Android); los estados provienen de DT (`idle-states`/`domain-idle-states`) que en SM8735 se ven como `WFI` + dos estados de clúster por CPU (en realidad estados de “CPU + clúster” con coordenadas a nivel de clúster). El firmware PSCI/EL3 es quien programa realmente el hardware (PC/rail-pc, retención, apagado de clúster, CPR, etc.).
- **qcom-cpu-lpm** es el *governor* (selección de índice y predicción), **qcom-cluster-lpm** el governor de los PM domains de clúster (genpd notifier + `GENPD_FLAG_MIN_RESIDENCY`), **psci_idle** el driver, y **PSCI/firmware** el ejecutor.

---

## 2. `qcom-cpu-lpm`: predicción y selección

### 2.1 Constantes y estado **[YUPEI-SRC qcom-lpm.h]**

`MAX_LPM_CPUS 8`, `MAXSAMPLES 5`, `PRED_TIMER_ADD 100` (µs), `PRED_PREMATURE_CNT 3`, `PRED_REF_STDDEV 500` (µs), `CLUST_SMPL_INVLD_TIME 40000` (µs), `CLUST_BIAS_TIME_MSEC 10`. `bool sleep_disabled = true` por defecto global (**el estado profundo está deshabilitado hasta que userspace/sysfs lo habilita**), `bool prediction_disabled` global. Por CPU `struct lpm_cpu`: `last_idx`, `next_wakeup`, `predicted`, `history_invalid`, `pred_type`, `lpm_history {mode[5], resi[5], nsamp, samples_idx}`, `ipi_history {interval[5], ...}`, `histtimer`, `biastimer`, `bias`, `ipi_pending`, `cpu_off_invoked`.

### 2.2 Predicción (`cpu_predict` / `find_deviation`, `qcom-lpm.c:180-325`)

1. Si `prediction_disabled` → no predice.
2. Si `history_invalid` (marcada por `histtimer_fn` cuando expiró el timer de predicción durante un estado somero, o al despertar por timer) → invalida predicción y `next_pred_time=0`.
3. Si `duration_ns < min_state->target_residency_ns` (no llega ni al primer estado) → no predice.
4. Si hay menos de `MAXSAMPLES=5` muestras → no predice.
5. **`find_deviation(samples_history, duration_ns)`**:
   - Descarta iterativamente la muestra máxima (`thresh`) y calcula media/desviación típica de las restantes.
   - Acepta la predicción si `(avg > stddev*6 && divisor >= MAXSAMPLES-1)` o `stddev <= PRED_REF_STDDEV (500 µs)`, y si `avg >= duration_ns` o `avg > max_state->target_residency` devuelve 0 (se considera patrón no fiable/insuficiente); si acepta, programa `next_pred_time = now_us + avg` y devuelve `avg`.
6. **`cpu_predict`**:
   - `predicted = find_deviation(lpm_history.resi, duration_ns)` → patrón de residencia (`LPM_PRED_RESIDENCY_PATTERN`).
   - Si no, para cada estado `j≥1` cuenta salidas prematuras (`mode==j && resi < target_residency`); si `count >= 3`, predice la media de esas residencias y marca `LPM_PRED_PREMATURE_EXITS` (limita la profundidad a la que realmente se completó).
   - Si no, `find_deviation(ipi_history.interval, ...)` → patrón de llegada de IPIs (`LPM_PRED_IPI_PATTERN`).
   - `update_cpu_history()`/`process_raw_ctrs` registran en cada salida real (estado, residencia, si fue despertado por timer) y `update_ipi_history()` mide intervalos entre IPIs (hook `trace_ipi_raise`/`trace_ipi_entry`); `ipi_raise()`/`ipi_entry()` marcan `ipi_pending` para forzar WFI si llega una IPI durante la entrada.

### 2.3 Selección de estado (`lpm_select`, `qcom-lpm.c:585-680`)

Pseudocódigo:

```text
lpm_select(drv, dev, stop_tick):
  latency_req = min(cpuidle_governor_latency_req(cpu))  para CPUs del cpumask (µs)
  duration_ns = tick_nohz_get_sleep_length(&delta_tick)  # sueño previsto por el scheduler
  update_cpu_history(cpu_gov)
  if lpm_disallowed(duration_ns, cpu): return 0? (realmente last_idx=0 → WFI)
  for i = state_count-1 .. 1:
      if states_usage[i].disable: reason=DISABLED; continue
      if latency_req < states[i].exit_latency: reason=QOS_UNMET; continue
      if states[i].target_residency_ns > duration_ns: reason=RESIDENCY_UNMET; continue
      if !predict_started: cpu_predict(cpu_gov, duration_ns); predict_started=true
      if predicted && states[i].target_residency > predicted: reason=PRED; continue
      break
  last_idx = i; next_wakeup = now + duration_ns
  if last_idx == state_count-1: cluster_gov_ops->select(cpu_gov)
  if last_idx == 0 && bias: biastimer_start(bias)
  return i
```

- **No hay “modelo de coste” tipo teo/menu** (no resta el overhead de entrada/salida ni usa corrección de intervalos): la decisión es **profundidad máxima que cumple QoS + residencia objetivo + duración prevista + predicción**, con WFI como fallback.
- `lpm_idle_enter()` (hook `android_vh_cpu_idle_enter`): si hay `ipi_pending`, degrada a **state 0 (WFI)**.
- `lpm_idle_exit()`: actualiza historial real, cancela `histtimer`/`biastimer` y traza. `start_prediction_timer()`: si la predicción es menor que `duration_us - max_residency` y `last_idx < last_state`, programa un hrtimer a `min(predicted+100 µs, target_residency[last_idx+1]-1)` para **despertar la CPU antes de entrar en un estado demasiado profundo si el patrón se repite** (misprediction guard); al expirar, `history_invalid=1`; `clear_cpu_predict_history()` se llama desde el governor de clúster cuando APSS entra en sueño profundo.

### 2.4 Condiciones que impiden estados profundos

1. `sleep_disabled == true` (valor inicial; se controla por sysfs `sleep_disabled` en `qcom-lpm-sysfs.c`).
2. `suspend_in_progress` (notifier `PM_SUSPEND_PREPARE`/`PM_POST_SUSPEND` y hook `dpm_suspend_late`/`dpm_resume_early`) → todos los CPUs usan WFI para que el sistema pueda suspender; además `wake_up_if_idle(cpu)`.
3. `!cpu_active(cpu)` (CPU offline/hotplug) → permite idle normal; `!check_cpu_isactive` devuelve false y `lpm_disallowed` retorna false (no bloquea) — cuidado: `if (!check_cpu_isactive) return false;`.
4. `duration_ns < 0` o menor que `target_residency_ns` del estado.
5. `latency_req < exit_latency`: QoS mínimo entre todos los CPUs del mask (`get_cpus_qos`, `PM_QOS_CPU_LATENCY_DEFAULT_VALUE` por defecto); lo fijan drivers (DMA, audio, GPU, etc.) con `pm_qos_update_request`/`cpu_latency_qos`.
6. `state.disable` (sysfs `states_usage[i].disable`).
7. Predicción `predicted` menor que la residencia objetivo (patrón de salidas prematuras/IPI/residencia).
8. **WALT `sched_lpm_disallowed_time(cpu, &bias_time)`** (`sched_avg.c:361`): si la tarea actual/last tiene un “yield/bias” pendiente o wake-up inminente, bloquea el estado y programa `biastimer` (`CLUST_BIAS_TIME_MSEC`=10 ms) para permanecer en WFI; también `walt_halt`/`cpus_halted` puede afectar. En `lpm_disallowed` el bias se guarda en `cpu_gov->bias`.
9. `ipi_pending` en el instante de entrar → degrada a WFI.
10. Térmica: `thermal_pause`/`walt_halt` (CONFIG_CPU_IDLE_THERMAL y cpuidle cooling) pueden deshabilitar estados o pausar CPUs; `qcom_cpuss_sleep_stats_v4` solo mide.

### 2.5 Coordinación de clúster: `qcom-cluster-lpm` y genpd **[YUPEI-SRC qcom-cluster-lpm.c]**

- El driver de PM domains de PSCI (`cpuidle-psci-domain.c`) crea un `generic_pm_domain` por clúster/dominio; el governor del genpd puede ser `qcom-cluster-lpm` (dispositivo `qcom,lpm-cluster-dev`, flags `GENPD_FLAG_MIN_RESIDENCY`). En el dispositivo existe `/sys/devices/system/cpu/qcom_lpm/cluster-pd` **[OBS]**.
- `qcom-cluster-lpm` se registra con `register_cluster_governor_ops()`; `ops->select(cpu_gov)` se llama cuando un CPU elige el estado más profundo, `ops->reflect()` en `lpm_reflect()` tras entrar en un estado >0, y `ops->enable/disable` con el governor.
- `cluster_predict()` usa un historial de 5 muestras (`struct cluster_history {residency, mode, entry_time}`) por clúster:
  - descarta muestras con antigüedad > `samples_invalid_time` (DT `qcom,sample-invalid-time`, default 40000 µs);
  - si el último estado del clúster es más somero que el máximo, predice la media de residencias y fija `restrict_idx` si esa media no alcanza la residencia del estado más profundo;
  - si está en el estado más profundo, cuenta salidas prematuras por estado; con `pred_premature_cnt` (DT `qcom,pred-prem-cnt`) restringe a ese estado o más somero.
- `cluster_power_down()` comprueba QoS agregado (`get_cpus_qos(genpd->cpus)`) contra `power_on_latency_ns` de cada estado y puede rechazar el apagado (`return -1`); programa `histtimer` de predicción y registra `entry_time/entry_idx`; `cluster_power_cb` (genpd notifier) gestiona entrada/salida, y el work/histtimer fuerza salidas tempranas si el patrón de despertar es predecible (ahorro de energía evitando entrar en estados que se abandonan prematuramente).
- `update_cluster_history()` al salir: si el estado entrado fue el más profundo y todos los CPUs posibles del genpd estaban en él, limpia historiales de CPU/clúster (`clear_cpu_predict_history`) — señal de que el sistema/clúster llegó a bajo consumo sostenido.
- Otro governor alternativo en el árbol: `qcom-simple-lpm.c`/`qcom-simple-cluster-lpm.c` (versión reducida sin predicción; no activo aquí **[OBS]**).

### 2.6 Interacción con PSCI y firmware

- `psci_idle` (`cpuidle-psci.c`) implementa `enter_state` llamando a `psci_cpu_suspend_enter(state_id)` (SMC/HVC conducente a `CPU_SUSPEND` de PSCI) con `state_id`/`power_state` provenientes del DT; para estados de clúster, `psci_pd_power_off()` (`cpuidle-psci-domain.c:32`) invoca `psci_cpu_suspend(state->parameter)` sobre el dominio.
- El **kernel** decide *cuándo* y *qué índice*; el **firmware PSCI/EL3 + microcontrolador de recursos (RPMh/ARC, CPUCp, EPSS)** decide *cómo* se materializa el estado (retención, colapso de rail, apagado de clúster, latencias reales, wakeup sources armados) y puede denegar/limitar en función de votos de otros subsistemas (modem, ADSP, CDSP, GPU, DDR).
- En el dispositivo, los nombres `gold-cluster0-c`, `gold-plus-c3`, `gold-plus-clust` y las latencias 1500/1600 µs (A720) vs 1650/1850 µs (X4) provienen de DT/firmware; no hay acceso a los `idle-states` DT desde `shell` **[?]** (se podrían leer de `/sys/firmware/devicetree` si estuviera disponible/permisos; no se verificó).

---

## 3. Diferencias frente a `menu` y `teo` de mainline

| Aspecto | `menu` (mainline) | `teo` (mainline) | `qcom-cpu-lpm` |
|---------|-------------------|------------------|----------------|
| Objetivo | elegir estado con mejor compromiso energía/latencia | maximizar tiempo en estado profundo minimizando mispredictions | elegir estado máximo que cabe en sueño previsto, QoS y patrón histórico, con coordinación de clúster |
| Predictor de sueño | `tick_nohz_get_sleep_length()` + corrección por histograma de intervalos de idle (buckets de duración) | combina próximo timer y “sueño esperado” (hola/sueño profundo), detector de timer fijo | `tick_nohz_get_sleep_length()` + historial de 5 residencias/IPIs con filtro de desviación estándar y salidas prematuras |
| Modelo de coste | tabla `menu_devices` con `exit_latency`, `target_residency`; resta overhead de entrada/salida | usa `target_residency` y tiempo de sueño; distingue despertar por timer vs evento | no resta overhead; aplica QoS y residencia; **hrtimer de predicción** para despertar antes de entrar si el patrón se repite |
| Coordinación de clúster | no (coupled/idle genpd aparte) | no | governor de clúster vía genpd (`qcom-cluster-lpm`) con historial propio, `restrict_idx`, QoS por `power_on_latency_ns`, `next_wakeup` |
| WALT | no | no | `sched_lpm_disallowed_time()` y `bias`/`biastimer` (10 ms) para no dormir si WALT prevé despertar |
| IPIs | no específico | no específico | fuerza WFI si `ipi_pending`; historial de intervalos de IPI |
| Térmica/halt | cooling device estándar | idem | `cpus_halted_by_client(PAUSE_THERMAL)`, `walt_halt`, `thermal_pause`, estados deshabilitables |
| Sysfs propio | no | no | `/sys/devices/system/cpu/cpuidle/...` (+ `qcom-lpm-sysfs.c`: `sleep_disabled`, `prediction_disabled`, por clúster/estado) |
| Suspend | notifier estándar | notificador | `suspend_in_progress` global + fuerza WFI durante `PM_SUSPEND_PREPARE`/`dpm_suspend_late` |

Conclusión: `qcom-cpu-lpm` es un governor **aditivo y específico de Qualcomm** que no reemplaza la lógica de bajo nivel; podría sustituirse por `menu`/`teo` en un kernel sin el parche, pero se perderían predicción de patrones/IPIs, coordinación de clúster y el sesgo WALT (mayor consumo o más salidas prematuras en cargas intermitentes). El estado del dispositivo ya muestra `current_governor=qcom-cpu-lpm` **[OBS]**.

---

## 4. Reparto kernel / firmware / userspace

| Capa | Responsabilidad |
|------|-----------------|
| **Kernel – `psci_idle`** | Driver cpuidle: lee estados DT, construye `cpuidle_driver`, ejecuta `psci_cpu_suspend_enter` con `state_id`; registra el genpd de dominio PSCI. |
| **Kernel – `qcom-cpu-lpm`** | Selección de índice por CPU, QoS, predicción por historial, timers de predicción/bias, hooks IPI/idle, notifier de suspend, sysfs de control. |
| **Kernel – `qcom-cluster-lpm`** | Governor del genpd: predicción/restricción de estados de clúster, notifier de encendido/apagado, `next_wakeup`. |
| **Kernel – WALT** | Provee `sched_lpm_disallowed_time()` (bias/yield) que el governor consulta; también `walt_halt` puede pausar CPUs. |
| **Firmware (PSCI/EL3, TZ, RPMh/CPUCp)** | Ejecuta `CPU_SUSPEND`, decide retención/colapso real de CPU/clúster/rail, latencias efectivas, wakeup IRQ routing, votos de recursos; los nombres/estados y latencias vienen de firmware/DT. |
| **Userspace Android** | Habilita `sleep_disabled=0` vía sysfs (si no, todo queda en WFI/estado somero), ajusta `prediction_disabled`, escribe PM QoS (audio/DMA/display), controla hotplug/halt térmico, y decide la suspensión del sistema (PowerManager → `echo mem > /sys/power/state` con root/HAL). En el dispositivo, `sleep_disabled`/`prediction_disabled` están en sysfs del governor pero **no son legibles para `shell`**; los valores actuales son **[?]** — importante: el default del código es `sleep_disabled=true`, así que alguien (init/HAL con root) debe ponerlo a 0 durante el arranque; verificarlo con root es prioritario. |

---

## 5. Verificación con root y reutilización

- **Leer con root:** `/sys/devices/system/cpu/cpuidle/...` (nodos de `qcom-lpm-sysfs`), `/sys/power/{state,mem_sleep,suspend_stats,wakeup_count}`, `/sys/kernel/debug/wakeup_sources`, `/sys/kernel/debug/pm_genpd/*`, `/sys/kernel/debug/cpuidle*`, `/sys/firmware/devicetree/base/.../idle-states`, `dmesg | grep -iE "cpuidle|psci|lpm|suspend|genpd"`, y `tracefs` eventos `power:cpu_idle`, `qcom_lpm:*`, `cluster_lpm:*`, `ipi:*`, `schedwalt:*`.
- **Medir:** contadores de estado por CPU/clúster antes/después de cargas sintéticas y de forzar `sleep_disabled`/`prediction_disabled`; validar si `state1`/`state2` se usan realmente y su residencia media (`time/usage` actual: cpu0 state2 ≈ 35.8 ms de media; cpu2 state2 ≈ 397 ms; cpu5 ≈ 189 ms; cpu7 ≈ 1.53 s — sesgadas por la captura bajo carga).
- **Reutilización en Arch Linux ARM:** `qcom-cpu-lpm` + `qcom-cluster-lpm` + `psci_idle` son GPL y portables a un kernel 6.6 con DT que declare los `idle-states`/`domain-idle-states` y el nodo `qcom,lpm-cluster-dev`; sin Android, el sysfs del governor sigue existiendo y un script de arranque (systemd/udev) puede poner `sleep_disabled=0` y `prediction_disabled=0` (equivalente a lo que hace el HAL). Si no se porta `qcom-cpu-lpm`, `menu`/`teo` + genpd estándar funcionan con menor sofisticación. El firmware PSCI sigue siendo imprescindible y no se reemplaza.
