# YUPEI_KMI_BREAKAGE_MATRIX — Matriz experimental de ruptura KMI por opción de kernel

**Dispositivo:** Xiaomi Pad 8 (`yupei`, SM8735P), HyperOS `OS4.0.2.0.XPZMIXM`, kernel `6.6.118-android15-8-g0908354dac1b-ab16143355-4k` (fuente `kernel/common` commit `0908354dac1b8a65a215da1ca0c9c78dcd83014f`).
**Base:** baseline reconstruido y verificado en `YUPEI_KMI_BASELINE.md` (`checked 852 stock modules against 4268 exported symbols: OK`).
**Regla:** no se falsificaron CRC, no se desactivó `MODVERSIONS`, no se forzó la carga de módulos y no se flasheó nada.

---

## 1. Metodología

1. Árbol de salida incremental `out-baseline` (baseline ya compilado: `vmlinux`, `Module.symvers` con 4 268 exports, `abi_symbollist.raw` de 5 555 símbolos importados por los 852 `.ko` stock).
2. Para cada punto se parte **siempre de `analysis/baseline.config`** (no del punto anterior), se activa la opción con `scripts/config --enable`, se ejecuta `olddefconfig` y se compila `vmlinux` con `ARCH=arm64 LLVM=1 LLVM_IAS=1 -j$(nproc)`.
3. Por punto se guarda:
   - `config.diff` frente al baseline (incluye efectos colaterales de Kconfig, p. ej. `IPC_NS` autoactivado),
   - `build.log`, `Module.symvers`,
   - `crc_diff.json`: símbolos cuyo CRC cambia / se añade / se elimina respecto al baseline, con **módulos stock importadores** de cada símbolo,
   - `layouts.txt`: `pahole -C` de 17 estructuras KMI (`task_struct`, `nsproxy`, `pid`, `pid_namespace`, `ipc_namespace`, `user_namespace`, `cred`, `css_set`, `cgroup`, `cgroup_subsys_state`, `net`, `sk_buff`, `netns_nftables`, `upid`, `ns_common`, `mnt_namespace`, `cgroup_subsys`),
   - `vmlinux.BTF` (sección `.BTF` extraída).
4. Los `stock_importers` del JSON cubren los 403 módulos de `/vendor_dlkm`; para este informe se calculó además el impacto sobre los **852** módulos stock (403 `/vendor_dlkm` + 449 del ramdisk de `vendor_boot_b`).

### 1.1 Puntos compilados y tiempos

El 16-dic se ejecutaron los tres primeros puntos con `-j3`; el proceso se interrumpió a mitad de `POSIX_MQUEUE` (21:55) y se reanudó a las 22:10 con lógica de reanudación y `-j4` (`nproc`). Tiempos aproximados por punto (del log de arranques de `matrix.log`):

| Punto | Opción activada | Tiempo aprox. |
|---|---|---:|
| Baseline | — | 45 min 16 s |
| `PID_NS` | `CONFIG_PID_NS=y` | ~33 min |
| `USER_NS` | `CONFIG_USER_NS=y` | ~42 min |
| `SYSVIPC` | `CONFIG_SYSVIPC=y` (+ `SYSVIPC_SYSCTL`, `SYSVIPC_COMPAT`, `IPC_NS=y`) | ~42 min |
| `POSIX_MQUEUE` | `CONFIG_POSIX_MQUEUE=y` (+ `POSIX_MQUEUE_SYSCTL=y`, `IPC_NS=y`) | ~51 min |
| `CGROUP_PIDS` | `CONFIG_CGROUP_PIDS=y` | ~29 min |
| `CGROUP_DEVICE` | `CONFIG_CGROUP_DEVICE=y` | ~30 min |
| `NF_TABLES` | `CONFIG_NF_TABLES=y` (y subopciones visibles `*_NFT_*` quedan en `n`) | ~42 min |
| `COMBINED` | las 7 anteriores juntas | ~59 min |

> Nota: la línea de `/usr/bin/time` del script quedó mal colocada (se ejecutó sin `make`), por lo que los `build.log` no llevan `ELAPSED/MAXRSS`; los tiempos son la diferencia entre las marcas `##########` de `matrix.log` (y fecha de ficheros de salida).

### 1.2 Diferencias de configuración observadas (efectos Kconfig)

```diff
# PID_NS
- # CONFIG_PID_NS is not set
+ CONFIG_PID_NS=y

# USER_NS
- # CONFIG_USER_NS is not set
+ CONFIG_USER_NS=y

# SYSVIPC
- # CONFIG_SYSVIPC is not set
+ CONFIG_SYSVIPC=y
+ CONFIG_SYSVIPC_SYSCTL=y
+ CONFIG_SYSVIPC_COMPAT=y
+ CONFIG_IPC_NS=y

# POSIX_MQUEUE
- # CONFIG_POSIX_MQUEUE is not set
+ CONFIG_POSIX_MQUEUE=y
+ CONFIG_POSIX_MQUEUE_SYSCTL=y
+ CONFIG_IPC_NS=y

# CGROUP_PIDS / CGROUP_DEVICE
+ CONFIG_CGROUP_PIDS=y     /     + CONFIG_CGROUP_DEVICE=y

# NF_TABLES
- # CONFIG_NF_TABLES is not set
+ CONFIG_NF_TABLES=y
+ # CONFIG_NF_TABLES_INET is not set   (nuevas visibles en n)
+ # CONFIG_NF_TABLES_NETDEV is not set
+ # CONFIG_NFT_NUMGEN is not set ... (solo aparecen por olddefconfig)
```

Punto clave: `CONFIG_IPC_NS` no existe en la config baseline (depende de `SYSVIPC || POSIX_MQUEUE`); con cualquiera de los dos se activa por defecto a `=y`.

---

## 2. Resultados globales: CRC

| Punto | Exports baseline | Exports opción | CRCs cambiados | Símbolos nuevos | Símbolos eliminados | Módulos stock afectados (de 852) |
|---|---:|---:|---:|---:|---:|---:|
| `PID_NS` | 4 268 | 4 268 | **0** | 0 | 0 | **0** (vendor 0/403, ramdisk 0/449) |
| `USER_NS` | 4 268 | 4 274 | **0** | **6** | 0 | **0** |
| `SYSVIPC` | 4 268 | 4 268 | **2 857** | 0 | 0 | **852/852** (403/403 + 449/449) |
| `POSIX_MQUEUE` (+`IPC_NS`) | 4 268 | 4 268 | **0** | 0 | 0 | **0** |
| `CGROUP_PIDS` | 4 268 | 4 268 | **1 556** | 0 | 0 | **716/852** (343/403 + 373/449) |
| `CGROUP_DEVICE` | 4 268 | 4 268 | **1 556** | 0 | 0 | **716/852** (343/403 + 373/449) |
| `NF_TABLES` | 4 268 | 4 268 | **727** | 0 | 0 | **579/852** (279/403 + 300/449) |
| `COMBINED` | 4 268 | 4 274 | **2 857** | **6** (los de `USER_NS`) | 0 | **852/852** |

Lecturas importantes:

- **`PID_NS`, `USER_NS` y `POSIX_MQUEUE` (+`IPC_NS`) son CRC-neutrales**: el `Module.symvers` de `PID_NS` y `POSIX_MQUEUE` es idéntico al baseline en CRC y conjunto de símbolos. `USER_NS` añade 6 exportaciones nuevas (`make_kgid`, `make_kuid`, `from_kgid`, `from_kgid_munged`, `from_kuid`, `from_kuid_munged`) que en baseline eran `static inline`; ningún CRC existente cambia.
- **`SYSVIPC` cambia 2 857 de 4 268 exports (67 %)** y afecta a **todos** los módulos stock (los tres módulos de `/vendor_dlkm` no afectados por importadores directos en el JSON sí resultan afectados al incluir el ramdisk en el cómputo global: 852/852).
- **`CGROUP_PIDS` y `CGROUP_DEVICE` producen exactamente el mismo conjunto de 1 556 CRCs cambiados** (ambos incrementan `CGROUP_SUBSYS_COUNT` en 1; el conjunto de símbolos que ven `struct css_set`/`struct cgroup` crece en uno y los CRC de los tipos cambian), afectando a 716/852 módulos.
- **`NF_TABLES` cambia 727 CRCs** (579/852 módulos), mucho menos que `CGROUP_*` porque el único tipo alterado en los headers visibles a prototipos exportados es `struct net`.
- **`COMBINED`: 2 857 CRCs cambiados + 6 exports nuevos.** Empíricamente el conjunto de CRCs cambiados en `COMBINED` es **exactamente igual** al de `SYSVIPC` (`2857 == 2857`, diferencia de conjuntos vacía en ambos sentidos); además los conjuntos de `CGROUP_PIDS` (1 556) y `NF_TABLES` (727) son **subconjuntos** del de `SYSVIPC`. Es decir, la unión de los puntos individuales es 2 857 y `COMBINED` la reproduce exactamente (los tipos afectados por cgroup/net ya estaban incluidos en el cierre de tipos de `task_struct` que hashea `genksyms`). No hay interacciones inesperadas entre opciones a nivel CRC.
- `COMBINED` sí refleja en layout la superposición real de las tres familias de cambios (ver §3), confirmando que la compilación combinada aplicó todas las opciones.

---

## 3. Resultados globales: layout (`pahole`)

Comparativa de tamaños de las 17 estructuras volcadas (solo se listan las que cambian; el resto son idénticas al baseline):

| Struct | Baseline | `PID_NS` | `USER_NS` | `SYSVIPC` | `POSIX_MQUEUE` | `CGROUP_PIDS` | `CGROUP_DEVICE` | `NF_TABLES` | `COMBINED` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `task_struct` | 4800 | 4800 | 4800 | 4800* | 4800 | 4800 | 4800 | 4800 | 4800* |
| `css_set` | 424 | 424 | 424 | 424 | 424 | **448** | **448** | 424 | **472** |
| `cgroup` | 1920 | 1920 | 1920 | 1920 | 1920 | **1984** | **1984** | 1920 | **1984** |
| `net` | 4160 | 4160 | 4160 | 4160 | 4160 | 4160 | 4160 | 4160* | 4160* |
| `sk_buff` | 240 | 240 | 240 | 240 | 240 | 240 | 240 | 240 | 240 |
| `ipc_namespace` | 1272 | 1272 | 1272 | 1272 | 1272 | 1272 | 1272 | 1272 | 1272 |
| `pid_namespace` | 136 | 136 | 136 | 136 | 136 | 136 | 136 | 136 | 136 |
| `user_namespace` | 656 | 656 | 656 | 656 | 656 | 656 | 656 | 656 | 656 |
| `cred` | 184 | 184 | 184 | 184 | 184 | 184 | 184 | 184 | 184 |
| `netns_nftables` | — | — | — | — | — | — | — | **16** | **16** |

(*) **Tamaño igual, offsets NO iguales**: ver abajo. Un tamaño idéntico no implica compatibilidad de layout.

### 3.1 `SYSVIPC` — `task_struct`: +24 bytes de desplazamiento

Con `CONFIG_SYSVIPC=y` aparecen dos campos nuevos a continuación de `comm`:

```
baseline:  comm[16] @2096, nameidata @2112, [padding 16 B], last_switch_count @2120, last_switch_time @2128, ...
SYSVIPC:   comm[16] @2096, nameidata @2112, sysvsem @2120 (8 B), sysvshm @2128 (16 B),
           last_switch_count @2144 (+24), last_switch_time @2152 (+24), fs @2160 (+24),
           files @2168 (+24), io_uring @2176 (+24), ...
```

- Campos desplazados: todo lo que sigue a `nameidata` (entre ellos `last_switch_count`, `last_switch_time`, `fs`, `files`, `io_uring`, `thread` y los `android_kabi_reserved*`).
- El `sizeof(task_struct)` sigue siendo 4800 (había hueco/relleno al final, pero los **offsets** de los campos existentes cambian +24 B).
- `sysvsem` (`struct sysv_sem`, 8 B, un puntero) y `sysvshm` (`struct sysv_shm`, 16 B, `list_head`) se insertan entre `nameidata` y los campos siguientes.
- Esto es una **incompatibilidad real de layout** además de CRC: cualquier módulo stock que acceda a `current->...` con offsets compilados para `SYSVIPC=n` leería campos equivocados. No se debe activar `SYSVIPC` sin reubicar esos campos (ver `YUPEI_KABI_PRESERVATION.md`).

### 3.2 `CGROUP_PIDS` / `CGROUP_DEVICE` — `css_set` y `cgroup`: arrays que crecen

`CGROUP_SUBSYS_COUNT` pasa de 7 a 8 en cada punto (y a 9 en `COMBINED`):

- `struct css_set`: `subsys[7]` (56 B) y `e_cset_node[7]` (112 B) → crecen +8 B y +16 B; tamaño **424 → 448** (+24). Se desplazan `refcount` (56→64), `dom_cset` (64→72), `dfl_cgrp` (72→80), `nr_tasks`, `tasks`, etc. (+8 B a partir del final del array `subsys`).
- `struct cgroup`: `subsys[7]` y `e_csets[7]` → tamaño **1920 → 1984** (+64); se desplazan `root` (784→792), `cset_links` (792→800), `e_csets` (808→816), `dom_cgrp` (920→944), `old_dom_cgrp` (928→952), `rstat_cpu` (936→960), etc. (desplazamientos de +8/+24 B según tramo).
- En `COMBINED`: `css_set` **424 → 472** (+48) y `cgroup` **1920 → 1984** (+64), coherente con +2 subsistemas.
- No es solo CRC: es **ruptura de layout** en estructuras usadas por muchos módulos stock (716/852 afectados por CRC; cualquier módulo que reciba `struct cgroup *` o `struct css_set *` de kernel Space usa offsets). `cgroup-defs.h` tiene un `ANDROID_BACKPORT_USE_ARRAY` en `struct cgroup_root`, pero **no** cubre los arrays de `css_set`/`cgroup`.

### 3.3 `NF_TABLES` — `struct net`: campo nuevo que desplaza +16 B

Con `CONFIG_NF_TABLES=y` se añade `struct netns_nftables nft;` (tamaño 16 B: `u8 gencursor` + `ANDROID_KABI_RESERVE(1)` u64) dentro de `struct net`:

```
baseline:  nf @2384 (224), ct @2608 (216), wext_nlevents @2824 (24), gen @2848 (8), bpf @2856 (64) ...
NF_TABLES: nf @2384 (224), ct @2608 (216), nft @2824 (16),
           wext_nlevents @2840 (+16), gen @2864 (+16), bpf @2872 (+16), ...
```

- `sizeof(struct net)` sigue siendo 4160 (había relleno al final), pero **todos los campos desde `wext_nlevents` en adelante se desplazan +16 B**.
- **`sk_buff` NO cambia** en `NF_TABLES`: `nf_trace` ya estaba presente en baseline en el mismo bit (`131:2`) porque la condición del header es `#if IS_ENABLED(CONFIG_NETFILTER_XT_TARGET_TRACE) || IS_ENABLED(CONFIG_NF_TABLES)` y el baseline tiene `CONFIG_NETFILTER_XT_TARGET_TRACE=y`. Tampoco cambia su CRC por este motivo.
- `struct netns_nftables` (16 B) solo es nuevo en `NF_TABLES` (no existe en baseline).
- `struct net` no tiene `ANDROID_KABI_RESERVE`, pero `struct netns_nf` (siempre presente en baseline, dentro de `net`) sí tiene `ANDROID_KABI_RESERVE(1)` libre; además el estado principal de nftables ya vive en `net_generic(net, nf_tables_net_id)`, y solo el `u8 gencursor` se accede vía `net->nft.gencursor` (4 sitios de código). Eso hace viable una mitigación KABI limpia (ver `YUPEI_KABI_PRESERVATION.md`).

### 3.4 Estructuras sin cambios en ningún punto

`nsproxy`, `pid`, `pid_namespace`, `ipc_namespace`, `user_namespace`, `cred`, `upid`, `ns_common`, `mnt_namespace`, `cgroup_subsys_state`, `cgroup_subsys` y `sk_buff` mantienen tamaño en los 8 puntos. En particular:

- `POSIX_MQUEUE` **no cambia `ipc_namespace`** (los campos `mq_*` ya son incondicionales en `include/linux/ipc_namespace.h`): 0 CRC y 0 layout.
- `USER_NS` no cambia `user_namespace` ni `cred` (los campos ya existen incondicionalmente).
- `PID_NS` no cambia `pid_namespace` ni `pid`.

---

## 4. Clasificación: CRC vs layout vs semántica

La matriz mide **CRC** (genksyms/`Module.symvers`) y **layout** (`pahole` sobre DWARF del `vmlinux` real). La **semántica** de módulos precompilados no se puede medir solo con esto; se razona a partir de los headers (inlines) y se documenta como riesgo residual.

| Opción | ¿CRC roto? | ¿Layout roto? | ¿Riesgo semántico en módulos stock? | Veredicto |
|---|---|---|---|---|
| `PID_NS` | No (0) | No (0) | Bajo: con `PID_NS=n`, `get_pid_ns()`/`put_pid_ns()` son inlines no-op/identidad; un módulo precompilado que las llamara no incrementaría refcount de un `pid_namespace` no-init. Los drivers vendor rara vez gestionan `pid_namespace`; efecto nulo si no las usan | **Activable directamente** |
| `USER_NS` | No (0; +6 exports nuevos) | No (0) | Bajo-medio: `make_kuid`/`from_kuid`/etc. y `current_user_ns()` cambian de inline a función real; los módulos stock compilados con `USER_NS=n` tienen la versión inline (identidad/`&init_user_ns`). Para `init_user_ns` el mapeo es identidad, así que solo habría discrepancia si un módulo opera con `kuid_t` de un `user_namespace` hijo (contenedores rootless/userns). No afecta a Docker root sobre init userns | **Activable** (userns no necesario para Docker root; útil para rootless/LXC) |
| `POSIX_MQUEUE` + `IPC_NS` | No (0) | No (0) | Bajo: `mq_init_ns`/`get_ipc_ns`/`put_ipc_ns` inlines no-op/identidad en módulos con config n; módulos vendor no gestionan `ipc_namespace` | **Activable directamente** |
| `SYSVIPC` + `IPC_NS` | **Sí (2 857; 852/852 módulos)** | **Sí** (`task_struct` +24 B a partir de `last_switch_count`/`fs`/`files`…) | Además de layout, los inlines `shm_init_task`/`exit_shm`/etc. cambian; pero el problema dominante es layout | **No activar sin reubicación KABI** (estrategia en `YUPEI_KABI_PRESERVATION.md`) |
| `CGROUP_PIDS` | **Sí (1 556; 716/852)** | **Sí** (`css_set` 424→448, `cgroup` 1920→1984; arrays `[CGROUP_SUBSYS_COUNT]`) | Layout roto para cualquier módulo que reciba `cgroup*`/`css_set*`; no hay reserva KABI que lo absorba | **Evitar** (opcional; Docker no lo necesita si no se fija `--pids-limit`) |
| `CGROUP_DEVICE` | **Sí (1 556; 716/852)** | **Sí** (+mismo `CGROUP_SUBSYS_COUNT`) | Igual que `CGROUP_PIDS` | **Evitar**; alternativa cgroup v2 eBPF (`CONFIG_CGROUP_BPF=y` ya presente) |
| `NF_TABLES` | **Sí (727; 579/852)** | **Sí** (`struct net`: campos desde `wext_nlevents` +16 B; `sk_buff` NO cambia) | Layout roto solo por `net->nft`; el resto de nftables usa `net_generic` | **Evitable** (iptables-legacy) o **mitigable** con reserva de `netns_nf` (ver `YUPEI_KABI_PRESERVATION.md`) |
| `COMBINED` | **Sí (2 857 = unión exacta; +6 exports)** | **Sí** (task_struct +24, css_set 472, cgroup 1984, net +16) | Suma de los anteriores | Confirma que no hay interacciones ocultas |

### 4.1 Por qué “CRC distinto” no equivale a “imposible”

- Un CRC distinto significa que el `genksyms` de la opción vio una definición de tipo distinta para algún tipo alcanzable por el prototipo exportado. Puede ocurrir **sin** que ningún offset cambie (por ejemplo, añadir campos en huecos de padding o reordenar textos), y puede ocurrir que el layout **sí** cambie (aquí `SYSVIPC`, `CGROUP_*`, `NF_TABLES` cambian offsets reales).
- En esta matriz ambos coinciden en los puntos que rompen (los tres tienen cambio de layout real), pero la solución KABI no consiste en “aceptar el CRC roto” sino en **reescribir la definición de la estructura para que los campos nuevos ocupen reservas existentes (`ANDROID_KABI_RESERVE/USE`), de modo que `__GENKSYMS__` vea el texto original y el compilador coloque los campos en offsets no usados**. Con eso el CRC vuelve a ser idéntico y el layout de los campos existentes no se mueve (detalle en `YUPEI_KABI_PRESERVATION.md`).
- La opción totalmente alternativa es **no activar** la feature y resolverla por otra vía (cgroup v2 + eBPF para devices; iptables-legacy para filtrar; no usar SysV IPC en contenedores).

---

## 5. Conclusión operativa de la matriz

1. **Conjunto KMI-seguro, activable tal cual** (0 CRC, 0 layout, 0 módulos stock afectados):
   - `CONFIG_PID_NS=y`
   - `CONFIG_POSIX_MQUEUE=y` (arrastra `CONFIG_IPC_NS=y` y `POSIX_MQUEUE_SYSCTL=y`)
   - `CONFIG_USER_NS=y` (añade 6 exports, 0 CRC cambiantes; riesgo semántico acotado a userns hijo)
   Este conjunto ya cubre los namespaces que Docker/LXC necesitan (PID, IPC, UTS, NET, MNT + USER opcional).
2. **Evitar tal cual**:
   - `CONFIG_CGROUP_PIDS=y` y `CONFIG_CGROUP_DEVICE=y`: rompen layout de `css_set`/`cgroup` (1 556 CRC, 716/852 módulos) al crecer `CGROUP_SUBSYS_COUNT`; sin reservas KABI en los arrays.
   - `CONFIG_NF_TABLES=y`: rompe `struct net` (+16 B de desplazamiento desde `wext_nlevents`); alternativa sin tocar kernel: `iptables-legacy` (ya compilado en baseline: `CONFIG_IP_NF_IPTABLES=y`, `CONFIG_NETFILTER_XTABLES=y`).
3. **No activar sin parche KABI**:
   - `CONFIG_SYSVIPC=y`: rompe `task_struct` (+24 B) y 2 857 CRCs (852/852 módulos). Estrategia concreta: reubicar `sysvsem` (8 B) y `sysvshm` (16 B) en las reservas libres `android_kabi_reserved2..4` de `task_struct` (56 B libres: slots 2–8; el 1 está ocupado por `dmabuf_info`).
4. **Datos reutilizables**: `/tmp/opencode/kbuild/analysis/matrix/` (por punto: `.config`, `config.diff`, `Module.symvers`, `crc_diff.json`, `layouts.txt`, `vmlinux.BTF`, `build.log`) y `/tmp/opencode/kbuild/analysis/baseline.*`.
