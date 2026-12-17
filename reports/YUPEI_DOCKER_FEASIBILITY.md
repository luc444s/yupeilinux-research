# YUPEI_DOCKER_FEASIBILITY — Viabilidad de Docker/LXC/contenedores en `yupei` sin romper los módulos vendor

**Dispositivo:** Xiaomi Pad 8 (`yupei`), SM8735P, HyperOS `OS4.0.2.0.XPZMIXM`, kernel GKI `6.6.118-android15-8-g0908354dac1b` (commit `0908354dac1b8a65a215da1ca0c9c78dcd83014f`).
**Base empírica:** baseline reconstruido y verificado (`852` módulos stock, `0 CRC / 0 MISSING / 0 VERMAGIC`) y matriz de 8 configuraciones (`YUPEI_KMI_BREAKAGE_MATRIX.md`).
**Resumen en una frase:** los namespaces y POSIX mqueue que necesita Docker/LXC se pueden activar **sin romper la KMI**; el control de dispositivos se cubre con **cgroup v2 + eBPF** (ya compilado en baseline, sin `CONFIG_CGROUP_DEVICE`); el filtrado se cubre con **iptables-legacy** (ya compilado, sin `NF_TABLES`); `SYSVIPC` y `CGROUP_PIDS` son opcionales y se documentan con su coste/estrategia.

---

## 1. Qué necesita realmente Docker/containerd/runc/LXC

| Capacidad | Opción de kernel / mecanismo | Estado en baseline | Resultado en la matriz | Decisión |
|---|---|---|---|---|
| Namespace de red | `CONFIG_NET_NS` | `=y` | — | ✅ Ya está |
| Namespace UTS/hostname | `CONFIG_UTS_NS` | `=y` | — | ✅ Ya está |
| Namespace de tiempo | `CONFIG_TIME_NS` | `=y` | — | ✅ Ya está |
| Namespace de montaje | incondicional (`CONFIG_NAMESPACES=y`) | `=y` | — | ✅ Ya está |
| Namespace PID | `CONFIG_PID_NS` | `# not set` | **0 CRC, 0 layout, 0 módulos** | ✅ **Activar `=y`** |
| Namespace IPC (Docker lo usa por defecto; runc hace `CLONE_NEWIPC`) | `CONFIG_IPC_NS` | ausente (depende de `SYSVIPC || POSIX_MQUEUE`) | con `POSIX_MQUEUE`: **0 CRC, 0 layout** | ✅ **Activar vía `CONFIG_POSIX_MQUEUE=y`** (auto `IPC_NS=y`) |
| Colas de mensajes POSIX | `CONFIG_POSIX_MQUEUE` | `# not set` | **0 CRC, 0 layout** | ✅ **Activar `=y`** (además habilita `IPC_NS`) |
| Namespace de usuario (rootless Docker, userns-remap, LXC no privilegiado) | `CONFIG_USER_NS` | `# not set` | **0 CRC, 0 layout; +6 exports aditivos** | ✅ Activable; opcional para Docker root; revisar semántica en userns hijo |
| IPC System V (semáforos/shm; apps tipo PostgreSQL, Oracle…) | `CONFIG_SYSVIPC` | `# not set` | **2 857 CRC, `task_struct` +24 B, 852/852 módulos** | ⚠️ **No activar tal cual**; opcional con parche KABI (reubicar `sysvsem`/`sysvshm` en reservas 2–4 de `task_struct`). Docker/runc no lo requiere para crear el namespace IPC (`POSIX_MQUEUE` basta para `IPC_NS`) |
| cgroup v2 core: cpu, cpuset, memory, io, freezer, cpuacct | `CGROUPS`, `CGROUP_SCHED`, `FAIR_GROUP_SCHED`, `CPUSETS`, `MEMCG`, `BLK_CGROUP`, `CGROUP_FREEZER`, `CGROUP_CPUACCT` | todos `=y` | — | ✅ Ya están |
| Control de dispositivos en cgroup v2 | `CONFIG_CGROUP_BPF=y` + `BPF_SYSCALL=y` + `BPF_JIT=y` (`BPF_PROG_TYPE_CGROUP_DEVICE`, gancho `devcgroup_check_permission`) | **`=y`** | — | ✅ **Usar eBPF; NO activar `CGROUP_DEVICE`** (rompe 1 556 CRC / 716 módulos) |
| Control de dispositivos legacy cgroup v1 | `CONFIG_CGROUP_DEVICE` | `# not set` | **1 556 CRC, layout roto (`css_set` 424→448, `cgroup` 1920→1984), 716/852** | ❌ **Evitar**; solo necesario con jerarquía cgroup v1 |
| Límite de PIDs por cgroup | `CONFIG_CGROUP_PIDS` | `# not set` | **1 556 CRC, mismo layout roto, 716/852** | ❌ **Evitar**; no fijar `--pids-limit` (Docker sin límite por defecto) o usar `RLIMIT_NPROC` aproximado |
| Red de contenedores (bridge, veth, NAT) | `CONFIG_VETH=y`, `CONFIG_BRIDGE=y`, `CONFIG_TUN=y`, `CONFIG_NETFILTER`… | todos `=y` (`VETH`, `BRIDGE`, `TUN`, `INET`, `IPV6`, `NETFILTER_XTABLES`) | — | ✅ Ya están |
| Filtrado/NAT de Docker | `iptables-legacy`: `IP_NF_IPTABLES=y`, `IP_NF_NAT=y`, `IP_NF_FILTER=y`, `NETFILTER_XT_TARGET_MASQUERADE=y`, `NETFILTER_XT_MATCH_CONNTRACK=y`, `NF_CONNTRACK=y` | **todos `=y`** | — | ✅ **Usar `iptables-legacy`** (configurar Docker/alternatives para que use legacy); ❌ no activar `NF_TABLES` (727 CRC, `struct net` +16 B, 579/852 módulos) salvo con parche KABI |
| Almacenamiento de capas | `CONFIG_OVERLAY_FS=y`, `CONFIG_FUSE_FS=y` | `=y` | — | ✅ Ya están |
| Aislamiento syscalls | `CONFIG_SECCOMP=y`, `CONFIG_SECCOMP_FILTER=y` | `=y` | — | ✅ Ya están |
| Features de runtime (memfd, userfaultfd, keys, unix, netlink) | `MEMFD_CREATE=y`, `USERFAULTFD=y`, `KEYS=y`, `UNIX=y`, `INET=y`, `IPV6=y` | `=y` | — | ✅ Ya están |
| cgroup v2 unificado | montaje `cgroup2` + systemd/container runtime | kernel soporta cgroup v2; **depende del userspace/init** | — | ⚠️ En Arch port con systemd es el caso natural; en HyperOS stock Android los cgroups están montados en v1 por `init` (ver §3) |

---

## 2. Por qué las tres alternativas clave funcionan sin romper módulos

### 2.1 `CGROUP_DEVICE` → eBPF `BPF_CGROUP_DEVICE` (sin cambiar `CGROUP_SUBSYS_COUNT`)

- Activar `CONFIG_CGROUP_DEVICE` (o `CONFIG_CGROUP_PIDS`) hace crecer `CGROUP_SUBSYS_COUNT` de 7 a 8 y cambia los arrays `subsys[CGROUP_SUBSYS_COUNT]`/`e_csets[]` de `struct css_set` y `struct cgroup`; la matriz mide **1 556 CRCs cambiados**, **716/852 módulos stock afectados** y desplazamientos reales de offsets (`css_set` 424→448, `cgroup` 1920→1984). No hay reservas KABI que absorban ese crecimiento; no es una opción viable si se quieren conservar los módulos.
- El kernel baseline ya compila `security/device_cgroup.c` con `CONFIG_CGROUP_BPF=y`:
  ```c
  #if defined(CONFIG_CGROUP_DEVICE) || defined(CONFIG_CGROUP_BPF)
  int devcgroup_check_permission(short type, u32 major, u32 minor, short access)
  {
      int rc = BPF_CGROUP_RUN_PROG_DEVICE_CGROUP(type, major, minor, access);
      if (rc) return rc;
  #ifdef CONFIG_CGROUP_DEVICE
      return devcgroup_legacy_check_permission(...);
  #else
      return 0;
  #endif
  }
  ```
  y `include/linux/device_cgroup.h` define `devcgroup_inode_permission()` (llamado desde el VFS al abrir nodos de dispositivo) también con `defined(CONFIG_CGROUP_DEVICE) || defined(CONFIG_CGROUP_BPF)`. Con `CGROUP_DEVICE=n` y `CGROUP_BPF=y`, el gancho eBPF se ejecuta y, si no hay programa, devuelve 0.
- `runc`/`containerd`/Docker sobre **cgroup v2 unificado** implementan la política de dispositivos (`--device`, `--privileged`, allow/deny) adjuntando un programa `BPF_PROG_TYPE_CGROUP_DEVICE` a la cgroup del contenedor (`bpf(2)` `BPF_PROG_ATTACH`); no necesitan el controlador legacy de cgroup v1.
- Requisito práctico: usar cgroup v2 (no híbrido con controlador `devices` v1) y que el runtime tenga permitido `bpf()` (en el Arch port, root/systemd sin SELinux restrictivo o con política adecuada).

### 2.2 `NF_TABLES` → `iptables-legacy` (sin cambiar `struct net`)

- `NF_TABLES=y` añade `struct netns_nftables nft` (16 B) a `struct net` y desplaza +16 B todos los campos desde `wext_nlevents` (offsets: `wext_nlevents 2824→2840`, `gen 2848→2864`, `bpf 2856→2872`); la matriz mide **727 CRCs cambiados** y **579/852 módulos afectados**. (`sk_buff` no cambia porque `CONFIG_NETFILTER_XT_TARGET_TRACE=y` ya activa `nf_trace` en baseline.)
- El baseline ya trae todo el stack **iptables legacy**: `IP_NF_IPTABLES=y`, `IP_NF_NAT=y`, `IP_NF_FILTER=y`, `NETFILTER_XTABLES=y`, `NETFILTER_XT_TARGET_MASQUERADE=y`, `NETFILTER_XT_MATCH_CONNTRACK=y`, `NF_CONNTRACK=y`. Docker/containerd pueden usar el backend legacy (binarios `iptables-legacy`/alternatives o configuración del daemon) para cadenas `DOCKER`, `DOCKER-USER`, NAT de bridge y masquerade.
- Si en el futuro se necesita sintaxis `nft` (p. ej. reglas nftables del host), la ruta KABI está en `YUPEI_KABI_PRESERVATION.md` §3.4: suprimir `net->nft` y guardar el único `u8 gencursor` en `net->nf.android_kabi_reserved1`, manteniendo `struct net` idéntico.

### 2.3 `SYSVIPC` → opcional; namespaces IPC cubiertos por `POSIX_MQUEUE`

- Docker/runc/LXC usan `CLONE_NEWIPC` para aislar IPC; el namespace IPC (`CONFIG_IPC_NS`) se habilita en Kconfig con `SYSVIPC || POSIX_MQUEUE` y en la matriz `POSIX_MQUEUE=y` activa `IPC_NS=y` con **0 CRC/layout**.
- Las aplicaciones que usen SysV semáforos/shm (`semget`/`shmget`/`msgget`) necesitan `CONFIG_SYSVIPC=y`. Activarlo tal cual rompe `task_struct` (+24 B; 2 857 CRC; 852/852 módulos). Estrategia KABI lista para implementar: mover `sysvsem` (8 B) a `android_kabi_reserved2` y `sysvshm` (16 B) a los huecos `3–4` (macro de unión de 2 slots o puntero) manteniendo el texto baseline bajo `__GENKSYMS__` (`YUPEI_KABI_PRESERVATION.md` §3.2). Hasta implementarlo, evitar SysV IPC dentro de contenedores (la mayoría de imágenes Go/Docker no lo requieren).

---

## 3. Dos rutas de despliegue

### Ruta A — Kernel del port Arch con systemd (recomendada para Docker/LXC real)

El port `/tmp/opencode/archpad` ya arranca su propio kernel GKI 6.6.118 construido desde fuente con un fragmento Linux (`kernel/yupei-linux.fragment`) y valida KMI con `check-kmi.py` en `build.sh kmi` contra `/vendor_dlkm` + ramdisk. Sobre ese kernel:

1. Añadir al fragmento las opciones **KMI-seguras**: `CONFIG_PID_NS=y`, `CONFIG_POSIX_MQUEUE=y` (auto `CONFIG_IPC_NS=y`, `POSIX_MQUEUE_SYSCTL=y`), opcionalmente `CONFIG_USER_NS=y`.
2. Mantener `=n`: `CONFIG_CGROUP_PIDS`, `CONFIG_CGROUP_DEVICE`, `CONFIG_NF_TABLES`, `CONFIG_SYSVIPC` (salvo parche KABI de §3.2/§3.4).
3. En userspace (Arch + systemd): arrancar con **cgroup v2 unificado** (`systemd.unified_cgroup_hierarchy=1` o por defecto en systemd moderno), `systemd` driver de containerd/Docker (`"exec-opts": ["native.cgroupdriver=systemd"]`), política de dispositivos vía eBPF (`CGROUP_BPF=y`), e **iptables-legacy** para NAT/bridge (o desactivar iptables de Docker y gestionar NAT con nft/iptables del host, pero el host no tendrá nft en kernel si no se activa).
4. Verificación KMI antes de flashear: `python3 tools/check-kmi.py Module.symvers <mis_módulos> stock/vendor_dlkm stock/ramdisk` debe dar `OK` (0 CRC / 0 MISSING / 0 VERMAGIC). Prueba en runtime: cargar módulos vendor, comprobar Wi‑Fi/GPU/táctil, `docker info`, `docker run --rm hello-world`/`alpine`, `docker run --device ...`, y un contenedor con límite de CPU/mem (cgroup v2).

Ventajas: systemd gestiona cgroup v2 de forma nativa (necesario para eBPF devices de runc); no hay que pelear con el `init` Android; el kernel del port ya está pensado para KMI. Requiere el flasheo/arranque del port (el ROM chino `OS4.0.5.0.XPZCNXM` ya está descargado y verificado MD5 `3277e97c6b…` para la base que pide el port; el `flash.sh` del port borra userdata).

### Ruta B — Mantener HyperOS y añadir contenedores en chroot/namespace

- Se puede activar `PID_NS`, `POSIX_MQUEUE`/`IPC_NS`, `USER_NS` en un kernel HyperOS recompilado y conservar la KMI (0 CRC/layout), pero el `init` de Android monta cgroups v1 por controlador (`/proc/cgroups` muestra jerarquías v1: cpuset, cpu, cpuacct, blkio, memory, freezer, net_prio). Sin cgroup v2 unificado, el control de dispositivos por eBPF (`BPF_PROG_TYPE_CGROUP_DEVICE` sobre la cgroup v2 del contenedor) **no se puede usar como sustituto directo**; Docker en cgroup v1 pediría el controlador `devices` → `CONFIG_CGROUP_DEVICE=y` → ruptura de KMI (1 556 CRC, 716 módulos).
- Además, en un chroot/namespace dentro de Android no hay un systemd que gestione la jerarquía cgroup del contenedor; ejecutar `dockerd`/`containerd` dentro de ese entorno es frágil (permisos, SELinux, red, `/dev`).
- Por tanto, el HyperOS stock es útil como **base/recuperación** y para conservar Android, pero para Docker/LXC completo la ruta práctica es el kernel+userspace del port Arch (Ruta A) o un diseño específico de cgroup v1 con el controlador legacy asumiendo el rediseño KABI de `css_set`/`cgroup` (no recomendado).

---

## 4. Riesgos y salvedades

1. **Módulos vendor y KMI**: los puntos KMI-seguros están validados por compilación (0 CRC/layout) pero no se han flasheado ni probado en runtime; cualquier parche KABI (`SYSVIPC`, `NF_TABLES`) debe pasar de nuevo `crc_diff` (0 cambiados), `pahole` (offsets idénticos) y `check-kmi.py` (852/852 OK) antes de tocar el dispositivo.
2. **Semántica de inlines**: con `PID_NS`/`USER_NS`/`IPC_NS` activados, los módulos stock compilados con `=n` conservan copias inline antiguas (`get_pid_ns` no-op, `from_kuid` identidad, `current_user_ns` → `&init_user_ns`). En Docker root sobre `init_user_ns` el impacto esperado es nulo; con contenedores en `user_namespace` hijo o drivers que manipulen `pid_namespace`/`ipc_namespace` no init hay que vigilar. No hay evidencia en los módulos stock de uso de esas APIs de namespace (drivers de dispositivo); documentarlo como riesgo residual.
3. **SELinux**: el kernel tiene `CONFIG_SECURITY_SELINUX=y`, `DEFAULT_SECURITY_SELINUX=y`, `SECURITY_SELINUX_DEVELOP=y` y `CONFIG_LSM="landlock,lockdown,yama,loadpin,safesetid,selinux,smack,tomoyo,apparmor,bpf"`. En HyperOS, SELinux enforcing y `init` Android condicionan `dockerd`/`runc` (necesitan contextos/permisos); en el Arch port con política permisiva/adecuada es más directo. No se ha medido el impacto de policy en este estudio.
4. **CGROUP v2**: la disponibilidad de `BPF_CGROUP_DEVICE` como controlador de dispositivos de Docker exige que el runtime use cgroup v2 y que `bpf()` esté permitido; si el sistema arranca en híbrido/v1, hará falta `CGROUP_DEVICE` (no KMI-safe) o rediseñar cgroups. Comprobar `stat -fc %T /sys/fs/cgroup` → `cgroup2fs` y `bpftool`/Docker usando systemd cgroup driver.
5. **`NF_TABLES` vs `iptables-legacy`**: Docker moderno puede preferir nft si detecta `iptables-nft`; hay que instalar/alternar a `iptables-legacy` o configurar el daemon (`"iptables": true` con binarios legacy; en Arch revisar paquetes `iptables-legacy`/alternatives o gestionar NAT fuera de Docker).
6. **`CGROUP_PIDS`**: sin controlador pids no se puede imponer `--pids-limit` real; usar `docker run --pids-limit=-1` / no configurarlo, o `RLIMIT_NPROC` global (no por contenedor). Un controlador lateral (xarray/hash fuera de `cgroup_subsys` + hooks en fork/exit/cgroup core) es I+D no implementada.
7. **`SYSVIPC`**: no está activo; imágenes/apps que usen SysV IPC fallarán (`ENOSYS`) hasta implementar el parche KABI de `task_struct` o aceptar la ruptura (no aceptable con módulos stock).
8. **No se ha flasheado nada** durante este estudio; el dispositivo de pruebas conserva su estado (con root Magisk, aunque con debloat de apps de usuario y cámara/Bluetooth gestionados aparte). El port Arch y el kernel modificado deben probarse primero en RAM-boot (`flash.sh --test`) o con `check-kmi` antes de escribir.

---

## 5. Plan de acción concreto recomendado

**Fase 1 — Kernel KMI-seguro (sin parches estructurales):**
- Config base: `CONFIG_PID_NS=y`, `CONFIG_POSIX_MQUEUE=y` (→`IPC_NS=y`), `CONFIG_USER_NS=y` opcional; mantener `CGROUP_DEVICE=n`, `CGROUP_PIDS=n`, `NF_TABLES=n`, `SYSVIPC=n`.
- Compilar, correr `crc_diff` (esperado 0 cambiados), `pahole` (offsets iguales) y `check-kmi` contra los 852 módulos (esperado `OK`).

**Fase 2 — Userspace:**
- En Arch port: systemd con cgroup v2 unificado, containerd/Docker con `systemd` cgroup driver, `iptables-legacy`, y prueba de dispositivos vía eBPF (runc debe adjuntar `BPF_CGROUP_DEVICE`).
- Smoke tests: `docker info`, `docker run --rm alpine`, límites CPU/mem (`--cpus`, `--memory` con controladores existentes), `--device /dev/...`, red bridge con NAT legacy.

**Fase 3 — Opcionales con KABI (solo si se necesitan):**
- Implementar la reubicación de `sysvsem`/`sysvshm` en `android_kabi_reserved2..4` de `task_struct` (`YUPEI_KABI_PRESERVATION.md` §3.2) → recompilar con `SYSVIPC=y` y verificar 0 CRCs cambiados, offsets idénticos, `check-kmi` 852/852 OK, y probar `ipcs`/`shmget` dentro de contenedor.
- Si se necesita `nft`: implementar el uso de `net->nf.android_kabi_reserved1` para `gencursor` y suprimir `net->nft` (§3.4) → verificar 0 CRCs, `struct net` idéntico y `check-kmi` OK.
- `CGROUP_PIDS`/`CGROUP_DEVICE`: no activar; si algún día hacen falta, abordar el diseño lateral fuera de los arrays de cgroup (proyecto aparte).

**Conclusión:** Docker/LXC es **viable con los módulos vendor intactos** usando `PID_NS + POSIX_MQUEUE/IPC_NS (+ USER_NS)` como base KMI-segura, cgroup v2 con control de dispositivos por eBPF (`CONFIG_CGROUP_BPF=y` ya presente), `iptables-legacy` para red y `SYSVIPC` solo como opción con parche KABI; las dos opciones que rompen masivamente (`SYSVIPC` y `CGROUP_*`) tienen estrategia o alternativa, y `NF_TABLES` tiene tanto alternativa (`iptables-legacy`) como mitigación KABI acotada.
