# YUPEI_KABI_PRESERVATION — Estrategias de preservación KABI para ampliar el kernel sin romper los módulos vendor

**Contexto:** Xiaomi Pad 8 (`yupei`), kernel GKI `6.6.118-android15-8-g0908354dac1b` (`kernel/common` commit `0908354dac1b8a65a215da1ca0c9c78dcd83014f`), 852 módulos stock (403 `/vendor_dlkm` + 449 ramdisk de `vendor_boot_b`) verificados contra el baseline (`YUPEI_KMI_BASELINE.md`).
**Datos experimentales:** `YUPEI_KMI_BREAKAGE_MATRIX.md` (8 puntos compilados: 0/0, 0, 2857, 0, 1556, 1556, 727 CRCs cambiados).
**Regla:** no se falsifican CRC, no se desactiva `MODVERSIONS`, no se fuerza la carga de módulos. Las técnicas de abajo preservan el contrato ABI real (CRC + offsets + tamaños) y son las que usa el propio Android GKI (`ANDROID_KABI_*`, `__GENKSYMS__`).

---

## 1. Principios: cómo decide `genksyms` y qué rompe a un módulo

Un módulo vendor precompilado contiene en `__versions` el **CRC** de cada símbolo exportado que importa. El kernel solo lo carga si el CRC coincide (`MODVERSIONS`) y su `vermagic` cuadra. Además, en tiempo de ejecución el módulo usa **offsets, tamaños y alineaciones** de las estructuras que el kernel le pasa (o que toca a través de `current`, `struct net *`, etc.) tal como las vio al compilarse con la config stock.

Por tanto hay tres capas que preservar a la vez:

1. **CRC (`genksyms`)**: se calcula expandiendo las declaraciones de tipos visibles en el preprocesado, **sin** layout del compilador. Truco KABI estándar: bajo `#ifdef __GENKSYMS__` se expone la **definición antigua** del tipo (campos `u64 android_kabi_reservedN`), de modo que el CRC no cambia; el compilador real ve la **definición nueva**.
2. **Layout real**: los campos nuevos deben colocarse en **huecos ya reservados** (`ANDROID_KABI_RESERVE`/`USE`) o en memoria auxiliar enlazada por un puntero existente, **sin** insertar/eliminar campos antes de campos que el módulo use. Si se añade un campo en medio de una estructura sin reserva, aunque se engañe a `genksyms`, el módulo lee offsets equivocados → crash/corrupción.
3. **Semántica**: si la opción cambia funciones `static inline` que el módulo vendor incrustó al compilarse (p. ej. `get_pid_ns`, `from_kuid`, `current_user_ns`), el módulo seguirá ejecutando la versión antigua aunque el kernel nuevo tenga otra. Esto no lo detecta ningún CRC; se mitiga analizando el uso, manteniendo `init_user_ns`/`init_pid_ns` como casos identidad, o documentando el riesgo.

### 1.1 Macros `ANDROID_KABI_*` (estado real en este árbol)

`include/linux/android_kabi.h`:

```c
#define _ANDROID_KABI_REPLACE(_orig, _new)   /* !__GENKSYMS__ */ \
    union { _new; struct { _orig; }; \
            _Static_assert(sizeof(struct{_new;}) <= sizeof(struct{_orig;}), ...); \
            _Static_assert(__alignof__(struct{_new;}) <= __alignof__(struct{_orig;}), ...); }
#define _ANDROID_KABI_REPLACE(_orig, _new)   /* __GENKSYMS__ */  _orig

#define _ANDROID_KABI_RESERVE(n)  u64 android_kabi_reserved##n

#define ANDROID_KABI_RESERVE(number)          _ANDROID_KABI_RESERVE(number)
#define ANDROID_KABI_USE(number, _new)        _ANDROID_KABI_REPLACE(_ANDROID_KABI_RESERVE(number), _new)
#define ANDROID_KABI_USE2(number, _new1, _new2)  /* dos campos ≤64 bits en un solo u64 */
#define ANDROID_KABI_BACKPORT_USE(number, _new)  ANDROID_KABI_USE(number, _new)
#define ANDROID_BACKPORT_RESERVE_ARRAY(n, s)   u8 __aligned(8) android_backport_reserved##n[s]
```

Implicaciones prácticas:

- `ANDROID_KABI_USE(n, _new)`: el campo nuevo debe caber en **8 bytes** y tener alineación ≤ 8 (`_Static_assert`). Sustituye al `u64 android_kabi_reservedN` que `genksyms` sigue viendo → CRC estable, offsets existentes intactos.
- `ANDROID_KABI_USE2(n, _a, _b)`: dos campos pequeños en un mismo hueco de 8 B.
- Para campos nuevos > 8 B (como `struct sysv_shm`, 16 B) no sirve `USE`; hay dos opciones: (a) guardar un **puntero** al objeto en un hueco de 8 B y asignarlo dinámicamente, o (b) definir una **macro/unión de 2–3 huecos contiguos** que bajo `__GENKSYMS__` emita exactamente los `u64 android_kabi_reservedN` originales y en compilación real superponga la estructura nueva, con `_Static_assert` de tamaño/alineación. (b) conserva el código que accede directamente a `tsk->campo` (solo cambia la definición de `task_struct`).
- Cuando una opción activa un campo condicional nuevo en una estructura sin reserva (`struct net`), la vía viable es **no añadir el campo**: reubicar su estado en un hueco reservado de una subestructura ya presente (`netns_nf.android_kabi_reserved1`) y adaptar los accesos.

---

## 2. Inventario de reservas KABI en las estructuras implicadas (baseline real)

Volcado `pahole` del baseline (`/tmp/opencode/kbuild/analysis/baseline.layouts.txt`):

| Estructura | Tamaño baseline | Reservas KABI | Detalle / uso |
|---|---:|---|---|
| `task_struct` | 4800 | `ANDROID_KABI_USE(1, struct task_dma_buf_info *dmabuf_info)` + `RESERVE(2..8)` | `dmabuf_info` ocupa offset 3576 y usa el hueco 1 (union con `reserved1`); **2–8 libres**, 7 × 8 B = **56 B**, offsets 3584..3632 (contiguos y alineados a 8) |
| `user_namespace` | 656 | 2 (reservas 1–2) | No afectadas por la opción |
| `sk_buff` | 240 | 8 campos (`android_kabi_reserved*` en `sk_buff` y anidados) | `nf_trace` ya existe en bit 131:2 con baseline |
| `cred` | 184 | 0 | No afectada |
| `nsproxy` | 72 | 0 | No afectada |
| `pid` | 96 | 0 | No afectada |
| `pid_namespace` | 136 | 0 | No afectada |
| `ipc_namespace` | 1272 | 0 | No afectada |
| `css_set` | 424 | 0 | Contiene `subsys[7]` (offset 0), `e_cset_node[7]` (152) |
| `cgroup` | 1920 | 0 | Contiene `subsys[7]` (728), `e_csets[7]` (808) |
| `cgroup_subsys_state` | 232 | 0 | No afectada |
| `net` | 4160 | 0 | No tiene reservas propias |
| `netns_nf` (dentro de `net`) | 224 (offset 2384) | **`ANDROID_KABI_RESERVE(1)`** | `include/net/netns/netfilter.h:38`; u64 libre al final de la estructura |
| `netns_nftables` | inexistente en baseline | 1 | Solo aparece con `NF_TABLES=y` (16 B: `u8 gencursor` + `RESERVE(1)`) |
| `cgroup_root` | — | `ANDROID_BACKPORT_USE_ARRAY(1, ...)` | Precedente de padding ligado a `CGROUP_SUBSYS_COUNT`, pero **solo** en `cgroup_root`, no en `css_set`/`cgroup` |

---

## 3. Estrategias por opción

### 3.1 Opciones ya KMI-seguras: `PID_NS`, `POSIX_MQUEUE` (+`IPC_NS`), `USER_NS`

**No requieren parche KABI.** La matriz demuestra:

- `PID_NS`: 0 CRC cambiados, 0 exports nuevos, 0 layouts alterados.
- `POSIX_MQUEUE`: 0 CRC, 0 exports nuevos, 0 layouts; activa automáticamente `IPC_NS=y` (0 CRC, 0 layout) y `POSIX_MQUEUE_SYSCTL=y`.
- `USER_NS`: 0 CRC cambiados y 0 layouts; añade 6 exports nuevos (`make_kuid`, `make_kgid`, `from_kuid`, `from_kgid`, `from_kuid_munged`, `from_kgid_munged`) que ningún módulo stock importaba (en baseline eran `static inline`). Los módulos stock siguen cargando porque sus CRCs antiguos no cambian; los exports nuevos son aditivos.

**Riesgo semántico residual (documentado, no bloqueante para Docker root):**

| Opción | Inline en headers que cambia con la opción | Comportamiento del módulo stock compilado con `=n` | Impacto real |
|---|---|---|---|
| `PID_NS` | `get_pid_ns()`, `put_pid_ns()` (`include/linux/pid_namespace.h`) pasan de no-op/identidad a `refcount_inc/dec` | El módulo no incrementa/decrementa refcount de `pid_namespace` | Nulo si ningún driver vendor gestiona `pid_namespace` (lo normal); si lo hiciera, riesgo de UAF/leak solo en namespaces no-init. Los módulos no importan `get_pid_ns`/`put_pid_ns` (no hay símbolo: son inline) |
| `USER_NS` | `make_kuid`/`from_kuid`/etc. y `current_user_ns()` (`uidgid.h`, `projid.h`, `cred.h`) pasan de inline identidad a funciones reales | El módulo usa la versión inline (identidad para `kuid_t`, `&init_user_ns`) | Para `init_user_ns` el mapeo es identidad → sin diferencia práctica en Docker root. Solo diferiría si un módulo convierte IDs de un `user_namespace` hijo (userns rootless/LXC no privilegiado) |
| `POSIX_MQUEUE`/`IPC_NS` | `mq_init_ns`, `get_ipc_ns`, `put_ipc_ns`, `copy_ipcs` (`ipc_namespace.h`) | Stubs no-op/identidad | Nulo: código vendor no gestiona `ipc_namespace` |

Recomendación: activar `PID_NS=y`, `POSIX_MQUEUE=y` (→`IPC_NS=y`) y opcionalmente `USER_NS=y`; verificar con `check-kmi.py` (debe dar 0 CRC / 0 vermagic / 0 missing) y documentar el riesgo semántico de `USER_NS` si se usan contenedores con userns.

---

### 3.2 `SYSVIPC`: reubicar `sysvsem`/`sysvshm` en las reservas libres de `task_struct`

**Problema medido:** con `SYSVIPC=y`, `include/linux/sched.h` añade dentro de `task_struct` (entre `nameidata` y los campos siguientes):

```c
#ifdef CONFIG_SYSVIPC
    struct sysv_sem sysvsem;   /* 8 B: struct sem_undo_list *undo_list */
    struct sysv_shm sysvshm;   /* 16 B: struct list_head shm_clist */
#endif
```

Resultado real en la matriz: `sysvsem @2120`, `sysvshm @2128`, y **todo lo que sigue se desplaza +24 B** (`last_switch_count 2120→2144`, `last_switch_time`, `fs 2136→2160`, `files 2144→2168`, `io_uring 2152→2176`, `thread`, reservas KABI…). Aunque `sizeof(task_struct)` sigue 4800 por el relleno final, los offsets cambian → **incompatibilidad de layout** además de **2 857 CRCs cambiados** y **852/852 módulos stock afectados**.

**Estrategia KABI (preserva CRC y offsets):**

1. **Quitar** la inserción condicional en su posición original (entre `nameidata` y el resto) y **no** tocar ningún campo existente. Así, el layout de todos los campos del baseline queda idéntico.
2. **Colocar los campos nuevos en las reservas libres** `android_kabi_reserved2..4` (offsets 3584..3600; el 1 está ocupado por `dmabuf_info`):

   - `sysv_sem` son 8 B, alineación 8 → cabe exacto en el hueco 2 con la macro estándar:
     ```c
     ANDROID_KABI_USE(2, struct sysv_sem sysvsem);
     ```
     Bajo `__GENKSYMS__` sigue siendo `u64 android_kabi_reserved2;` → mismo CRC; en compilación real es una `union` de 8 B con `sysvsem` y el `u64`, y `_Static_assert` valida tamaño/alineación.
   - `sysv_shm` son 16 B (un `list_head`), no cabe en un solo hueco de 8 B. Dos variantes:
     - **(A) Unión de dos huecos contiguos (recomendada, sin cambiar el código que usa `tsk->sysvshm`)** — definir una macro KABI equivalente a `ANDROID_KABI_USE` para 2 posiciones, por ejemplo en `include/linux/android_kabi.h`:
       ```c
       #define _ANDROID_KABI_RESERVE2(n) \
           u64 android_kabi_reserved##n; u64 android_kabi_reserved##(n+1)
       /* __GENKSYMS__: emite _orig2 tal cual (dos u64 con sus nombres) */
       /* !__GENKSYMS__: union { struct { _new; }; struct { _orig2; }; \
            _Static_assert(sizeof(struct{_new;}) <= 16, ...); ... } */
       ```
       y en `task_struct`:
       ```c
       ANDROID_KABI_USE(2, struct sysv_sem sysvsem);
       ANDROID_KABI_USE2SLOTS(3, struct sysv_shm sysvshm);  /* consume 3 y 4 */
       ```
       Bajo `__GENKSYMS__` la expansión es exactamente la del baseline (`u64 android_kabi_reserved3; u64 android_kabi_reserved4;`) → **CRC idéntico**; en layout real `sysvsem` queda en 3584 y `sysvshm` en 3592..3607, ambos dentro de huecos que ningún módulo baseline usa (reservas KABI), y ningún campo existente se mueve.
     - **(B) Puntero + asignación dinámica:** guardar `struct sysv_shm *sysvshm` en `ANDROID_KABI_USE(3, ...)` (8 B) y asignarlo en `copy_process()`/`free_task()`; requiere cambiar los ~19 accesos directos (`include/linux/sched.h`, `include/linux/sched/task.h`, `include/linux/shm.h`, `ipc/shm.c`, `ipc/sem.c`, `kernel/fork.c`, `kernel/kcmp.c`) y añadir asignación/liberación. Más trabajo y riesgo de fuga; solo tiene sentido si se prefiere un puntero.
3. **Verificación obligatoria tras el parche**: recompilar `vmlinux`, `crc_diff.py` contra `analysis/baseline.symvers` (debe dar `changed=0`, `SYSVIPC` + `IPC_NS` + `SYSVIPC_SYSCTL` + `SYSVIPC_COMPAT` activados → 0 cambiados), `struct_dump.sh` comparando offsets de `task_struct` (solo deben aparecer los campos nuevos en 3584/3592 y ningún offset existente movido) y `check-kmi.py` contra los 852 módulos (0 CRC / 0 MISSING / 0 VERMAGIC).

**Nota sobre `sysv_sem`/`sysv_shm` vacíos con `SYSVIPC=n`:** en baseline `include/linux/sem.h`/`shm.h` definen ambas estructuras vacías (`/* empty */`), pero los campos ni siquiera existen en `task_struct`. Con el parche, los módulos stock (compilados con `SYSVIPC=n`) no conocen esos campos y usan los offsets baseline; el kernel nuevo los coloca en reservas que estaban sin usar → offsets de todo lo demás idénticos. El único consumidor de `tsk->sysvsem`/`tsk->sysvshm` es el propio kernel con `CONFIG_SYSVIPC=y`.

**Riesgo semántico residual:** nulo para módulos stock por estos campos (no los referencian); los cambios de código SysV IPC quedan dentro del kernel.

---

### 3.3 `CGROUP_PIDS` / `CGROUP_DEVICE`: evitar el cambio de `CGROUP_SUBSYS_COUNT`; alternativas

**Problema medido:** ambos hacen crecer `CGROUP_SUBSYS_COUNT` de 7 a 8 (9 en `COMBINED`):

- `css_set`: `subsys[7]`→`[8]`, `e_cset_node[7]`→`[8]`; tamaño **424→448** (+24).
- `cgroup`: `subsys[7]`→`[8]`, `e_csets[7]`→`[8]`; tamaño **1920→1984** (+64).
- Se desplazan decenas de campos (`refcount`, `dfl_cgrp`, `tasks`, `mg_tasks`, `root`, `cset_links`, `dom_cgrp`, `rstat_cpu`, …); **1 556 CRCs cambiados**, **716/852 módulos afectados**, y muchos módulos vendor reciben `struct cgroup *`/`struct cgroup_subsys_state *` en runtime → incompatibilidad real.

No hay reservas `ANDROID_KABI_RESERVE` en `css_set`/`cgroup` que absorban esos arrays; `ANDROID_BACKPORT_USE_ARRAY` de `struct cgroup_root` no cubre estas estructuras. Un truco `__GENKSYMS__` que oculte el crecimiento solo arreglaría el CRC y dejaría el layout roto → **no es una solución aceptable**.

**Opciones reales:**

1. **No activar `CGROUP_DEVICE` y usar el controlador de dispositivos de cgroup v2 vía eBPF** (ya disponible en baseline):
   - `CONFIG_CGROUP_BPF=y`, `CONFIG_BPF_SYSCALL=y`, `CONFIG_BPF_JIT=y` están presentes.
   - En este árbol `security/device_cgroup.c` compila `devcgroup_check_permission()` bajo `#if defined(CONFIG_CGROUP_DEVICE) || defined(CONFIG_CGROUP_BPF)`; con `CGROUP_DEVICE=n` solo ejecuta el gancho eBPF `BPF_CGROUP_RUN_PROG_DEVICE_CGROUP()` → `__cgroup_bpf_check_dev_permission()` (`BPF_PROG_TYPE_CGROUP_DEVICE`) y devuelve 0 si no hay programa. `fs/namei.c` llama a `devcgroup_inode_permission()` (inline de `include/linux/device_cgroup.h`, también compilado con cualquiera de las dos opciones). Es decir, **el control de dispositivos de cgroup v2 por eBPF funciona sin `CONFIG_CGROUP_DEVICE`**.
   - `runc`/`containerd`/Docker sobre cgroup v2 unificado adjuntan el programa eBPF de dispositivos; no necesitan el controlador legacy de cgroup v1. Requiere que el sistema use cgroup v2 (ver `YUPEI_DOCKER_FEASIBILITY.md`).
2. **No activar `CGROUP_PIDS`**: Docker/containerd solo lo necesitan si se configura un límite de PIDs (`--pids-limit` / `pids.max`); por defecto se puede ejecutar sin él (`--pids-limit=-1` o sin límite) o recurrir a `RLIMIT_NPROC` como contención aproximada (no por contenedor). Si se exige límite por contenedor, las vías son:
   - **Diseño de controlador auxiliar fuera de los arrays** (I+D, no implementado): mantener `CGROUP_SUBSYS_COUNT`/`cgroup_subsys_id` intactos; almacenar el estado `{pids.current, pids.max}` en una tabla lateral indexada por `cgroup` (p. ej. `xarray`/hash con `cgroup->kn->id` o dirección), enganchar el conteo en `kernel/fork.c` (`copy_process`/`cgroup_post_fork`) y `cgroup_free`, exponer los ficheros `pids.current`/`pids.max` mediante `cftype` registrados desde el núcleo (no vía `cgroup_subsys`), y añadir notificación `cgroup_file_notify` para `pids.events`. Implica parchear cgroup core y fork; es posible pero invasivo y con riesgo de carrera/overhead; no recomendado para un primer port.
   - Escritura directa de los campos internos del controlador `pids.c` en `cgroup`/`css_set` **no** es viable sin cambiar los arrays; descartado.
3. **Congelar/posponer** `CGROUP_PIDS`/`CGROUP_DEVICE` como “mejora opcional” hasta que se acepte una solución intrusiva o se cambie de estrategia (p. ej. usar un kernel propio del port Arch y asumir la ruptura solo si no se necesitan los módulos stock afectados; no es el caso aquí: 716/852 módulos).

---

### 3.4 `NF_TABLES`: reubicar `gencursor` en `netns_nf.android_kabi_reserved1` o usar `iptables-legacy`

**Problema medido:** con `NF_TABLES=y`:

- `struct net` gana `struct netns_nftables nft` (16 B) en `include/net/net_namespace.h:150`; pasa a ocupar offset 2824 y **desplaza +16 B** todos los campos siguientes (`wext_nlevents 2824→2840`, `gen 2848→2864`, `bpf 2856→2872`, … 727 CRCs cambiados, 579/852 módulos). `sizeof(struct net)` sigue 4160 (hueco al final).
- `struct sk_buff` **no cambia** (240 B, `nf_trace` ya estaba en bit `131:2` por `CONFIG_NETFILTER_XT_TARGET_TRACE=y`; el propio baseline ya tiene esa condición activa).
- `struct netns_nftables` solo contiene `u8 gencursor` + `ANDROID_KABI_RESERVE(1)`.
- **Dato clave del código:** el estado principal de nftables por net **no** vive en `net->nft`, sino en `net_generic(net, nf_tables_net_id)`:

  ```c
  static inline struct nftables_pernet *nft_pernet(const struct net *net)
  { return net_generic(net, nf_tables_net_id); }   /* include/net/netfilter/nf_tables.h */
  ```

  El único uso directo de `net->nft` es el `u8 gencursor`, en 4 sitios:
  1. `nft_gencursor_next()` (`include/net/netfilter/nf_tables.h:1512-1515`),
  2. `nft_genmask_cur()` (`nf_tables.h:1522-1525`),
  3. asignación en `nf_tables_commit`/api (`net/netfilter/nf_tables_api.c`: `net->nft.gencursor = nft_gencursor_next(net);`),
  4. lectura en `nft_do_chain` (`net/netfilter/nf_tables_core.c`, `READ_ONCE(net->nft.gencursor)`).

**Estrategia KABI (preserva `struct net` idéntico):**

1. **No añadir** `struct netns_nftables nft` a `struct net` en nuestra compilación (eliminar/neutralizar ese campo cuando `CONFIG_NF_TABLES=y`; si se quiere compilar el árbol como si baseline, el preprocesado de `genksyms` debe ver `struct net` sin `nft`, exactamente la definición baseline `NF_TABLES=n`).
2. **Reutilizar la reserva ya existente** `struct netns_nf.android_kabi_reserved1` (u64 en `include/net/netns/netfilter.h:38`, presente en baseline dentro de `struct net` en offset 2384; `netns_nf` mide 224 B y no cambia). Definir helpers, por ejemplo:
   ```c
   static inline u8 nft_pernet_gencursor(const struct net *net)
   { return (u8)READ_ONCE(net->nf.android_kabi_reserved1); }
   static inline void nft_pernet_set_gencursor(struct net *net, u8 v)
   { WRITE_ONCE(net->nf.android_kabi_reserved1, v); }
   ```
   y sustituir los 4 accesos `net->nft.gencursor` por esos helpers (`nft_gencursor_next`/`nft_genmask_cur` usan `READ_ONCE`; la asignación usa `WRITE_ONCE`). `struct netns_nftables` puede quedar definido en su header para el resto del código o eliminarse si nada más lo usa.
3. **Resultado esperado:** `struct net` con exactamente los mismos campos, orden, offsets y tamaño que baseline → 0 cambios de layout; `genksyms` ve la definición baseline → **0 CRCs cambiados**. Los exports nuevos de nf_tables serían aditivos y, con `TRIM_UNUSED_KSYMS` + whitelist sin símbolos nft, ni siquiera aparecerán en `Module.symvers` (los módulos stock no los importan).
4. **Verificación:** recompilar con `NF_TABLES=y` + parche, `crc_diff` (0 cambiados), `pahole` de `net` (idéntico) y `check-kmi` (0/0/0); además probar en runtime que `nft list ruleset` crea/usuario tablas y que un módulo stock que recibe `struct net *` sigue funcionando.
5. **Alternativa sin parchear nftables:** mantener `NF_TABLES=n` y usar **`iptables-legacy`** para Docker NAT/filtrado, que ya está compilado en baseline (`CONFIG_IP_NF_IPTABLES=y`, `CONFIG_NETFILTER_XTABLES=y`, `CONFIG_NF_CONNTRACK=y`). Es la ruta de menor esfuerzo si no se necesita la sintaxis nft.

**Riesgo semántico:** bajo. `netns_nf.android_kabi_reserved1` no lo usa ningún código baseline ni módulo (es reserva KABI); el estado `gencursor` pasa a vivir en un u64 de `netns_nf` sin cambiar su tamaño ni offsets. `sk_buff.nf_trace` ya estaba presente con `CONFIG_NETFILTER_XT_TARGET_TRACE=y`, así que los módulos stock ya lo ven en el mismo offset/bit.

---

## 4. Patrones generales reutilizables (para futuras ampliaciones)

1. **Reserva existente + `ANDROID_KABI_USE/USE2`**: para campos ≤ 8 B (hasta dos ≤64 bits con `USE2`) en estructuras con `ANDROID_KABI_RESERVE(n)` libre. Basta comprobar con `pahole` que el hueco está libre y alineado; `genksyms` ve el `u64` original.
2. **Varios huecos contiguos**: para tipos > 8 B (como `sysv_shm` 16 B), crear una macro que bajo `__GENKSYMS__` emita los mismos `u64 android_kabi_reservedN` del baseline y bajo compilación real haga una `union` con `_Static_assert` de tamaño/alineación. No alterar nombres ni orden de las reservas originales.
3. **Puntero a estado auxiliar**: cuando el objeto es grande o dinámico, reservar 8 B para un puntero (p. ej. `ANDROID_KABI_USE(k, struct foo *)`) y asignarlo en el ciclo de vida; útil si no hay hueco contiguo suficiente. Implica tocar accesos y liberar correctamente.
4. **Reubicar estado en una subestructura ya presente**: como `net->nf.android_kabi_reserved1` en `NF_TABLES`; evita añadir campos a structs sin reservas. Buscar primero si la opción ya usa `net_generic`/`xarray` o si un subobjeto existente tiene reserva.
5. **No añadir campos condicionales nuevos** a structs sin reservas si la opción se puede reescribir para usar almacenamiento existente; si no, la única vía limpia es aceptar ruptura de layout (no recomendable con 852 módulos) o un diseño de tabla lateral (como el caso de cgroups).
6. **Alternativas fuera del kernel**: antes de tocar una estructura muy sensible, comprobar si la funcionalidad objetivo se cubre con una ruta ya presente (cgroup v2 + eBPF para devices; iptables-legacy para filtrado; namespaces ya KMI-seguros).
7. **Protocolo de verificación tras cualquier parche KABI**:
   ```sh
   make -C src O=out-baseline ARCH=arm64 LLVM=1 LLVM_IAS=1 -j$(nproc) vmlinux
   python3 analysis/crc_diff.py analysis/baseline.symvers out-baseline/Module.symvers   # esperado: changed=0
   bash analysis/struct_dump.sh out-baseline/vmlinux nuevo.layouts.txt && diff <(normalizar) baseline.layouts.txt nuevo.layouts.txt
   python3 /tmp/opencode/archpad/tools/check-kmi.py out-baseline/Module.symvers dummy stock_vendor_dlkm ramdisk_extract/lib/modules
   # esperado: checked 852 stock modules against ...: OK
   ```
   Además, pruebas de runtime (cargar los módulos vendor no incluidos en initramfs, ejercitar subsistemas afectados) antes de dar por buena la combinación.

---

## 5. Matriz de decisión resumida

| Opción | Dep. KABI necesaria | Técnica concreta | ¿Implementada en este estudio? |
|---|---|---|---|
| `PID_NS` | Ninguna | Activar `=y` | Validado por compilación (0 CRC/layout); no flasheado |
| `POSIX_MQUEUE` + `IPC_NS` | Ninguna | Activar `=y` (auto `IPC_NS=y`) | Validado por compilación (0 CRC/layout) |
| `USER_NS` | Ninguna | Activar `=y`; revisar semántica `from_kuid`/`current_user_ns` en userns hijo | Validado por compilación (0 CRC/layout, +6 exports); riesgo semántico documentado |
| `SYSVIPC` (+`IPC_NS`) | **Sí** | Mover `sysvsem` (hueco 2) y `sysvshm` (huecos 3–4 con macro de 2 slots o puntero) a `android_kabi_reserved2..4` de `task_struct`; mantener texto baseline bajo `__GENKSYMS__` | Estrategia diseñada con datos reales de offsets; pendiente de implementar/compilar |
| `CGROUP_PIDS` | **No viable con reservas actuales** | Evitar (pids-limit opcional) o controlador lateral fuera de arrays (I+D) | Evitar; alternativa cgroup v2 eBPF (`CGROUP_BPF=y`) |
| `CGROUP_DEVICE` | **No viable con reservas actuales** | Evitar; usar eBPF `BPF_CGROUP_DEVICE` en cgroup v2 (`CGROUP_BPF=y` ya compilado) | Alternativa ya presente en baseline |
| `NF_TABLES` | **Sí** (si se quiere nft) | Quitar `net->nft`; guardar `gencursor` en `net->nf.android_kabi_reserved1`; 4 accesos | Estrategia diseñada con datos reales; pendiente de implementar/compilar; alternativa `iptables-legacy` ya compilada |

Conclusión: el kernel de `yupei` permite habilitar **namespaces y POSIX mqueue sin tocar la KMI**, y las dos piezas que realmente rompen (`SYSVIPC` y `NF_TABLES`) tienen **rutas KABI concretas y acotadas** (reservas de `task_struct` y de `netns_nf`) o **alternativas fuera del kernel** (`cgroup v2 + eBPF` para devices, `iptables-legacy` para filtrado) que evitan cambiar `CGROUP_SUBSYS_COUNT` o `struct net`.
