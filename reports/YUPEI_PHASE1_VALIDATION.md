# YUPEI_PHASE1_VALIDATION — Fase 1: kernel con namespaces y POSIX mqueue KMI-seguros

**Dispositivo de referencia:** Xiaomi Pad 8 (`yupei`, SM8735P), HyperOS global `OS4.0.2.0.XPZMIXM`, kernel `6.6.118-android15-8-g0908354dac1b-ab16143355-4k` (fuente `kernel/common`, commit `0908354dac1b8a65a215da1ca0c9c78dcd83014f`).
**Objetivo:** construir una variante de kernel para Docker/LXC con `PID_NS`, `POSIX_MQUEUE`, `IPC_NS` y `USER_NS`, manteniendo la compatibilidad binaria con los **852 módulos propietarios** stock, sin falsificar CRC, sin desactivar `MODVERSIONS`, sin modificar estructuras ni código innecesariamente, y **sin flashear ni modificar ninguna partición**.
**Resultado:** **validación estática superada** (`0 CRC`, `0 símbolos requeridos ausentes`, `0 vermagic`, `852/852` módulos compatibles, `0` offsets de campos originales desplazados). **Docker NO se declara funcional** hasta disponer de prueba real de arranque en hardware y ejecución de contenedores.

---

## 1. Configuración final

Base: `analysis/baseline.config` (config original del dispositivo `OS4.0.2.0.XPZMIXM`, reconstruida con `olddefconfig`; solo difiere del `config.gz` original en 22 líneas de versión de compilador).

Cambios aplicados (únicos cambios respecto al baseline; `config.diff` completo):

```diff
36c36,37
< # CONFIG_POSIX_MQUEUE is not set
---
> CONFIG_POSIX_MQUEUE=y
> CONFIG_POSIX_MQUEUE_SYSCTL=y
208,209c209,211
< # CONFIG_USER_NS is not set
< # CONFIG_PID_NS is not set
---
> CONFIG_IPC_NS=y
> CONFIG_USER_NS=y
> CONFIG_PID_NS=y
```

El `IPC_NS=y` aparece como dependencia automática de `POSIX_MQUEUE=y` (en baseline `CONFIG_IPC_NS` ni siquiera existía como opción visible). `POSIX_MQUEUE_SYSCTL=y` es seleccionado por Kconfig.

Valores finales verificados (`analysis/phase1/support_checks.txt`, `phase1.config`, SHA-256 `8dd7acf8862e48ea86af44e16f036da8ef58c33a7ef78f27edad97ea38235c24`):

| Requisito Fase 1 | Valor final |
|---|---|
| `CONFIG_PID_NS` | `=y` |
| `CONFIG_POSIX_MQUEUE` | `=y` (+`POSIX_MQUEUE_SYSCTL=y`) |
| `CONFIG_IPC_NS` | `=y` |
| `CONFIG_USER_NS` | `=y` |
| `CONFIG_SYSVIPC` | `# not set` (correcto) |
| `CONFIG_CGROUP_PIDS` | `# not set` (correcto) |
| `CONFIG_CGROUP_DEVICE` | `# not set` (correcto) |
| `CONFIG_NF_TABLES` | `# not set` (correcto) |
| `CONFIG_MODVERSIONS` | `=y` |
| `CONFIG_MODULE_SIG_FORCE` | `# not set` |
| `CONFIG_TRIM_UNUSED_KSYMS` | `=y` |
| `CONFIG_UNUSED_KSYMS_WHITELIST` | `"abi_symbollist.raw"` (5 555 símbolos de los 852 `.ko` stock) |
| `CONFIG_DEBUG_INFO_BTF` | `=y` |
| `CONFIG_ANDROID_KABI_RESERVE` | `=y` (sin cambios) |

No se modificó ningún archivo fuente del kernel para Fase 1: las cuatro opciones son KMI-seguras según la matriz (`YUPEI_KMI_BREAKAGE_MATRIX.md`) y no necesitan parches de estructura. El único fichero auxiliar es `abi_symbollist.raw`, ya usado en el baseline. **No se tocaron** WALT/vendor hooks, DVFS, CPU idle ni ninguna opción energética (ver §7).

---

## 2. Compilación

- **Árbol fuente:** `/tmp/opencode/kbuild/src` (tarball `common-0908354.tar.gz`, SHA-256 `17924c699ce1c75fd3da559c5da0153c08cc5888e7805ab18f0f1144760e8043`), commit `0908354dac1b8a65a215da1ca0c9c78dcd83014f`.
- **Reutilización incremental segura:** se reutilizó `out-baseline`, que contenía los objetos del último punto de la matriz (`COMBINED`). Se partió de `analysis/baseline.config` y se aplicaron solo las 4 opciones; kbuild reconstruyó con `fixdep` todo objeto cuya configuración cambió. Se conservó la whitelist y el `dummy.ko` del baseline y se reconstruyó el módulo dummy contra Fase 1 para validar `modpost`.
- **Comando:**
  ```sh
  . /tmp/opencode/kbuild/env.sh
  make -C src O=/tmp/opencode/kbuild/out-baseline ARCH=arm64 LLVM=1 LLVM_IAS=1 \
       -j$(nproc) vmlinux      # nproc = 4
  ```
- **Toolchain:** Ubuntu clang 18.1.3 / lld 18.1.3 (`LLVM=1 LLVM_IAS=1`), pahole 1.25, bpftool del host, sin root.
- **Resultado (`analysis/phase1/build.log`):**
  - `START 2026-12-17T13:41:55Z`
  - `ELAPSED 2819.39 s MAXRSS 2993752 KB` (~46 min 59 s, 2,85 GiB pico)
  - `END 2026-12-17T14:28:54Z`
  - **`RC=0`**, 2 940 líneas `CC` (incremental), 0 errores.
  - Avisos: 14 líneas `WARN: multiple IDs found for ...` durante `BTFIDS`; **el baseline tiene exactamente las mismas 14** (comportamiento conocido de BTF con módulos, no introduce errores; `vmlinux` y `.BTF` generados).
- **Imagen de arranque:** `make ... Image` incremental → `RC=0` en **13,44 s**; `out-baseline/arch/arm64/boot/Image` (35 MB, copiada como `analysis/phase1/Image` / `phase1.Image`, SHA-256 `0778c046bd89b92f0b5b66eeab05c217cbb56e10bca79c097f74f7c6383a2bfa`).

**Artefactos principales:**

| Artefacto | Ruta | Tamaño | SHA-256 |
|---|---|---:|---|
| `vmlinux` (ELF + DWARF5-zstd + BTF) | `/tmp/opencode/kbuild/out-baseline/vmlinux` | 169 MB | `dd2888bc29c4972028cdca792aea8678dda111a0811cd8506f20933f9e0c3872` |
| `Image` arm64 | `analysis/phase1/Image` y `out-baseline/arch/arm64/boot/Image` | 35 MB | `0778c046bd89b92f0b5b66eeab05c217cbb56e10bca79c097f74f7c6383a2bfa` |
| `Module.symvers` Fase 1 | `analysis/phase1/phase1.symvers` | 244 KB | `5fb33787e8a144b47344b532f18b3d9e5e885bc4b868630135afdb67bf82808c` |
| `.config` final | `analysis/phase1/phase1.config` | 211 KB | `8dd7acf8862e48ea86af44e16f036da8ef58c33a7ef78f27edad97ea38235c24` |
| `.BTF` extraído | `analysis/phase1/vmlinux.BTF` | 6 135 575 B | `04b4f32aebe75aa1619b30083359208a1ca9f83b8a513b8c6e377cab74cf783b` |
| `System.map` | `analysis/phase1/phase1.System.map` | 4,4 MB | `e229f4a5548e92f3cd10c2b94576d01ff121bda6a7df8a82a892788c5518242e` |
| `dummy.ko` (vermagic/modpost) | `/tmp/opencode/kbuild/dummy/dummy.ko` | 97 KB | `1226d07bb7b2e4e2ee7c10163a82973632192be9469a60f019a5c720674f8a01` |

Manifiesto completo: `/tmp/opencode/kbuild/analysis/phase1/SHA256SUMS.phase1` (SHA-256 `f1bfd1f558ef7c093d2d1e7ed3c3535864f6df93cbab537760cd12249561db23`).

---

## 3. Validación de CRC (`Module.symvers`)

Comando:

```sh
python3 analysis/crc_diff.py analysis/baseline.symvers analysis/phase1/phase1.symvers \
        > analysis/phase1/phase1.crc_diff.json
```

Resultado real (`phase1.crc_diff.json`, SHA-256 `7eeb1031afe5f76d6308a02a62b4c71f56caac57d65c24e6e601105df05ad586`):

```json
"counts": {"baseline": 4268, "option": 4274, "changed": 0, "removed": 0, "added": 6}
"changed_crc": []
"removed": []
"added": ["from_kgid", "from_kgid_munged", "from_kuid", "from_kuid_munged", "make_kgid", "make_kuid"]
```

- **0 CRC modificados** de los 4 268 símbolos baseline.
- **0 símbolos eliminados.**
- **+6 exportaciones aditivas** de `USER_NS` (`make_kuid`, `make_kgid`, `from_kuid`, `from_kgid`, `from_kuid_munged`, `from_kgid_munged`): en baseline eran `static inline` y ningún módulo stock las importaba; ahora son funciones reales exportadas. El `Module.symvers` pasa a 4 274 símbolos.
- `CONFIG_MODVERSIONS=y` se mantuvo; no se manipuló ningún CRC ni `__versions`.

---

## 4. Validación de layouts: `pahole` (DWARF) y BTF

### 4.1 DWARF (`pahole -C` sobre `vmlinux`)

`bash analysis/struct_dump.sh out-baseline/vmlinux analysis/phase1/phase1.layouts.txt` volcó las 17 estructuras KMI de control:

`task_struct`, `nsproxy`, `pid`, `pid_namespace`, `ipc_namespace`, `user_namespace`, `cred`, `css_set`, `cgroup`, `cgroup_subsys_state`, `net`, `sk_buff`, `netns_nftables`, `upid`, `ns_common`, `mnt_namespace`, `cgroup_subsys`.

Comparación campo a campo (tamaño, miembro, offset, bitfield) contra `analysis/baseline.layouts.txt` con `analysis/phase1/compare_layouts.py`:

```
compared 17 structs: 0 differences
```

Además `cmp` binario:

```
DWARF layouts: byte-identical a baseline
```

- **0 tamaños cambiados, 0 alineaciones cambiadas, 0 offsets de campos originales desplazados**, en las 17 estructuras.
- Tamaños clave idénticos al baseline: `task_struct=4800`, `css_set=424`, `cgroup=1920`, `net=4160`, `sk_buff=240`, `ipc_namespace=1272`, `nsproxy=72`, `pid=96`, `pid_namespace=136`, `user_namespace=656`, `cred=184`, `cgroup_subsys_state=232`, `upid=16`, `ns_common=24`, `mnt_namespace=120`, `cgroup_subsys=248`; `netns_nftables` sigue ausente (correcto con `NF_TABLES=n`).
- En `task_struct` siguen intactas las reservas `android_kabi_reserved1..8` (con `dmabuf_info` en el hueco 1, offset 3576; reservas 2–8 en 3584…3632) y no aparecen `sysvsem`/`sysvshm`.

### 4.2 BTF

- `CONFIG_DEBUG_INFO_BTF=y`; sección `.BTF` presente en `out-baseline/vmlinux` (`llvm-readelf -S`): tamaño `0x5d9f17` = **6 135 575 bytes**; `.BTF_ids` `0xabc`; `.debug_info` DWARF5-zstd `0x5ea969b`.
- Extraída a `analysis/phase1/vmlinux.BTF` (SHA-256 `04b4f32aebe75aa1619b30083359208a1ca9f83b8a513b8c6e377cab74cf783b`).
- Comparación estructural con BTF de referencia KMI-neutral (`analysis/matrix/PID_NS/vmlinux.BTF`, 5,9 MB, cuyo layout DWARF ya coincidía con baseline) usando `bpftool btf dump file ... format raw` y comparando tamaño, `vlen`, nombres y `bits_offset` de todos los miembros de nivel superior (`analysis/phase1/btf_compare.txt`):

  ```
  OK task_struct size=4800 vlen=217 top_members=217
  OK nsproxy size=72 vlen=9 ; pid 96/8 ; pid_namespace 136/12 ; ipc_namespace 1272/29
  OK user_namespace 656/21 ; cred 184/26 ; css_set 424/22 ; cgroup 1920/43
  OK cgroup_subsys_state 232/13 ; net 4160/49 ; sk_buff 240/28
  OK upid 16/2 ; ns_common 24/4 ; mnt_namespace 120/11 ; cgroup_subsys 248/31
  ```

  16/16 estructuras presentes e **idénticas**; `netns_nftables` no existe en ninguna de las dos BTF (esperado, `NF_TABLES=n`). La comparación textual de `pahole -F btf` con el parser DWARF no es directamente aplicable porque BTF aplana uniones anónimas de forma distinta; por eso la verificación BTF se hace con `bpftool` raw (offsets reales) y la DWARF con `pahole` (diff byte a byte). `pahole -F btf -C task_struct analysis/phase1/vmlinux.BTF` confirma también las reservas KABI en los mismos offsets (3576, 3584…3632) y `size: 4800`.

---

## 5. `check-kmi` contra los 852 módulos stock

Se reconstruyó `dummy.ko` contra el árbol Fase 1 (`make ... M=$PWD/dummy modules`, `RC=0`; `vermagic=6.6.118-4k SMP preempt mod_unload modversions aarch64`). Los módulos stock se mantuvieron sin modificar (manifiestos SHA-256 de los 852 `.ko` en `analysis/phase1/stock_modules_vendor_dlkm.sha256` (403) y `stock_modules_ramdisk.sha256` (449)).

```sh
python3 /tmp/opencode/archpad/tools/check-kmi.py \
  analysis/phase1/phase1.symvers dummy stock_vendor_dlkm ramdisk_extract/lib/modules
```

Salida real (`analysis/phase1/phase1.checkkmi.txt`, `rc=0`):

```
checked 852 stock modules against 4274 exported symbols: OK
```

| Comprobación | Resultado |
|---|---:|
| Módulos stock verificados | **852 / 852** (403 `/vendor_dlkm` + 449 ramdisk) |
| CRC distintos | **0** |
| Símbolos requeridos ausentes (`MISSING`) | **0** |
| `vermagic` distintos | **0** |

Los 852 módulos corresponden al dispositivo global `OS4.0.2.0.XPZMIXM` y se mantienen separados de la ROM china (ver §10).

---

## 6. `check-config.sh` de Docker: requisitos obligatorios vs opcionales

- Script: `https://raw.githubusercontent.com/moby/moby/master/contrib/check-config.sh` (copia `analysis/phase1/audit/check-config.sh`, SHA-256 `07dd6666c6f1edb3c8f6e534aeb0926683967e4dca358c4e7df53582713f7f4`).
- Ejecución: `NO_COLOR=1 sh check-config.sh out-baseline/.config > analysis/phase1/check-config.log` (`rc=1` porque el script devuelve error si falta algo marcado como “Generally Necessary”).
- **Aviso de contexto:** el script se ejecutó en el host x86_64 (`Linux 7.0.0-28-generic`); las líneas que inspeccionan `/sys/fs/cgroup`, AppArmor, sysctls y `/dev/zfs` reflejan el **host**, no la tablet. Solo las comprobaciones `CONFIG_*` leídas de `phase1.config` son aplicables a `yupei`. En particular la línea inicial “cgroup hierarchy: cgroupv2 / Controllers: … pids: available” es del host y **no** debe interpretarse como estado de `yupei`.

### 6.1 “Generally Necessary” con `missing` en `phase1.config`

| Flag ausente | ¿Obligatorio real para Docker/LXC sobre este diseño? | Análisis |
|---|---|---|
| `CONFIG_CGROUP_DEVICE` | **No en cgroup v2** (sí en cgroup v1) | Controlador legacy de dispositivos de cgroup v1. En cgroup v2 la política de dispositivos se implementa con eBPF `BPF_CGROUP_DEVICE`; ya está `CONFIG_CGROUP_BPF=y` y verificados `__cgroup_bpf_check_dev_permission`, `devcgroup_check_permission`, `cgroup_bpf_prog_attach` (§7). Evitado deliberadamente: activarlo rompe 1 556 CRC / 716 módulos y el layout de `css_set`/`cgroup`. Si se usara jerarquía cgroup v1, sería obligatorio y no KMI-safe. |
| `CONFIG_BRIDGE_NETFILTER` | **Depende de red bridge + filtrado iptables** | `br_netfilter` permite que iptables filtre tráfico puenteado (necesario para aislamiento/reglas Docker sobre `docker0`/bridges). En este árbol la opción modifica headers sensibles (`include/linux/skbuff.h`, `neighbour.h`, `nf_queue.h`, etc.), por lo que **no se activó sin análisis KMI**. Es un hueco a evaluar en Fase 2; sin él Docker bridge puede perder efectividad de reglas L3 sobre tráfico puenteado o requerir configuración concreta. |
| `CONFIG_IP6_NF_NAT` / `CONFIG_IP6_NF_TARGET_MASQUERADE` | **No para IPv4-only**; sí para redes IPv6 con NAT | NAT IPv6 de iptables. Baseline ya tiene `IP6_NF_FILTER/MANGLE/RAW=y` pero no NAT6. Docker IPv4 por defecto no lo necesita; si se activa `--ipv6`/NAT IPv6, faltaría. |
| `CONFIG_NETFILTER_XT_MATCH_ADDRTYPE` | **Potencialmente necesario para reglas iptables-legacy de Docker** | Match `addrtype` (UNICAST/LOCAL/etc.) usado por algunas reglas de iptables; el script lo lista como necesario. No estaba en el alcance estricto de Fase 1 (solo 4 opciones); parece una opción modular sin cambio de layout estructural pero **no se ha validado KMI**; pendiente Fase 2. |
| `CONFIG_NETFILTER_XT_MATCH_IPVS` | **No para Docker standalone**; sí Swarm/IPVS | Solo para redes ingress/IPVS de Docker Swarm. Opcional en uso normal. |

### 6.2 “Optional Features” con `missing` (no bloqueantes por diseño)

- `CONFIG_CGROUP_PIDS`: desactivado a propósito; auditado en §8 (implica salvedad en Docker/runc).
- `CONFIG_CGROUP_PERF`, `CONFIG_CGROUP_HUGETLB`, `CONFIG_NET_CLS_CGROUP`: controladores/extensiones opcionales (perf, hugetlb, net_cls). No necesarios para contenedores básicos.
- `CONFIG_CFS_BANDWIDTH`: **no presente** → no se podrá aplicar cuota CPU (`--cpus`, `--cpu-quota`/`cpu.max`); sí están `CGROUP_SCHED`, `FAIR_GROUP_SCHED` (cpu.weight/shares) y `CPUSETS`. Limitación funcional a documentar/probar en Fase 2.
- `CONFIG_IP_SCTP`: protocolo SCTP opcional.
- `CONFIG_IP_VS*`: balanceo IPVS (Swarm/ingress) opcional.
- `CONFIG_SECURITY_APPARMOR`: ausente; el kernel usa SELinux (`CONFIG_SECURITY_SELINUX=y`). AppArmor opcional según distro.
- `CONFIG_NFT_*` / `CONFIG_NF_TABLES` / `CONFIG_NF_TABLES_NETDEV`: ausentes a propósito; se usará **iptables-legacy** (ya compilado: `IP_NF_IPTABLES/NAT/FILTER/MANGLE/RAW`, `NETFILTER_XT_TARGET_MASQUERADE`, `NETFILTER_XT_MATCH_CONNTRACK`, `NETFILTER_XT_MARK`, `NF_CONNTRACK`).
- Red: `CONFIG_VXLAN`, `CONFIG_BRIDGE_VLAN_FILTERING`, `CONFIG_IPVLAN`, `CONFIG_MACVLAN` ausentes → no hay redes overlay/VXLAN ni drivers ipvlan/macvlan; bridge/veth normales sí.
- Almacenamiento: `CONFIG_OVERLAY_FS=y` presente; `BTRFS_FS` ausente (overlay sobre ext4/f2fs disponible); ZFS no está en el kernel.

**Conclusión `check-config.sh`:** los requisitos de namespaces, cgroup v2 core, `CGROUP_BPF`, seccomp, overlayfs, veth/bridge, iptables-legacy y POSIX mqueue están presentes; los `missing` de la sección “Generally Necessary” son huecos conocidos de red legacy (`BRIDGE_NETFILTER`, `NETFILTER_XT_MATCH_ADDRTYPE`, NAT IPv6) o el controlador v1 `CGROUP_DEVICE` sustituido por eBPF en cgroup v2, más `IPVS` opcional. `check-config.sh` está escrito con la lista histórica de Docker y no conoce el sustituto eBPF de devices en cgroup v2.

---

## 7. Verificación de soporte de contenedores (config + símbolos compilados)

Valores en `phase1.config` y símbolos presentes en `analysis/phase1/phase1.System.map` (`analysis/phase1/support_checks.txt` y `symbol_checks.txt`):

| Capacidad | Config | Símbolo(s) verificado(s) en `vmlinux` |
|---|---|---|
| **BPF_CGROUP_DEVICE** | `CGROUP_BPF=y`, `BPF_SYSCALL=y`, `BPF_JIT=y`, `CGROUP_DEVICE` no | `__cgroup_bpf_check_dev_permission` @ `ffffffc0802a91f4` (T), `devcgroup_check_permission` @ `ffffffc080660b5c` (T), `cgroup_bpf_prog_attach` @ `ffffffc0802a7844` (T) |
| **cgroup v2** | `CGROUPS=y`, `CGROUP_SCHED=y`, `FAIR_GROUP_SCHED=y`, `CGROUP_CPUACCT=y`, `CGROUP_FREEZER=y`, `CPUSETS=y`, `MEMCG=y`, `BLK_CGROUP=y` | `cgroup2_fs_type` @ `ffffffc082142af8` (d) |
| **OverlayFS** | `OVERLAY_FS=y` | `ovl_fs_type` @ `ffffffc082189528` (D), `ovl_init` @ `ffffffc081cad3bc` (t), `ovl_init_fs_context` |
| **seccomp** | `SECCOMP=y`, `SECCOMP_FILTER=y` | `__secure_computing` @ `ffffffc0801e0d8c` (T), `seccomp_attach_filter`, `seccomp_filter_release` |
| **VETH** | `VETH=y` | `veth_newlink` @ `ffffffc080a0c85c` (t), `veth_setup` @ `ffffffc080a0c72c` (t) |
| **bridge** | `BRIDGE=y` | `br_add_bridge` @ `ffffffc080fed0f0` (T), `br_add_if` @ `ffffffc080fed310` (T) |
| **iptables-legacy** | `IP_NF_IPTABLES=y`, `IP_NF_NAT=y`, `IP_NF_FILTER=y`, `IP_NF_MANGLE=y`, `IP_NF_RAW=y`, `IP_NF_TARGET_MASQUERADE=y`, `NETFILTER_XTABLES=y`, `NETFILTER_XT_TARGET_MASQUERADE=y`, `NETFILTER_XT_MATCH_CONNTRACK=y`, `NF_CONNTRACK=y` | `iptable_filter_init` @ `ffffffc081cd5a14`, `iptable_nat_init` @ `ffffffc081cd5b6c`, `iptable_mangle_init` @ `ffffffc081cd5ac4`, `iptable_raw_init` @ `ffffffc081cd5bd4`, `masquerade_tg` @ `ffffffc080e931ac`, `masquerade_tg6` @ `ffffffc080e93118`; `NF_TABLES` ausente |
| **namespaces** | `NAMESPACES=y`, `NET_NS=y`, `UTS_NS=y`, `TIME_NS=y`, `PID_NS=y`, `IPC_NS=y`, `POSIX_MQUEUE=y`, `USER_NS=y` | inlines/símbolos de `pid_namespace`/`ipc_namespace`/`user_namespace` presentes en BTF; 0 CRC |
| **drivers red extra** | `TUN=y`, `BRIDGE=y`, `VETH=y`, `OVERLAY_FS=y`, `FUSE_FS=y`, `KEYS=y`, `INET=y`, `IPV6=y`, `UNIX=y`, `MEMFD_CREATE=y`, `USERFAULTFD=y` | no se listan todos; configuración presente en `phase1.config` |

Observación: `devcgroup_check_permission()` está compilado aunque `CGROUP_DEVICE=n` porque `security/device_cgroup.c` usa la condición `defined(CONFIG_CGROUP_DEVICE) || defined(CONFIG_CGROUP_BPF)`; con `CGROUP_BPF=y` solo ejecuta el gancho eBPF `BPF_CGROUP_RUN_PROG_DEVICE_CGROUP()` → `__cgroup_bpf_check_dev_permission()` y devuelve 0 si no hay programa adjunto. Esto confirma estáticamente el soporte de `BPF_PROG_TYPE_CGROUP_DEVICE` para cgroup v2 sin `CONFIG_CGROUP_DEVICE`.

---

## 8. Auditoría de Docker, containerd, runc y systemd sin `CONFIG_CGROUP_PIDS`

Se descargaron y hashearon fuentes actuales de referencia en `analysis/phase1/audit/` (`audit/SHA256SUMS.audit`; incluye `moby` master, `opencontainers/runc` y `opencontainers/cgroups` main/vendor, `containerd` main, `systemd` main):

- `moby` `cli/command/container/opts.go` y `daemon/daemon_unix.go`, `daemon/oci_linux.go`, `api/types/container/hostconfig.go`
- `runc` `libcontainer/specconv/spec_linux.go`, `vendor/github.com/opencontainers/cgroups/fs2/{fs2,pids}.go`, `fs/pids.go`
- `opencontainers/cgroups` `fs2/{fs2,pids,create}.go`, `file.go`, `systemd/v2.go`
- `containerd` `internal/cri/server/{helpers,container_create,container_create_linux,helpers_linux}.go`, `internal/cri/config/config.go`
- `systemd` `src/core/cgroup.c`, `man/systemd.resource-control.xml`, `man/systemd-system.conf.xml`

Hallazgos:

1. **systemd (cgroup v2 + eBPF devices):** en systemd, `DefaultTasksMax=` vale por defecto **15 % del mínimo de `kernel.pid_max`, `kernel.threads-max` y `pids.max` raíz** (`systemd-system.conf.xml`). `src/core/cgroup.c` en `CGROUP_MASK_PIDS` escribe `pids.max`/`TasksMax` y, en el cgroup raíz, `kernel.pid_max`; los fallos de escritura se registran con `set_attribute_and_warn` (no abortan la unidad). Sin controlador `pids`, systemd no lo verá en `cgroup.controllers` y las unidades arrancan igualmente, con avisos de que `TasksMax` no se puede aplicar; se puede poner `DefaultTasksMax=infinity` para evitar ruido. **No requiere `CGROUP_PIDS` para arrancar.** Para dispositivos, `cgroup.c` tiene `cgroup_apply_devices(u)` bajo cgroup v2: systemd usa **eBPF** (`BPF_CGROUP_DEVICE`) para `DeviceAllow`/`DevicePolicy`, no `CGROUP_DEVICE`.
2. **containerd (CRI):** en las fuentes revisadas (`internal/cri/server/*`), no hay manejo por defecto de `PidsLimit` ni escritura incondicional de `pids`; solo se pasa si el CRI/llamador lo solicita. Sin límite de PIDs explícito, el spec OCI no lleva `linux.resources.pids` y **no necesita el controlador `pids`**.
3. **runc / opencontainers/cgroups (fs2):** `fs2/pids.go` define `isPidsSet(r) { return r.PidsLimit != nil }` y `setPids()` escribe `pids.max` **siempre que `PidsLimit != nil`**, incluso cuando el valor es `-1` (escribe `"max"`) o `0` (escribe `"1"`). `fs2.Set()` llama a `setPids()` sin comprobar si el controlador `pids` está disponible, y `cgroups.WriteFile()` devuelve error si `pids.max` no existe. No hay manejo de `ENOENT` para `"max"`.
4. **Docker Engine (moby):** `--pids-limit` tiene valor por defecto `0` (`cli/.../opts.go:307`), y `hostconfig.go` documenta que `0` o `-1` significan “ilimitado”. `daemon/daemon_unix.go:getPidsLimit()` convierte `PidsLimit nil` en `nil`, pero si el puntero existe con `<= 0` devuelve `&specs.LinuxPids{Limit: -1}`; `WithResources()` asigna siempre `s.Linux.Resources.Pids = getPidsLimit(r)`. `runc/libcontainer/specconv/spec_linux.go:910-912` copia `r.Pids.Limit` a `cgroups.Resources.PidsLimit` cuando `r.Pids != nil`.

**Consecuencia:** con el Docker Engine actual, un `docker run` por defecto (o cualquier contenedor con `--pids-limit=0`) genera `linux.resources.pids.limit = -1`; runc/opencontainers/cgroups intentará escribir `pids.max = "max"`. En este kernel `CONFIG_CGROUP_PIDS=n` no existe el fichero `pids.max`, por lo que **es esperable un fallo de arranque del contenedor en runc (`open .../pids.max: no such file or directory`) si no se aplica una mitigación en userspace**. No se puede concluir que Docker funcione sin probar/parchear esto.

**Mitigaciones recomendadas (userspace, sin tocar la KMI):**

- Parche mínimo en `runc`/`opencontainers/cgroups` `fs2/pids.go`: si `val == "max"` y `pids.max` no existe (`os.IsNotExist`/`ENOENT`), tratar como no-op (sin controlador pids no hay límite que imponer); si `val` es un número y falta `pids.max`, devolver error explícito (el usuario pidió un límite no soportado). Alternativa equivalente: en `moby` `getPidsLimit()`, devolver `nil` cuando `*PidsLimit <= 0` (para crear contenedores sin límite; mantener `-1` solo si se necesita limpiar un límite previo en updates).
- Configurar `DefaultTasksMax=infinity` en systemd (o aceptar avisos) mientras no exista controlador pids.
- Usar `containerd` con specs OCI sin sección `pids` (o runtimes que omitan `pids` cuando el límite es ilimitado) para evitar la escritura.
- Si se exige `--pids-limit` real y `pids.max`, habría que habilitar `CONFIG_CGROUP_PIDS` (no KMI-safe: 1 556 CRC/716 módulos y layout `css_set`/`cgroup` roto) o desarrollar el controlador lateral fuera de arrays descrito en `YUPEI_KABI_PRESERVATION.md` §3.3; **no se hace en Fase 1**.

Esta auditoría es estática (código userspace descargado + configuración/layout del kernel); **no se ha ejecutado Docker/containerd/runc/systemd en la tablet** en esta fase.

---

## 9. Riesgos semánticos de `USER_NS` en módulos precompilados

`USER_NS=y` no cambia CRC ni layout (verificado: 0 CRC, 0 diferencias DWARF/BTF), y añade 6 exports que los módulos stock no importaban (fueron compilados con `USER_NS=n`, donde eran `static inline`). Por tanto los 852 módulos siguen cargando, pero su **código inline compilado** conserva la semántica de `USER_NS=n` en los headers que cambian con la opción (`include/linux/uidgid.h`, `projid.h`, `cred.h`, `user_namespace.h`, `seq_file.h`):

| Header / inline | Con `USER_NS=n` (lo que llevan incrustado los módulos stock) | Con `USER_NS=y` (lo que ejecuta el kernel nuevo) | Riesgo para módulos precompilados |
|---|---|---|---|
| `uidgid.h`: `make_kuid()`, `make_kgid()` | Inline identidad: `KUIDT_INIT(uid)` / `KGIDT_INIT(gid)`; ignora `struct user_namespace *from` | Funciones reales que mapean según `from` | Si un módulo convierte un uid/gid usando un `user_namespace` hijo, su versión inline no aplica el mapeo (devuelve el valor tal cual como kuid) |
| `uidgid.h`: `from_kuid()`, `from_kgid()`, `from_kuid_munged()`, `from_kgid_munged()` | Inline devuelve `__kuid_val(kuid)` / `__kgid_val(kgid)` (identidad); ignora `to` | Funciones reales con mapeo y `overflowuid/overflowgid` | Un módulo que imprima/valide IDs de un objeto en un userns hijo obtiene el valor kuid del host en vez del ID mapeado |
| `uidgid.h`: `kuid_has_mapping()`, `kgid_has_mapping()` | Inline `uid_valid(uid)` (no consulta `ns`) | Comprueba `from_kuid(ns, uid) != -1` | Un módulo podría considerar “mapeado” un kuid que no lo está en el ns hijo (o viceversa) |
| `uidgid.h`: `map_id_down()`, `map_id_up()` | Inline identidad | Mapeo real | Igual que arriba si el módulo usa mapas de IDs |
| `projid.h`: `make_kprojid`, `from_kprojid*`, `kprojid_has_mapping`, `map_id_*` (projid) | Inline identidad/true | Funciones reales de mapeo | Igual, para project IDs |
| `cred.h`: `current_user_ns()` | `static inline return &init_user_ns;` | `current_cred()->user_ns` | Un módulo que llame `current_user_ns()` dentro de un contenedor con userns hijo obtiene `&init_user_ns` en vez del namespace real; podría hacer comprobaciones de mapeo/ownership con el ns equivocado |
| `user_namespace.h`: `get_user_ns()`, `put_user_ns()` | `get` devuelve `&init_user_ns` sin `refcount_inc`; `put` no-op | Refcount real sobre el ns indicado | Si un módulo vendor llamara a `get_user_ns(ns)`/`put_user_ns(ns)` para un ns hijo, la versión incrustada devolvería `init_user_ns` y no gestionaría el refcount del ns hijo (leak/UAF potencial solo si ese módulo gestiona `user_namespace`) |
| `seq_file.h`: `seq_user_ns()` | Devuelve `&init_user_ns` | `seq->file->f_cred->user_ns` | Módulos que impriman IDs vía `seq_file` en userns hijo mostrarían IDs sin mapear |
| `user_namespace.h`: `create_user_ns`, `unshare_userns`, `userns_may_setgroups` | Stubs que devuelven `-EPERM`/`true` | Implementación real | Solo afecta a código del módulo que intente crear/usar userns; el kernel usa su propia versión |

**Mitigación y alcance:** para Docker **root** (sin `userns-remap` ni rootless), los contenedores corren en `init_user_ns`; el mapeo identidad y `&init_user_ns` coinciden con el comportamiento real, por lo que el riesgo práctico esperado es nulo o muy bajo. Si se usan contenedores rootless/LXC no privilegiado con `user_namespace` hijo y algún módulo vendor llama a los inlines anteriores sobre objetos de ese contenedor, podría haber discrepancias semánticas. Mitigaciones posibles: (a) no habilitar/usar userns en contenedores que interactúen con drivers vendor, (b) mantener `init_user_ns` para las cargas de trabajo con hardware (Docker root), (c) si un módulo concreto se identifica como afectado, parchear el módulo o adaptar el kernel para exponer helpers compatibles. **No se ha probado en hardware**; documentado como riesgo residual.

Riesgos análogos menores de las otras opciones (ya validados en la matriz): `PID_NS` (`get_pid_ns`/`put_pid_ns` no-op en módulos compilados con `=n`) y `IPC_NS`/`POSIX_MQUEUE` (`mq_init_ns`, `get_ipc_ns`, `put_ipc_ns` stubs): afectan solo a código que gestione `pid_namespace`/`ipc_namespace`, que no es el caso de los drivers vendor; sin cambios de CRC/layout. Se recomienda probar carga/uso de los módulos en la futura prueba de arranque.

---

## 10. WALT, DVFS, CPU idle y funcionalidades energéticas

- **No se modificó ningún archivo fuente** del kernel en Fase 1; el árbol `src` es el mismo del baseline (commit `0908354dac1b8a65a215da1ca0c9c78dcd83014f`), con `abi_symbollist.raw` como único fichero auxiliar de build ya existente.
- **Diff de configuración:** solo las 4 familias de opciones de §1 (`POSIX_MQUEUE`+`POSIX_MQUEUE_SYSCTL`, `IPC_NS`, `USER_NS`, `PID_NS`). Ninguna opción de energía/rendimiento cambia: `DEVFREQ`, `ENERGY_MODEL`, `CPU_FREQ`, `CPU_FREQ_DEFAULT_GOV_SCHEDUTIL`, `CPU_IDLE`, `CPU_IDLE_GOV_MENU/TEO`, `ARM_PSCI_CPUIDLE`, `UCLAMP_TASK`, `PM_DEVFREQ`, gobernadores `schedutil/performance/powersave/conservative`, `CPU_FREQ_THERMAL`, `CPU_IDLE_THERMAL`, `DEVFREQ_THERMAL`, etc. quedan idénticos al baseline (`diff` de configs).
- **Nota honesta sobre WALT:** en el árbol `kernel/common` del commit reconstruido **no existe `kernel/sched/walt/` ni `CONFIG_SCHED_WALT`** (en `phase1.config`, `SCHED_WALT` está ausente). Según `YUPEI_WALT_INTERNALS.md`, WALT (walt.c, walt_cfs.c, cpufreq_walt.c, walt_lb.c, pipeline.c, etc.) pertenece al árbol downstream de Xiaomi (`yupei-w-oss`) / parches del port, no a `kernel/common`. Por tanto, la afirmación verificable en Fase 1 es: **no se ha cambiado ni una línea de código ni de configuración energética respecto al baseline**; si el port Arch aplica los parches WALT de Xiaomi sobre este árbol, las 4 opciones de Fase 1 son ortogonales a esos archivos y no los modifican, pero **la preservación funcional de WALT/DVFS/idle en runtime no se ha medido en hardware en esta fase**. No se declara verificado en ejecución.

---

## 11. Limitaciones

1. **Validación estática únicamente:** no se ha arrancado este kernel en la tablet, no se ha cargado ningún módulo stock en runtime con él, no se ha ejecutado `docker`, `containerd`, `runc` ni `systemd` sobre él. **Docker no se declara funcional** hasta la prueba real en hardware.
2. **`check-config.sh`:** deja 6 flags “Generally Necessary” ausentes; su obligatoriedad real se ha matizado en §6. Quedan huecos funcionales de red a evaluar en Fase 2 (`BRIDGE_NETFILTER`, `NETFILTER_XT_MATCH_ADDRTYPE`, NAT IPv6), además de `CFS_BANDWIDTH` opcional para cuotas CPU. No se activaron porque el alcance de Fase 1 fijaba exactamente las 4 opciones y algunos afectan headers sensibles (`BRIDGE_NETFILTER` toca `sk_buff`/`neighbour.h`).
3. **`CGROUP_PIDS` + Docker Engine:** auditado el riesgo real de escritura de `pids.max="max"` por runc/opencontainers/cgroups con el valor por defecto de Docker; requiere mitigación userspace (parche en runc/cgroups o moby) y prueba real. `systemd` sin controlador pids arranca con avisos de `TasksMax`; `DefaultTasksMax=infinity` recomendado.
4. **BTF:** `BTFIDS` emite los mismos 14 `WARN: multiple IDs found...` que el baseline (no fatal). La comparación BTF se hizo con `bpftool` raw frente a BTF de `PID_NS` (KMI-neutral); el diff textual de `pahole -F btf` no es comparable directamente con `pahole` DWARF por el aplanado de uniones anónimas (se documenta en §4.2).
5. **Compilador:** Ubuntu clang 18.1.3 frente a Google clang r510928 (18.0.0) del dispositivo; el baseline demostró que los CRC KMI coinciden; no se comparó binario máquina a máquina.
6. **`USER_NS` semántico:** riesgo residual en módulos que usen los inlines listados sobre `user_namespace` hijo; nulo/esperado en `init_user_ns` (Docker root); no probado en hardware.
7. **WALT/DVFS/idle:** config y código sin cambios respecto al baseline, pero WALT no está en `kernel/common`; prueba runtime pendiente.
8. **Separación de ROMs:** toda la validación KMI se hizo contra los 852 módulos globales `OS4.0.2.0.XPZMIXM` extraídos del dispositivo. La ROM china `OS4.0.5.0.XPZCNXM` descargada está en carpeta aparte y **no se ha usado ni asumido compatibilidad** con ella (ver §12).
9. **Artefactos de arranque:** se ha generado `Image` y `vmlinux`/BTF/config/checksums, pero **no se ha empaquetado ni probado un `boot.img`**; no se ha escrito nada en la tablet.

---

## 12. Artefactos, separación global/china y procedimiento de recuperación

### 12.1 Separación estricta de artefactos

| Conjunto | Ruta | Uso |
|---|---|---|
| **Kernel Fase 1 (este trabajo)** | `/tmp/opencode/kbuild/analysis/phase1/` y `/tmp/opencode/kbuild/out-baseline/` | `phase1.config`, `phase1.symvers`, `vmlinux`, `Image`, `vmlinux.BTF`, `phase1.layouts.txt`, logs, `SHA256SUMS.phase1` |
| **Módulos stock globales (validación KMI)** | `/tmp/opencode/kbuild/stock_vendor_dlkm/` (403) y `/tmp/opencode/kbuild/ramdisk_extract/lib/modules/` (449) | Provenientes del dispositivo global `OS4.0.2.0.XPZMIXM`; manifiestos SHA-256 en `analysis/phase1/stock_modules_*.sha256` |
| **Backups de arranque globales** | `/home/lucas/yupei-backup/recovery-global-OS4.0.2.0/` | `boot_b.img`, `init_boot_b.img`, `vbmeta_b.img`, `dtbo_b.img`, `vendor_boot_b.img` + `SHA256SUMS` (volcado solo lectura del dispositivo; ninguna escritura) |
| **ROM china (descargada, NO usada en esta fase)** | `/home/lucas/Descargas/yupei_images_OS4.0.5.0.XPZCNXM_20260913.0000.00_17.0_cn_3277e97c6b.tgz` | 11,7 GB, MD5 `3277e97c6b9ba62b1372ab2fbd736203` (prefijo oficial `3277e97c6b`), Android 17 / HyperOS China `OS4.0.5.0.XPZCNXM`. **No se ha mezclado con los módulos/config globales ni se asume compatibilidad entre ambas** |

### 12.2 Backups de recuperación globales (solo lectura, ya realizados)

Directorio `/home/lucas/yupei-backup/recovery-global-OS4.0.2.0/` (`SHA256SUMS`):

```
ccea0a19ddcd0e245f376a197dfa2191f9722ab5a14aec3d26dd8d3e4590f2aa  boot_b.img          100663296 B
1da7f147f9ac524cc6febd636af4fb6d7932e44c5afdb37cd98b592815505492  dtbo_b.img           25165824 B
1a866dbbf009e5401c1d6ed1b4d4fb80dba0e2e675e4ddf9cc94537be598d9cd  init_boot_b.img       8388608 B
52f4ae7f43b70ebb4ebe616ac76c3675e762ab5932387e981c470e61a70174af  vbmeta_b.img           131072 B
5cfc1d847391f2457f8f33227e0b5429e635fb66284f926dbc8eae77c260b0d7  vendor_boot_b.img   100663296 B
```

Estas particiones **no se modificaron**; los ficheros son copias de seguridad para restaurar el slot `_b` global `OS4.0.2.0.XPZMIXM` si una prueba futura lo requiriera.

### 12.3 Procedimiento de recuperación (NO ejecutado en esta fase)

**Si en el futuro una prueba de arranque personalizada fallara:**

1. Entrar en **fastboot** (apagar; mantener Volumen Abajo + Power; conectar USB) y comprobar `fastboot getvar product` → `yupei`, `fastboot getvar current-slot` → `a`/`b`.
2. Restaurar las particiones de arranque globales del slot correspondiente (usar los backups de §12.2 para el slot `_b`; para el otro slot, obtener los suyos del ROM stock global o volver a copiarlos antes de tocar nada). Ejemplo para slot `_b`:
   ```sh
   fastboot flash boot_b        /home/lucas/yupei-backup/recovery-global-OS4.0.2.0/boot_b.img
   fastboot flash init_boot_b   /home/lucas/yupei-backup/recovery-global-OS4.0.2.0/init_boot_b.img
   fastboot flash vbmeta_b      /home/lucas/yupei-backup/recovery-global-OS4.0.2.0/vbmeta_b.img
   fastboot flash dtbo_b        /home/lucas/yupei-backup/recovery-global-OS4.0.2.0/dtbo_b.img
   fastboot flash vendor_boot_b /home/lucas/yupei-backup/recovery-global-OS4.0.2.0/vendor_boot_b.img
   fastboot reboot
   ```
   (Verificar antes los SHA-256 contra `SHA256SUMS`.)
3. Recuperación completa alternativa: fastboot ROM **global** `OS4.0.2.0.XPZMIXM` (`yupei_global_images_OS4.0.2.0.XPZMIXM_...tgz`) con su `flash_all` (borra userdata). **No usar la ROM china `OS4.0.5.0.XPZCNXM` para restaurar este dispositivo global** sin asumir el cambio de región/ROM completo; mantenerla separada.
4. Si solo se corrompió el arranque por una prueba no destructiva vía `fastboot boot` (RAM-boot), basta con reiniciar en modo normal (el `boot`/`init_boot`/`vendor_boot` flashados no cambian).

### 12.4 Preparación para la futura prueba de arranque no destructiva

Artefactos ya listos: `Image`, `vmlinux`, `.config`, `Module.symvers`, `.BTF`, `System.map`, hashes y copias de recuperación. **No se ha empaquetado `boot-test.img` ni se ha ejecutado `fastboot boot`**. Próximos pasos seguros sugeridos (fuera de Fase 1):

1. Empaquetar `analysis/phase1/Image` en un `boot-test.img` compatible con el slot global `OS4.0.2.0.XPZMIXM` (herramientas del port Arch / `mkimages` adaptadas), **sin** usar `vendor_boot`/`init_boot` de la ROM china.
2. `fastboot boot boot-test.img` (RAM-boot: no escribe particiones); comprobar arranque, carga de los módulos vendor (Wi‑Fi/GPU/táctil/audio), `dmesg` sin CRCs incorrectos y, solo entonces, pasar a pruebas de contenedores.
3. Tener siempre a mano los backups de §12.2 y el fastboot ROM global.

---

## 13. Conclusión

- **Compilación Fase 1:** completada con `RC=0` (46m59s, `-j4`), artefactos e hashes registrados.
- **0 CRC modificados** respecto al baseline (4 268 símbolos; 4 274 con 6 exports aditivos de `USER_NS`).
- **0 símbolos requeridos ausentes**, **0 incompatibilidades `vermagic`**, **852/852 módulos stock compatibles** según `check-kmi.py`.
- **0 campos originales desplazados**: layouts DWARF byte-idénticos al baseline en 17/17 estructuras y BTF consistente con la referencia KMI-neutral; BTF extraído y verificado.
- **Soportes verificados:** namespaces (`PID_NS`, `IPC_NS`, `NET_NS`, `UTS_NS`, `USER_NS`), `POSIX_MQUEUE`, cgroup v2 core, `BPF_CGROUP_DEVICE`/`CGROUP_BPF`, OverlayFS, seccomp, VETH, bridge, iptables-legacy; `SYSVIPC`, `CGROUP_PIDS`, `CGROUP_DEVICE`, `NF_TABLES` siguen desactivados.
- **Caveats para Docker real:** `check-config.sh` marca huecos de red legacy/opcionales (documentados en §6); la ausencia de `CGROUP_PIDS` implica una salvedad concreta en Docker Engine/runc por la escritura de `pids.max="max"` que requiere mitigación en userspace (§8); los riesgos semánticos de `USER_NS` están documentados (§9).
- **Estado:** kernel y artefactos **preparados y estáticamente validados** para la futura prueba de arranque no destructiva. **No se ha probado en hardware** y **no se declara Docker funcional**.
