# YUPEI_KMI_BASELINE — Reconstrucción y verificación del kernel baseline (`yupei`, commit `0908354dac1b`)

**Objetivo:** reconstruir, sin tocar el dispositivo, un kernel idéntico en ABI (mismos CRC KMI) al que corre en el Xiaomi Pad 8 (`yupei`, `OS4.0.2.0.XPZMIXM`, slot `_b`) para usarlo como referencia de una matriz experimental de opciones de kernel (Docker/LXC) sin romper los módulos vendor.

**Regla de oro respetada:** no se falsificaron CRC, no se desactivó `MODVERSIONS`, no se forzó la carga de módulos incompatibles y **no se flasheó nada**. El análisis y todas las compilaciones ocurren en el host.

---

## 1. Identificación exacta del kernel del dispositivo

Datos leídos del dispositivo (root vía Magisk, solo lectura):

```
/proc/version:
Linux version 6.6.118-android15-8-g0908354dac1b-ab16143355-4k
  (kleaf@build-host) ... clang version 18.0.0 (r510928)
  #1 SMP PREEMPT Thu Aug 20 09:40:32 UTC 2026 aarch64
ro.build.version.incremental = OS4.0.2.0.XPZMIXM
ro.boot.slot_suffix           = _b
```

Descomposición de la cadena de versión GKI:

| Campo | Valor | Significado |
|---|---|---|
| Sublevel | `6.6.118` | LTS 6.6.118 |
| GKI branch tag | `-android15-8-` | sabor GKI Android 15 / 6.6 (`android15-6.6`) |
| Commit del kernel | **`g0908354dac1b`** | commit del árbol `kernel/common` |
| Build number | `ab16143355` | número de build de Android (no es commit) |
| Page size | `-4k` | variante 4 KiB (`CONFIG_LOCALVERSION="-4k"`) |

### 1.1 Verificación del commit en `kernel/common`

El commit existe en `https://android.googlesource.com/kernel/common`:

```
hash completo : 0908354dac1b8a65a215da1ca0c9c78dcd83014f
fecha         : Thu Aug 20 02:40:32 2026 -0700
asunto        : BACKPORT: mm: swap_cgroup: fix NULL deref in lookup_swap_cgroup_id
                on swapless host
```

Coincide con la fecha/compilación del kernel del dispositivo (`Thu Aug 20 2026`).

> Nota: en `gitiles` hay que consultar `+/0908354dac1b` (sin la `g` inicial del localversion). Con `g` el lookup devuelve `NOT_FOUND`.

### 1.2 Fuente empleada

- Tarball de solo lectura del árbol en ese commit:
  `https://android.googlesource.com/kernel/common/+archive/0908354dac1b8a65a215da1ca0c9c78dcd83014f.tar.gz`
  (238 381 184 bytes comprimidos, ~1,5 GB extraídos, sin `.git`).
- Configuración base: **`config.gz` original del dispositivo** (`/proc/config.gz`, leído con root en `/home/lucas/yupei-backup/hyperos3/config.gz`).

## 2. Toolchain y entorno de compilación

Host: ThinkPad E570, x86_64, 4 vCPU, 11 GiB RAM (≈4 GiB disponibles), Ubuntu 24.04; sin root en el host.

| Componente | Usado | Nota |
|---|---|---|
| Clang/LLVM | **Ubuntu clang 18.1.3** + `ld.lld` 18.1.3 (paquete `lld-18`), `llvm-nm/objcopy/strip/objdump/readelf/symbolizer/size/link` de `/usr/lib/llvm-18/bin` | El árbol del dispositivo se compiló con Google clang r510928 (18.0.0). Diferencia de versión parche; ver §5 |
| kbuild vars | `ARCH=arm64 LLVM=1 LLVM_IAS=1` | `CONFIG_LTO_NONE=y`; `CONFIG_CFI_CLANG=y`; `CONFIG_SHADOW_CALL_STACK=y`; `CONFIG_DEBUG_INFO_DWARF5=y`, comprimido zstd; `CONFIG_DEBUG_INFO_BTF=y` |
| Herramientas host | `flex 2.6.4`, `bison 3.8.2`, `m4 1.4.19`, `pahole 1.25`, `libelf-dev`, `libdw1t64`, `libbpf1`, `libelf1t64` extraídos de `.deb` a `/tmp/opencode/tools` | Sin root; `PATH`, `LD_LIBRARY_PATH`, `HOSTCFLAGS/HOSTLDFLAGS`, `M4`, `BISON_PKGDATADIR` en `/tmp/opencode/kbuild/env.sh` |
| Config | `zcat config.gz > out-baseline/.config` y `make olddefconfig` | El diff resultante frente al original son **22 líneas**, todas ellas cadenas de versión del compilador (`CONFIG_CC_VERSION_TEXT`, `CONFIG_CLANG_VERSION`, `CONFIG_AS_VERSION`, etc.). Ninguna opción funcional cambia |

### 2.1 `abi_symbollist.raw` (whitelist de `TRIM_UNUSED_KSYMS`)

El `config.gz` del dispositivo trae:

```
CONFIG_TRIM_UNUSED_KSYMS=y
CONFIG_UNUSED_KSYMS_WHITELIST="abi_symbollist.raw"
```

Ese fichero **no está** en el árbol fuente público. `modpost` (`scripts/Makefile.modpost:135`) pasa `-u <ruta>` a `handle_white_list_exports()`, que lee un símbolo por línea y marca `sym->used = true`. Sin whitelist, se eliminan exportaciones que los módulos vendor necesitan.

Solución: generar `abi_symbollist.raw` con **todos los símbolos importados por los 852 módulos stock originales**:

- 403 `.ko` de `/vendor_dlkm/lib/modules` del dispositivo (volcado de solo lectura, `tar` por `adb exec-out`),
- 449 `.ko` del ramdisk de primera etapa extraídos de `vendor_boot_b` (100 663 296 B; vendor ramdisk LZ4 legacy de 37 805 849 B → cpio de 89 268 992 B → `lib/modules/*.ko`).

Total: **5 555 símbolos importados únicos** (sección `__versions` de cada `.ko`, 64-byte entries). Se colocó en `src/abi_symbollist.raw` y `out-baseline/abi_symbollist.raw`.

- Primera iteración (solo `/vendor_dlkm`, 4 441 símbolos): el baseline verificaba 0 CRC pero daba 762 `MISSING` (símbolos exportados por módulos de primera etapa / importados por ellos).
- Con los 852 módulos → 5 555 símbolos: exportaciones baseline = **4 268 símbolos en `Module.symvers`** y verificación completa OK (§4).

## 3. Compilación baseline

Comando (en `/tmp/opencode/kbuild`):

```sh
. ./env.sh
time make -C src O=$PWD/out-baseline ARCH=arm64 LLVM=1 LLVM_IAS=1 -j3 vmlinux
```

Resultado: **RC=0**, `real 45m16.6s`, `user 113m28s`, `sys 9m13s` (4 núcleos, `-j3`).

Artefactos producidos:

| Fichero | Tamaño / datos |
|---|---|
| `out-baseline/vmlinux` | 168 MB (ELF con `.BTF` 0x5d8822 B y `.debug_info` DWARF5-zstd) |
| `out-baseline/Module.symvers` | 202 KB, **4 268** símbolos exportados |
| `include/config/kernel.release` | `6.6.118-4k` |
| `out-baseline/.config` | 207 KB |

Tras corregir la whitelist, un `make ... vmlinux` incremental (solo modpost/enlazado) tardó **2m13.8s** y dejó el `Module.symvers` definitivo de 4 268 símbolos.

### 3.1 Módulo de prueba para `vermagic`

`check-kmi.py` necesita un `.ko` "nuestro" para extraer los flags de `vermagic`. Se compiló un módulo externo trivial (`dummy.ko`) contra `out-baseline` tras `modules_prepare`:

```
vermagic nuestro : 6.6.118-4k SMP preempt mod_unload modversions aarch64
vermagic stock   : 6.6.57-4k-gac38060c57b2 SMP preempt mod_unload modversions aarch64
```

Los **flags** (todo tras la release) son idénticos: `SMP preempt mod_unload modversions aarch64`. La diferencia de cadena de release es la esperada (los módulos vendor se construyeron contra la rama Xiaomi 6.6.57; los flags de ABI no cambiaron).

## 4. Verificación de compatibilidad con los módulos originales

Herramienta: `tools/check-kmi.py` del port (`/tmp/opencode/archpad/tools/check-kmi.py`). Comprueba, para cada `.ko` stock:
1. `vermagic` flags (sin la release) iguales a los nuestros;
2. cada entrada de `__versions` (nombre, CRC) existe en `Module.symvers` con **CRC idéntico**;
3. o el símbolo lo exporta otro módulo stock (`__ksymtab_strings`).

Comando y resultado final:

```sh
python3 /tmp/opencode/archpad/tools/check-kmi.py \
  out-baseline/Module.symvers dummy \
  stock_vendor_dlkm ramdisk_extract/lib/modules
# -> checked 852 stock modules against 4268 exported symbols: OK
```

| Comprobación | Resultado |
|---|---|
| CRC distintos (`CRC`) | **0** |
| Símbolos faltantes (`MISSING`) | **0** |
| `vermagic` distintos (`VERMAGIC`) | **0** |
| Módulos stock verificados | **852** (403 vendor_dlkm + 449 ramdisk) |
| Símbolos exportados por el baseline | **4 268** |

[OBS] Por tanto: el kernel reconstruido desde el commit `0908354dac1b8a65` con la config del dispositivo y la whitelist derivada de los módulos stock **es KMI-compatible con los 852 módulos originales** sin modificar ningún CRC ni forzar carga.

### 4.1 Matiz sobre el compilador

El baseline se compiló con Ubuntu clang **18.1.3** en lugar del Google clang **r510928 (18.0.0)** del dispositivo. Los CRC de `genksyms` se calculan a partir de la expansión de tipos del preprocesador (no dependen de la versión de clang), y los `vermagic` flags coinciden. La reproducción demuestra empíricamente que la diferencia de compilador no altera la KMI verificada. (No se comparó el código máquina ni el `vmlinux` binario, que sí difieren lógicamente.)

## 5. Configuración base relevante (opciones del estudio)

Del `.config` del baseline:

```
CONFIG_MODVERSIONS=y                CONFIG_MODULE_SIG=y (no FORCE)
CONFIG_TRIM_UNUSED_KSYMS=y          CONFIG_UNUSED_KSYMS_WHITELIST="abi_symbollist.raw"
CONFIG_LTO_NONE=y                   CONFIG_CFI_CLANG=y        CONFIG_SHADOW_CALL_STACK=y
CONFIG_DEBUG_INFO=y  DWARF5  DEBUG_INFO_BTF=y
CONFIG_ANDROID_KABI_RESERVE=y

CONFIG_NAMESPACES=y   CONFIG_UTS_NS=y   CONFIG_NET_NS=y   CONFIG_TIME_NS=y
# CONFIG_USER_NS is not set
# CONFIG_PID_NS is not set
     (CONFIG_IPC_NS no aparece: depende de SYSVIPC || POSIX_MQUEUE)

# CONFIG_SYSVIPC is not set
# CONFIG_POSIX_MQUEUE is not set
# CONFIG_CGROUP_PIDS is not set
# CONFIG_CGROUP_DEVICE is not set
CONFIG_CGROUPS=y  CONFIG_MEMCG=y  CONFIG_CGROUP_BPF=y  CONFIG_CGROUP_FREEZER=y
CONFIG_CGROUP_CPUACCT=y  CONFIG_BLK_CGROUP=y  CONFIG_CPUSETS=y
CONFIG_BPF_SYSCALL=y  CONFIG_BPF_JIT=y
# CONFIG_NF_TABLES is not set
CONFIG_NETFILTER=y  CONFIG_NETFILTER_XTABLES=y  CONFIG_NETFILTER_XT_TARGET_TRACE=y
CONFIG_NF_CONNTRACK=y  CONFIG_IP_NF_IPTABLES=y
CONFIG_OVERLAY_FS=y  CONFIG_VETH=y  CONFIG_BRIDGE=y  CONFIG_TUN=y
CONFIG_SECCOMP=y  CONFIG_SECCOMP_FILTER=y
CONFIG_SECURITY_SELINUX=y  CONFIG_SECURITY_SELINUX_DEVELOP=y
```

## 6. Tamaños de estructuras KMI relevantes en el baseline (pahole)

Volcado en `/tmp/opencode/kbuild/analysis/baseline.layouts.txt` (`pahole -C ..., vmlinux`):

| Struct | Tamaño (bytes) | Campos `android_kabi_reserved*` |
|---|---:|---:|
| `task_struct` | 4800 | 9 (incluye `dmabuf_info` = `ANDROID_KABI_USE(1,…)` + reserves 2–8) |
| `nsproxy` | 72 | 0 |
| `pid` | 96 | 0 |
| `pid_namespace` | 136 | 0 |
| `ipc_namespace` | 1272 | 0 |
| `user_namespace` | 656 | 2 |
| `cred` | 184 | 0 |
| `css_set` | 424 | 0 (contiene `subsys[7]` y `e_cset_node[7]`) |
| `cgroup` | 1920 | 0 (contiene `subsys[7]` y `e_csets[7]`) |
| `cgroup_subsys_state` | 232 | 0 |
| `net` | 4160 | 0 |
| `sk_buff` | 240 | 8 (4 en `sk_buff` + 4 en structs anidados; `nf_trace` ya presente en bit 131:2) |
| `mnt_namespace` | 120 | 0 |
| `cgroup_subsys` | 248 | 0 |

Observaciones directas:

- `CGROUP_SUBSYS_COUNT = 7` en baseline: arrays `subsys[7]` en `css_set` (offset 0) y `cgroup` (offset 728), `e_cset_node[7]` (offset 152), `e_csets[7]` (offset 808).
- `task_struct`: reserves libres `android_kabi_reserved2…8` (56 bytes, offsets 3584…3632; `reserved1` está ocupado por `dmabuf_info`).
- `sk_buff.nf_trace` ya está presente en baseline porque `CONFIG_NETFILTER_XT_TARGET_TRACE=y` activa la misma condición `#if` que `NF_TABLES` (`include/linux/skbuff.h:972`).
- `net` contiene `struct netns_nf nf` (224 B en offset 2384) y `struct netns_ct ct`; `netns_nftables` no existe con `NF_TABLES=n`.

## 7. Reproducibilidad (comandos)

```sh
# 1) Fuente
curl -fL "https://android.googlesource.com/kernel/common/+archive/0908354dac1b8a65a215da1ca0c9c78dcd83014f.tar.gz" -o common.tar.gz
mkdir src && tar xzf common.tar.gz -C src
# 2) Config y whitelist (símbolos __versions de los 852 .ko stock)
zcat config.gz > out-baseline/.config
python3 - <<'PY'  # genera abi_symbollist.raw (5 555 símbolos) -> src/ y out-baseline/
...
PY
# 3) Build baseline
source env.sh
make -C src O=$PWD/out-baseline ARCH=arm64 LLVM=1 LLVM_IAS=1 olddefconfig
time make -C src O=$PWD/out-baseline ARCH=arm64 LLVM=1 LLVM_IAS=1 -j3 vmlinux
# 4) Módulo testigo + verificación KMI
make -C src O=$PWD/out-baseline ARCH=arm64 LLVM=1 LLVM_IAS=1 modules_prepare
make -C src O=$PWD/out-baseline ARCH=arm64 LLVM=1 LLVM_IAS=1 M=$PWD/dummy modules
python3 /tmp/opencode/archpad/tools/check-kmi.py out-baseline/Module.symvers dummy \
        stock_vendor_dlkm ramdisk_extract/lib/modules
```

Artefactos en host: `/tmp/opencode/kbuild/` (`src/`, `out-baseline/`, `stock_vendor_dlkm/`, `ramdisk_extract/lib/modules/`, `dummy/`, `analysis/`). Nada se escribió en el dispositivo.
