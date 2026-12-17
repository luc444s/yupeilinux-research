# YUPEI_GUNYAH_INTERNALS — Gunyah en Xiaomi Pad 8 (`yupei`): análisis estático de `hyp_a` / `hyp_b`

**Dispositivo:** Xiaomi Pad 8 `yupei` (SM8735P, Snapdragon 8s Gen 4), HyperOS `OS4.0.2.0.XPZMIXM` (global), slot activo `_b`, kernel `6.6.118-android15-8-g0908354dac1b-ab16143355-4k`. Acceso root obtenido con Magisk 31.1 (solo para lectura del dispositivo).

**Método:** volcado **exclusivamente de lectura** de `/dev/block/by-name/hyp_a` y `/dev/block/by-name/hyp_b` mediante `su -c 'cat …'` (no se escribió firmware ni se ejecutaron hipercalls experimentales). Análisis en host con `readelf`, `strings`, desensamblador Capstone, y comparación con módulos `.ko` extraídos, `/proc/kallsyms`, nodos del device-tree y fuentes públicas. Etiquetas usadas:

- **[OBS]** evidencia directa observada en los artefactos del dispositivo.
- **[SRC]** evidencia de código fuente público (repos clonados / kernel GKI).
- **[INF]** inferencia razonada a partir de evidencia directa.
- **[HYP]** hipótesis no verificada.
- **[?]** desconocido.

Artefactos locales del análisis (host): `/tmp/opencode/gunyah/`
(`hyp_a.img`, `hyp_b.img`, `hyp_a.strings`, `hyp_b.strings`, `mods/*.ko`, `kallsyms_modules.txt`, `src/gunyah-hypervisor/`, `src/gunyah-resource-manager/`, `src/kernel/`).

---

## 0. Resumen ejecutivo

- [OBS] `hyp_a` y `hyp_b` son dos ELF64 AArch64 **static-PIE**, de 8 388 608 bytes cada uno, con **entrypoint `0x80000000`**, **sin section headers**, y con un segmento final `PT_NULL` que contiene un **certificado MBN/cadena de firma de Qualcomm** (fecha de la firma: 26–28 de agosto de 2026).
- [OBS] Las dos ranuras tienen builds distintos:
  - `hyp_a`: cadena `gunyah-057528a0f perf`, `OEM_IMAGE_UUID_STRING=Q_SENTINEL_0xf5ad6b6b03609c7d Oct 29 2025 08:38:55 gunyah-057528a0f perf`, `TZ.XF.5.29-00450-PAKALA-1.111359.3`.
  - `hyp_b` (**slot activo `_b`**): `gunyah-93b130d12 perf`, `OEM_IMAGE_UUID_STRING=Q_SENTINEL_0x889835fb3ecf1e2e Aug 26 2026 19:41:15 gunyah-93b130d12 perf`, `TZ.XF.5.29-00450-PAKALA-1.111359.7`.
- [OBS] El ELF `hyp_b` contiene, además del hipervisor (`gunyah-hypervisor`, `Hypervisor cold boot, version: …`), cadenas y rutas de código del **Resource Manager** (`gunyah-resource-manager`, `src/resource-manager.c`, `src/rpc/rm-rpc.c`, `src/vm_creation/…`): el componente RM viaja dentro de la imagen de `hyp`. [INF] coherente con el nodo DT `/hypervisor/qcom,resource-manager-rpc@…` bajo `/hypervisor` y con que el kernel nombre al nodo como `hypervisor:qcom,resource-manager-rpc@…`.
- [OBS] El análisis de cadenas del binario muestra **coincidencias sustanciales** con las fuentes públicas `quic/gunyah-hypervisor` y `quic/gunyah-resource-manager`: 39 de 72 cadenas con forma de ruta fuente existen con el mismo sufijo en esos repos, y **823 de 3 162 cadenas ≥12 caracteres aparecen verbatim** en su código. Las rutas ausentes son mayoritariamente `platform/qcom/src/*` (capa Qualcomm) y algunos ficheros de runtime.
- [OBS] Los identificadores de build `gunyah-93b130d12` y `gunyah-057528a0f` **no existen** como commits en el historial público de `quic/gunyah-hypervisor` (consulta API GitHub); no hay correspondencia exacta commit↔binario. La correspondencia es de **linaje/estructura**, no de revisión.
- [OBS] Lado kernel conviven dos capas:
  1. El driver **GKI `drivers/virt/gunyah/`** (`gunyah_rsc_mgr`, `gunyah`, `vm_mgr`, `rsc_mgr_rpc`, `gunyah_vcpu`): `gunyah_rm_call`, `gunyah_rm_alloc_vmid`, `gunyah_hypercall_*`, etc. están compilados en el kernel (sin etiqueta de módulo en `/proc/kallsyms`) y `gunyah_rsc_mgr` está *bound* a `hypervisor:qcom,resource-manager-rpc@5007a0b8390e031e`, con dispositivo misc `/dev/gunyah` (minor 260).
  2. Módulos propietarios Qualcomm `gh_*` cargados (`gh_rm_drv`, `gh_msgq`, `gh_dbl`, `gh_arm_drv`, `gh_virt_wdt`, `gunyah_loader`, `hvc_gunyah`, `gh_ctrl`, `gh_irq_lend`, `gh_mem_notifier`, `gh_panic_notifier`, `gh_rm_booster`, `gh_tlmm_vm_mem_access`, `qrtr_gunyah`) y driver de plataforma `gh_secure_vm_loader`.
- [OBS] El ABI de hipercalls está documentado públicamente (repo del hipervisor, `docs/api/gunyah_api.md` + ficheros `.hvc`): HVC con el **Call-ID en el inmediato de la instrucción `hvc`** (rango reservado `#0x6000`–`#0x61ff`), argumentos/resultados en `x0…x7`, error en `x0`; `hypervisor_identify` es `call_num 0x0`; `vcpu_run` `0x65`; `addrspace_map` `0x2b`; `msgqueue_send` `0x1b`; etc. [INF] los `gunyah_hypercall_*` del kernel GKI mapean 1:1 a esas operaciones documentadas.
- [OBS] Restricciones del host: el DT del hipervisor declara la VM HLOS (`qcom,gunyah-vm-id`), hay propiedades `qcom,primary-vm`, y las cadenas del binario muestran un marco de **Access Control (`AC`/`TZBSP_AC_*`, `ACCheckAndLockHLOSRegion`, `SIP_SHM_BRIDGE_*`)** y **autenticación PIL vía SMC a TZ** que no aparecen en los repos públicos. Es la capa propietaria que limita qué puede hacer el host Android y que exige firmware firmado para las VMs.

---

## 1. Imágenes originales `hyp_a` / `hyp_b`

### 1.1 Identidad y tamaños [OBS]

| Imagen | Tamaño | SHA-256 | Construcción embebida | Versión TZ embebida |
|---|---:|---|---|---|
| `hyp_a.img` | 8 388 608 B | `6d1d6aa2df8f8f33036c60eec876c9a826a1e86d09deb9d7e24251002837f1bd` | `gunyah-057528a0f perf` · Oct 29 2025 08:38:55 · UUID `Q_SENTINEL_0xf5ad6b6b03609c7d` | `TZ.XF.5.29-00450-PAKALA-1.111359.3` |
| `hyp_b.img` | 8 388 608 B | `9d0e1d8603e28f390b1483f24d03e11e454f350333a96812c14304c7a3df6eca` | `gunyah-93b130d12 perf` · Aug 26 2026 19:41:15 · UUID `Q_SENTINEL_0x889835fb3ecf1e2e` | `TZ.XF.5.29-00450-PAKALA-1.111359.7` |

- [OBS] `cmp` entre ambas: difieren en 704 037 bytes repartidos en 52 754 rangos. No es solo la firma: son builds distintos de la misma familia.
- [OBS] Cadenas adicionales de versión presentes en ambas: `OEM_IMAGE_VERSION_STRING=ip-10-195-200-158` (a) / `ip-10-195-205-162` (b), `2025-02-14 06:10:46 UTC` (a) / `2025-11-24 05:56:10 UTC` (b) (timestamp adicional incrustado; **no** coincide con la fecha del UUID de compilación; [?] su origen exacto), `HYP Version Info: %s`, `OEM Version Info: %s`, `Resource Manager version: %s (%s)`, `Hypervisor cold boot, version: {:s} ({:s})`, `DevCfgVersionInfo`, `HypXVersion`, `HypX Version Not Supported!`.
- [INF] `ip-10-195-*-*` tiene forma de host de granja de compilación (10.x privada); no es un identificador público.
- [OBS] `hyp_b` es la ranura activa: `ro.boot.slot_suffix=_b` y el kernel en ejecución corresponde al sistema `OS4.0.2.0.XPZMIXM` (build del 19-nov-2026, posterior a la firma de `hyp_b` del 26-ago-2026).

### 1.2 Diferencia entre `hyp_a` y `hyp_b` en cadenas [OBS]

Ambas comparten el mismo conjunto de rutas y formato de mensajes; la diferencia de cadenas es de 4 líneas (`strings -n 5`: 5131 en `hyp_a`, 5135 en `hyp_b`), consistente con una evolución menor del mismo código base (nuevas cadenas de versión/TZ), más que con un cambio de arquitectura. [INF]

---

## 2. Estructura ELF, segmentos y entrypoint

### 2.1 Cabecera ELF (idéntica en `hyp_a` y `hyp_b`) [OBS]

```
Clase:            ELF64
Datos:            little endian
Tipo:             ET_DYN (Position-Independent Executable)
Máquina:          AArch64
Entry point:      0x80000000
Program headers:  7 × 56 bytes en offset 64
Section headers:  none (e_shoff=0, e_shnum=0)
```

- [OBS] No hay section headers ni tabla de símbolos utilizable. La sección `PT_DYNAMIC` es mínima: `RELASZ=31104`, `RELACOUNT=1295`, `TEXTREL`, `SYMTAB=0xf2000`, `STRTAB=0xf2048` (`STRSZ=43`), `GNU_HASH`; no hay nombres de funciones/símbolos recuperables del ELF.
- [OBS] El entrypoint (`0x80000000`) coincide con el `p_paddr` del primer `PT_LOAD`, no con su `p_vaddr` (`0`): convención de dirección física de Qualcomm; el código arranca en el offset de fichero `0x1000`.

### 2.2 Program headers (idénticos en ambas imágenes) [OBS]

| # | Tipo | Flags | Offset | VAddr | PAddr | FileSz | MemSz | Align |
|---:|---|---|---:|---:|---:|---:|---:|---:|
| 0 | NULL | 0x07000000 | 0x0 | 0 | 0 | 0x1c8 | 0 | 0 |
| 1 | LOAD | **RWX** | 0x1000 | 0x0 | 0x80000000 | 0xf4000 | 0xf4000 | 0x1000 |
| 2 | DYNAMIC | RW | 0xf4000 | 0xf3000 | 0x800f3000 | 0x190 | 0x190 | 0x8 |
| 3 | LOAD | RW | 0x104000 | 0x204000 | 0x80204000 | 0x20000 | 0x5dab0 | 0x1000 |
| 4 | TLS | RW | 0x123030 | 0 | 0 | 0 | 0xcec | 0x10 |
| 5 | LOAD | R | 0x124000 | 0xe00000 | 0x80e00000 | 0x60000 | 0x60000 | 0x1000 |
| 6 | NULL | 0x02000000 | 0x184000 | 0 | 0 | 0x2e78 | 0x2e78 | 0x1000 |

- [OBS] `ph1` es código/datos RWX (sin W^X en esta imagen); `ph5` es un bloque `R` de 384 KiB en `0xe00000` que contiene las cadenas y tablas de sólo lectura (las cadenas del binario están aquí); `ph3` RW con `memsz` > `filesz` (BSS).
- [OBS] `ph6` (tipo `NULL`, no cargable) en el offset `0x184000` contiene una **estructura de certificado/firma Qualcomm**: cadenas legibles `Qualcomm Technologies, Inc.`, `Qualcomm Cryptographic Operations`, `SRoT MBN v7 Image Signing Root CA`, `CASS - SBL4`, `San Diego`, fechas `260826203820Z` / `280826203820Z` (26-ago-2026 → 28-ago-2026). [INF] es el bloque de firma MBN (cadena de certificados) que autentica la imagen `hyp` en el arranque seguro; su presencia y fechas son coherentes con `ro.boot.secureboot=1` y con la fecha de compilación `Aug 26 2026` de `hyp_b`.
- [OBS] El resto del fichero hasta los 8 MiB (`0x186e78`–`0x200000`) es relleno a cero.

### 2.3 Entrypoint (desensamblado de `hyp_b`, Capstone) [OBS]

Primeras instrucciones en `0x80000000` (offset de fichero `0x1000`):

```
0x80000000  mov  x10, #0x1800
0x80000004  movk x10, #0x3040, lsl #16
0x80000008  msr  sctlr_el2, x10          ; SCTLR_EL2 = 0x30401800
0x8000000c  nop
0x80000010  adr  x1, #0x800d35c8
0x80000014  str  x0, [x1]                ; guarda x0 (puntero de arranque, p.ej. DTB)
0x80000018  mov  x11, #0x8004
0x8000001c  movk x11, #0x1fc, lsl #16    ; x11 = 0x1fc008004
0x80000020  ldr  w10, [x11]
0x80000024  and  w10, w10, #7
0x8000002c  adr  x9, #0x800d37b4
0x80000030  str  w10, [x9]
0x80000034  mov  x18, #0xc000
0x80000038  movk x18, #0x10c, lsl #16    ; x18 = 0x10c00000
0x8000003c  cmp  w10, #0
0x80000040  b.ne #0x80000050
0x80000044  ldr  w0, [x18, #4]
0x80000048  ands w0, w0, #1
0x8000004c  b.eq #0x800000d4
...
0x80000080  bl   #0x800000e0
```

- [INF] Es un prólogo de arranque en **EL2**: fija `SCTLR_EL2`, guarda el argumento de arranque `x0`, lee un registro de identificación/afinidad (máscara `& 7`, típico de CPU/clúster), lee un registro de plataforma en `0x10c00000` y bifurca según la CPU. El valor exacto de `x0` ([?] DTB de hipervisor vs. puntero de arranque Qualcomm) no se puede determinar sin ejecución/trazado.
- [OBS] En el barrido lineal del segmento de código (`ph1`, 0xf4000 bytes) con Capstone se cuentan pocas instrucciones privilegiadas “de frontera”: **2 `hvc`** (en `0x8000383c` y `0x80003d64`), **1 `smc`** (en `0x80042b54`) y **2 `eret`**. `vbar_el2`/`esr_el2`/`elr_el2`/`hpfar_el2` y `hcr_el2`, `vttbr_el2`, `sctlr_el2`, `ich_lr*_el2`, GIC virtual (`icc_*_el1` desde EL2), temporizador (`cnthp_ctl_el2`) aparecen como accesos a system registers. [INF] La imagen no despacha hipercalls por una instrucción `hvc` propia por cada llamada: el hipervisor **atrapa** el `hvc` del invitado por la tabla de vectores EL2 y lee `ESR_EL2`/`ELR_EL2`; las 2 `hvc` del binario son llamadas salientes (probablemente desde código RM/runtime empotrado) y el `smc` una llamada al TZ/EL3 (PIL, watchdog o servicio Qualcomm). El recuento por barrido lineal puede incluir datos interpretados como código [HYP].

---

## 3. Strings, metadatos y correspondencia con código público

### 3.1 Volumen y categorías [OBS]

- `strings -n 5`: 5 131 (`hyp_a`) / 5 135 (`hyp_b`). `strings -n 4`: 3 162 cadenas ≥12 caracteres en `hyp_b` usadas para la comparación.
- Categorías presentes:
  - **Versiones/compilación** (§1, §2.2).
  - **Rutas de fichero fuente C** (72 cadenas con forma de ruta, §3.2).
  - **Mensajes de log/error de hipervisor** (p. ej. `Hypervisor cold boot, version: {:s} ({:s})`, `Stack corruption detected in EL2`, `Translation fault`, `Access flag fault`, `Permission fault`, `VM {:d}`, `WDT Control: VM {:d}, enable {:d}`, `sve_supported`).
  - **Resource Manager / RPC / IPC**: `Resource Manager version: %s (%s)`, `rm_rpc_receive_from_rm`, `Error: failed to handle doorbells`, `Error: failed to handle msgqueues`, `Error: failed to handle msgqueue pairs`, `Error: failed to handle rm rpcs`, `doorbell:`, `doorbell_send`, `doorbell_receive`, `msgqueue`, `accept_memparcel`, `memparcel: acl[%d]…`.
  - **VM config / creación**: `hlos_vm_config`, `hlos_vm_create ret=%d`, `platform vm_config`, `vm_config`, `/hypervisor/qcom,doorbell`, `qcom,gunyah-vm-config` y regex `^/(qcom,|gunyah-)vm-config(/(interrupts|memory|vcpus))?$`, `allocated vmid=%d`, `attach VMID %d to SMMU`, `patch SMMU node`, `map_cfgcpio`, `map_dtb`.
  - **Access Control / TZ / PIL (Qualcomm)**: `ACCheckAndLockHLOSRegion`, `ACCommitLockHLOSRegion`, `AC_ERR_*`, `TZBSP_AC_ERR_*`, `TZBSP_AC_TZ_DDR_MMU_MAP_FAILED`, `soc_ac_get_aperture_cpu_vms`, `VM {:d} denied call SIP_SHM_BRIDGE_CREATE`, `SIP_SHM_BRIDGE_DELETE`, `PIL auth reset smc call`, `PIL init image smc call`, `PIL set mem area smc call`, `Making SMC call TZ_SECURE_WDOG_TRIGGER_ID`, `HYP_AC_OEM_Heap`, `qhee_ac_memory_info_type`, `hyp_ac_heap_size`, `is_ac_hlos_modem_supported`, `is_qupv3_ac_stubbed`, `QUP_AC_PROPS`.
  - **Compatibles DT** (usados por el propio RM): `qcom,gunyah-vm-config`, `qcom,gunyah-doorbell`, `qcom,gunyah-doorbell-source`, `qcom,gunyah-hvc`, `qcom,gunyah-message-queue`, `qcom,gunyah-shm-doorbell`, `qcom,gunyah-vm`, `qcom,gunyah-address-space`, `qcom,gunyah-capability`, `qcom,gunyah-vm-id`, `qcom,gunyah-vm-id-1.0`, `qcom,gunyah-hypervisor-1.0`.
  - **Runtime auxiliar empotrado**: `src/auxvec.c`, `src/fs.c`, `src/ioctl.c`, `src/mmap.c`, `src/read_write.c`, `src/process_env.c`, `src/preempt/preempt.c`, `src/elf/elf.c`, `src/log_buf.c`, `src/timer.c` → [INF] una pequeña biblioteca de ejecución/loader (probablemente del RM / “root VM” empotrado) en la misma imagen.

### 3.2 Correspondencia de rutas fuente con los repos públicos [OBS]+[SRC]

Se clonaron (`/tmp/opencode/gunyah/src/`):

| Repo | HEAD clonado | Descripción |
|---|---|---|
| `quic/gunyah-hypervisor` | `bed2973` (2026-11-13) | Hipervisor Gunyah tipo-1 (Qualcomm Innovation Center) |
| `quic/gunyah-resource-manager` | `9988021` (2026-05-07) | Resource Manager (“Root VM”) para Gunyah |
| `quic/gunyah-support-scripts` | `9924250` (2026-11-13) | Documentación/scripts (referencia) |
| `quic/gunyah-c-runtime` | `13bb72c` (2026-06-01) | Runtime C bare-metal para VMs Gunyah |

Comparación automática de las 72 cadenas tipo ruta de `hyp_b.strings` contra los ficheros de esos repos (coincidencia por sufijo de ruta):

- **39** rutas existen en los repos públicos (ej.: `arch/armv8/src/smc.c`, `arch/armv8/src/vm_mgnt_arch.c`, `arch/gicv3/src/irq_gic.c`, `src/resource-manager.c`, `src/rpc/rm-rpc.c`, `src/rpc/rm-rpc-fifo.c`, `src/rpc/rm-rpc-msgqueue.c`, `src/vm_mgnt/vm_mgnt.c`, `src/memparcel/memparcel.c`, `src/memparcel/mem_region.c`, `src/irq_manager/irq_manager.c`, `src/vm_config/vm_config.c`, `src/vm_creation/vm_creation.c`, `src/utils/{dict,vector,range_list,address_range_allocator}.c`, `src/process_env.c`, `src/preempt/preempt.c`, `src/elf/elf.c`, `src/log.c`, `src/string_util.c`, `src/dt/{dto_construct,dt_overlay}.c`, `src/hyp/memextent.c`, `src/guid_parser.c`, `src/event/event-isr.c`).
- **32** rutas no existen en los repos públicos (más 1 falso positivo `.gnu.h`): casi todas bajo **`platform/qcom/src/…`** (`boot_info.c`, `hyp_assign.c`, `memparcel.c`, `mpd.c`, `mpd/sanitiser.c`, `platform_qcom.c`, `platform_qcom_smc.c`, `platform_rtc.c`, `smc_invoke.c`, `smc_waitq.c`, `uart_qupv3.c`, `vgic.c`, `vm_client.c`, `vm_config.c`, `vm_config_minidump.c`, `vm_creation/{dtb_selection,pil_image}.c`, `vm_dt.c`, `vm_memory.c`), más `platform_info.c`, `src/{auxvec,fs,ioctl,mmap,read_write,timer,log_buf}.c`, `arch/armv8/src/{generic_timer,gicv3}.c`, `src/vm_config/vm_config_smmu.c`, `src/vm_creation/vm_creation_{pv_time,smmu}.c`. [INF] La capa `platform/qcom` es **código propietario Qualcomm no publicado**; el resto no aparecer en el snapshot público indica que el árbol interno Qualcomm y el público han divergido (o son módulos internos).

Comparación de mensajes (subcadena verbatim en el texto de las fuentes públicas): **823 de 3 162** cadenas ≥12 caracteres de `hyp_b` aparecen literalmente en `quic/gunyah-hypervisor` + `quic/gunyah-resource-manager` (ej.: `Stack corruption detected in EL2`, `Translation fault`, `WDT Control: VM {:d}, enable {:d}`, `partition_map_and_add_heap to root partition failed`, `Address size fault`, `sve_supported`). [INF] Confirma que `hyp_b` está construido sobre el mismo árbol de código Gunyah/RM que los repos públicos, con extensiones Qualcomm.

### 3.3 Búsqueda de los commits de compilación en los repos públicos [OBS]

- `GET api.github.com/repos/quic/gunyah-hypervisor/commits/93b130d12` → *No commit found for SHA*.
- `GET …/commits/057528a0f` → *No commit found for SHA*.
- [INF] `gunyah-93b130d12` / `gunyah-057528a0f` son identificadores de build internos Qualcomm (probablemente del repositorio interno, no del espejo público `quic/*`). No es posible fijar una revisión pública exacta ni afirmar correspondencia 1:1 de parches; la correspondencia es estructural.

---

## 4. Componentes del kernel asociados

### 4.1 Device-tree relevante [OBS]

Leído en `/proc/device-tree` (root, solo lectura):

```
/hypervisor
  compatible = "qcom,gunyah-hypervisor-1.0", "qcom,gunyah-hypervisor", "simple-bus"
  qcom,gunyah-vm
    compatible = "qcom,gunyah-vm-id-1.0", "qcom,gunyah-vm-id"
    qcom,vmid  = 0x00000003          (celda big-endian; impreso como 50331648 en lectura LE)
    qcom,vendor = "Qualcomm"
  qcom,resource-manager-rpc@5007a0b8390e031e
    compatible = "gunyah-resource-manager", "qcom,resource-manager-1-0", "qcom,resource-manager"
    props: reg, interrupts, qcom,free-irq-start, qcom,is-full-duplex,
           qcom,rx-message-size, qcom,rx-queue-depth, qcom,tx-message-size, qcom,tx-queue-depth
  qcom,gh-watchdog
    compatible = "qcom,gh-watchdog"
/soc
  gh-secure-vm-loader@0 : compatible "qcom,gh-secure-vm-loader"; qcom,firmware-name = "trustedvm"
  gh-secure-vm-loader@1 : compatible "qcom,gh-secure-vm-loader"; qcom,firmware-name = "oemvm"     (qcom,vmid = 1)
  gh-secure-vm-loader@2 : compatible "qcom,gh-secure-vm-loader"; qcom,firmware-name = "cpusys_vm" (qcom,vmid = 2)
  qcom,gh-qtimer@1742b000
  qcom,gh-rm-booster
  qcom,gunyah-panic-notifier  (compatible "qcom,gh-panic-notifier", incluye propiedad qcom,primary-vm)
  qcom,qrtr-gunyah-oemvm / qcom,qrtr-gunyah-tuivm
```

- [OBS] El kernel declara la VM de Android como `qcom,gunyah-vm-id` con **vmid = 3**. [INF] Es la VM “HLOS”/primaria vista por Gunyah; el valor concreto (3) puede ser una asignación Qualcomm por SoC/plataforma.
- [OBS] El nodo RM está colgado de `/hypervisor/` y su `reg` ocupa 8 celdas de 32 bits en dos direcciones de 64 bits (`0x5007a0b8390e031e`, `0x5007a0b8390e69aa` en lectura cruda) — [INF] direcciones de las colas tx/rx de mensajes del msgqueue del RM, coherentes con el protocolo de msgqueue descrito abajo.
- [OBS] `gh-secure-vm-loader@0..2` no son compatibles de los drivers públicos: cargan el firmware firmado de `trustedvm`, `oemvm` (deshabilitado en la práctica) y `cpusys_vm` (ver también §8).

### 4.2 Drivers GKI `drivers/virt/gunyah` compilados en el kernel [OBS]+[SRC]

`/proc/kallsyms` (root) muestra, **sin etiqueta de módulo** (compilados en el `Image` del kernel):

- Hipercalls: `gunyah_hypercall_hyp_identify`, `gunyah_hypercall_bell_send`, `gunyah_hypercall_bell_set_mask`, `gunyah_hypercall_msgq_send`, `gunyah_hypercall_msgq_recv`, `gunyah_hypercall_addrspace_map`, `gunyah_hypercall_addrspace_unmap`, `gunyah_hypercall_memextent_donate`, `gunyah_hypercall_vcpu_run`.
- RM/VM: `gunyah_rm_call`, `gunyah_rm_alloc_resource`, `gunyah_rm_free_resource`, `gunyah_rm_notifier_register/unregister`, `gunyah_rm_get/put`, `gunyah_rm_mem_share`, `gunyah_rm_mem_reclaim`, `gunyah_rm_alloc_vmid`, `gunyah_rm_dealloc_vmid`, `gunyah_rm_vm_reset/start/stop/configure/init`, `gunyah_rm_vm_set_boot_context`, `gunyah_rm_vm_set_firmware_mem`, `gunyah_rm_vm_set_demand_paging`, `gunyah_rm_vm_set_address_layout`, `gunyah_rm_get_hyp_resources`, `gunyah_rm_get_vmid`, `gunyah_rm_tx`, `gunyah_rm_rx`, `gunyah_rm_try_complete_message`, `gunyah_dev_ioctl`, `gunyah_dev_vm_mgr_ioctl`, `gunyah_vm_mmio_write`, `gunyah_vm_add_io_handler`, `gunyah_vm_function_register/unregister`, `gunyah_vm_add_resource_ticket`, `gunyah_gup_setup_demand_paging`, `gunyah_vm_get/put`, `gunyah_vm_ioctl`, etc.

Los ficheros públicos equivalentes en `android15-6.6` (`kernel/common`, `drivers/virt/gunyah/`): `gunyah.c`, `gunyah_vcpu.c`, `gunyah_qcom.c`, `gunyah_platform_hooks.c`, `gunyah_irqfd.c`, `gunyah_ioeventfd.c`, `rsc_mgr.c`, `rsc_mgr.h`, `rsc_mgr_rpc.c`, `vm_mgr.c`, `vm_mgr.h`, `vm_mgr_mem.c` + `include/linux/gunyah.h` y `arch/arm64/include/asm/gunyah.h`. Búsqueda de los nombres de símbolos del dispositivo en esos ficheros → coincidencias directas (p. ej. `gunyah_hypercall_hyp_identify` en `gunyah.c`/`gunyah.h`, `gunyah_rm_call`/`gunyah_rm_alloc_vmid`/`gunyah_rm_vm_configure` en `rsc_mgr_rpc.c`, `gunyah_hypercall_vcpu_run`/`gunyah_vm_mmio_write` en `gunyah_vcpu.c`). [INF] El kernel del dispositivo incorpora el driver Gunyah del árbol común Android 15‑6.6 (serie 6.6.118) sin cambios de nombres visibles.

### 4.3 Bindings observados [OBS]

```
/sys/bus/platform/drivers/gunyah/hypervisor
    -> …/devices/platform/hypervisor                         (gunyah.c; el probe exige arch_is_gunyah_guest()=true,
                                                              lo que confirma que Linux corre como invitado de Gunyah)
/sys/bus/platform/drivers/gunyah_rsc_mgr/hypervisor:qcom,resource-manager-rpc@5007a0b8390e031e
    -> …/devices/platform/hypervisor/hypervisor:qcom,resource-manager-rpc@5007a0b8390e031e
/sys/class/misc/gunyah/device  -> …/hypervisor:qcom,resource-manager-rpc@…   (minor 260, /dev/gunyah rw-rw-rw-)
/dev/qgunyah  (minor 270, crw------- root)                                   [INF] nodo Qualcomm (gh_* / qvirt)
/dev/gunyah   (misc del rsc_mgr GKI: gunyah_dev_ioctl / gunyah_dev_vm_mgr_ioctl)
```

- [OBS] `/proc/kallsyms` (root) incluye también los símbolos de los módulos propietarios cargados: `gh_rm_drv` (225 símbolos no locales: `gh_rm_drv_probe`, `gh_rm_tx/rx`, `gh_rm_console_*`, `gh_rm_get_this_vmid`, `gh_firmware_is_legacy`, etc.), `gh_msgq` (`gh_msgq_send/recv/register/…`, `gh_msgq_rx_isr`, `gh_msgq_tx_isr`), `gh_dbl` (`gh_dbl_send/set_mask/rx_register/…`), `gh_arm_drv` (`gh_get_irq/gh_get_virq/gh_put_irq/…`), `gh_virt_wdt`, `gunyah_loader` (214 símbolos), `gh_ctrl`, `gh_irq_lend`, `gh_mem_notifier`, `gh_panic_notifier`, `gh_rm_booster`, `gh_tlmm_vm_mem_access`, `hvc_gunyah`, `qrtr_gunyah`.
- [OBS] `/sys/bus/platform/drivers/` muestra además `gh_panic_notifier`, `gh_rm_booster`, `gh_secure_vm_loader`, `gh_tlmm_vm_mem_access`, `qcom_gunyah_qrtr`.
- [OBS] Se extrajeron y analizaron los `.ko` presentes en `/vendor_dlkm/lib/modules`: `gh_ctrl.ko`, `gh_irq_lend.ko`, `gh_mem_notifier.ko`, `gh_panic_notifier.ko`, `gh_rm_booster.ko`, `gh_tlmm_vm_mem_access.ko`, `hvc_gunyah.ko`. El resto de módulos `gh_*`/`gunyah_loader` están cargados pero su `.ko` no está en `/vendor_dlkm/lib/modules` ni `/vendor/lib/modules` (probablemente primer stage en `vendor_boot`; no verificado aquí). [INF]
- [OBS] `hvc_gunyah.ko` contiene funciones de consola (`gh_hvc_notify_add/del`, `gh_hvc_get_chars/put_chars`, `gh_hvc_flush`, `gh_hvc_vm_state`) y datos `gh_hv_ops`, `gh_hvc_data`, `gh_hvc_nb` — [INF] es el puente de consola/HVC de Qualcomm para la VM, no la implementación de las hipercalls (esas son las funciones `gunyah_hypercall_*` del kernel GKI).

---

## 5. ABI de hipercalls e interfaces HVC

### 5.1 Documentación pública (repo `quic/gunyah-hypervisor`) [SRC]

`docs/api/gunyah_api.md` (4 712 líneas) define:

- **Convención de llamada HVC AArch64**: AAPCS64 para registros; el **Call-ID va codificado en el inmediato de la instrucción `hvc`**, en el rango reservado **`hvc #0x6000` … `hvc #0x61ff`** (explícitamente distinto de `HVC #0` con call-id en `x0`). Argumentos/resultados en `x0…x7`; registro de error en `x0` (convención `X0` = error, valores de retorno en `X1…X7`), `-1` = hipercall no implementada; registros `x18–x28` preservados; SIMD/FP/SVE preservados (no usados por el ABI).
- **Tipos comunes**: CapID (entero opaco por CSpace), Size, VMAddr, VMPhysAddr, Access Rights, Virtual IRQ Info (bits 23:0 número de vIRQ, 31:24 VCPU destino), Object Rights (bitmaps por tipo de objeto: Partition/Capability Space/Address Space/Memory Extent/…).
- **Ficheros `.hvc`** (DSL de hipercalls) en `hyp/interfaces/*/*.hvc` y `hyp/core/api/aarch64/hypercalls.hvc`: 97 definiciones `define … hypercall` (93 con `call_num`). Ejemplos de números observados en fuente pública:

| Hipercall (pública) | call_num |
|---|---:|
| `hypervisor_identify` | `0x0` |
| `msgqueue_bind_send_virq` | `0x17` |
| `msgqueue_bind_receive_virq` | `0x18` |
| `msgqueue_unbind_send_virq` | `0x19` |
| `msgqueue_unbind_receive_virq` | `0x1a` |
| `msgqueue_send` | `0x1b` |
| `cspace_delete_cap_from` | `0x22` |
| `cspace_copy_cap_from` | `0x23` |
| `cspace_revoke_cap_from` | `0x24` |
| `addrspace_attach_thread` | `0x2a` |
| `addrspace_map` | `0x2b` |
| `addrspace_unmap` | `0x2c` |
| `cspace_attach_thread` | `0x3e` |
| `vcpu_run` | `0x65` |
| `vcpu_run_check` | `0x68` |
| `power_system_suspend` | `0x70` |

Familias presentes en la fuente pública (nombres): `addrspace_*` (`configure`, `map`, `unmap`, `update_access`, `attach_vdevice`, `trigger_msi`, …), `cspace_*`, `memextent_{configure,configure_derive,donate,modify}`, `msgqueue_*` (`configure`, `send`, `receive`, `flush`, `bind_*_virq`, …), `doorbell_{send,mask,receive,reset,bind_virq,unbind_virq}`, `vcpu_run`, `vcpu_run_check`, `scheduler_yield`, `power_{cpu_suspend,system_suspend}`, `prng_get_entropy`, `vgic_*`, `vrtc`, `watchdog`, `sdei_get_error_flags`, `trace_configure`, plus interfaces de virtio/virtio_iommu/viommu/vpm.

### 5.2 Lado kernel del dispositivo [OBS]

Funciones exportadas en `/proc/kallsyms` del dispositivo (kernel GKI, sin módulo) y su correspondencia con la interfaz pública [INF]:

| Símbolo en el dispositivo | Operación Gunyah documentada (pública) |
|---|---|
| `gunyah_hypercall_hyp_identify` | `hypervisor_identify` (call 0x0) — devuelve `api_info` + flags (API versión/variante) |
| `gunyah_hypercall_bell_send` | `doorbell_send` |
| `gunyah_hypercall_bell_set_mask` | `doorbell_mask` |
| `gunyah_hypercall_msgq_send` | `msgqueue_send` |
| `gunyah_hypercall_msgq_recv` | `msgqueue_receive` |
| `gunyah_hypercall_addrspace_map` | `addrspace_map` |
| `gunyah_hypercall_addrspace_unmap` | `addrspace_unmap` |
| `gunyah_hypercall_memextent_donate` | `memextent_donate` |
| `gunyah_hypercall_vcpu_run` | `vcpu_run` |

- [SRC] `include/linux/gunyah.h` del kernel GKI define `struct gunyah_hypercall_hyp_identify_resp { u64 api_info; u64 flags[3]; }`, `GUNYAH_API_V1 1`, máscaras `GUNYAH_API_INFO_API_VERSION_MASK`, `GUNYAH_API_INFO_BIG_ENDIAN`, `GUNYAH_API_INFO_IS_64BIT`, `GUNYAH_API_INFO_VARIANT_MASK`, y `gunyah_api_version()`; `drivers/virt/gunyah/gunyah.c` imprime `Running under Gunyah hypervisor %llx/v%u` y rechaza versiones ≠ `GUNYAH_API_V1`. [OBS] El nodo `gunyah` está *bound* en el dispositivo (§4.3), y [INF] por el flujo del driver el `hypervisor_identify` del dispositivo devuelve API v1, aunque el mensaje concreto no quedó en el anillo de `dmesg` (probablemente sobreescrito).
- [OBS] En `hyp_b` el desensamblado lineal sólo muestra **2 `hvc`** y **1 `smc`** (§2.3). [HYP] El hipervisor no usa `hvc` propio para despachar llamadas: decodifica el `hvc` del invitado vía vector EL2 (`ESR_EL2.EC=0x16`); las instrucciones `hvc` halladas corresponden a código del RM/runtime empotrado llamando hacia el hipervisor, y el `smc` a una llamada al EL3/TZ (p. ej. `TZ_SECURE_WDOG_TRIGGER_ID`/PIL/AC, coherente con las cadenas de §3.1). **No se ha verificado en el binario** la tabla numérica completa de Call-IDs del dispositivo (requiere análisis de flujo de los vectores EL2); se toma la numeración de la documentación pública como referencia compatible, marcada como **[SRC]/[HYP]**.

### 5.3 `hvc_gunyah.ko` [OBS]

Símbolos locales: `gh_hvc_console_init`, `gh_hvc_notify_add/del`, `gh_hvc_notify_console_chars`, `gh_hvc_get_chars`, `gh_hvc_put_chars`, `gh_hvc_flush`, `gh_hvc_put_work_fn`, `gh_hvc_vm_state`, objetos `gh_hv_ops`, `gh_hvc_data`, `gh_hvc_nb`. [INF] Es el soporte de consola HVC de Qualcomm (VM `hvc` para consola), separado del mecanismo de hipercalls del driver GKI. Contiene una referencia al módulo `gh_hvc_vm_nb`.

---

## 6. Resource Manager, msgqueue y doorbells

### 6.1 Evidencia en la imagen `hyp_b` [OBS]

- Presencia de cadenas del RM: `Resource Manager version: %s (%s)`, `src/resource-manager.c`, `src/rpc/rm-rpc.c`, `src/rpc/rm-rpc-fifo.c`, `src/rpc/rm-rpc-msgqueue.c`, `rm_rpc_receive_from_rm`, `Error: failed to add hlos rm rpc vdevice, err(%x)`, `Error: failed to handle rm rpcs`, `hlos_vm_create ret=%d`, `hlos_vm_config`, `allocated vmid=%d`.
- Comunicación: `doorbell`, `doorbell_send`, `doorbell_receive`, `doorbell_mask`, `doorbell_reset`, `doorbell_bind_virq`, `doorbell_unbind_virq`, `msgqueue`, `Error: failed to handle doorbells`, `Error: failed to handle msgqueues`, `Error: failed to handle msgqueue pairs`, `Error: failed to alloc doorbell config`, `Error: failed to alloc msgqueue_pair config`, `Error: failed to save compatible in msgqueue node`; nodos `/hypervisor/qcom,doorbell`, `/hypervisor/qcom,doorbell-source`; DT compatibles `qcom,gunyah-doorbell`, `qcom,gunyah-doorbell-source`, `qcom,gunyah-message-queue`, `qcom,gunyah-shm-doorbell`, `qcom,gunyah-hvc`.
- Memoria entre VMs: `memparcel: acl[%d]…`, `accept_memparcel`, `accept_memparcel_fixed`, `Error: failed to process memparcel %#x: %d`, `memparcel: donate to mp extent failed`, `memparcel: Donate to new owner failed`, `Error: failed to accept firmware memparcel`, `Error: failed to accept image memparcel`, `map_cfgcpio: memparcel_map_rm failed`, `map_dtb: memparcel_map_rm failed`, `apply_oem_mmio_passthrough_patches: …`, `Invalid passthrough irq:%u of vmid:%u`.
- Interrupciones: `IRQ_RELEASED: VM %d: IRQ %d / H %#x`, `NOTIFY_VM_IRQ_RELEASED: VM %d`, `interrupt.c`/`irq_manager` (ruta pública), `doorbell_bind_virq`, `vgic`.

### 6.2 Protocolo RM RPC (fuente GKI `rsc_mgr.c` / `rsc_mgr_rpc.c`) [SRC]

- Cabecera RPC de 8 bytes empaquetada: `u8 api; u8 type; __le16 seq; __le32 msg_id;` — `RM_RPC_API_VERSION=1`, `RM_RPC_HEADER_WORDS=sizeof(hdr)/4=2`, `RM_RPC_API=VERSION|HEADER_WORDS`; tipos `CONTINUATION=0`, `REQUEST=1`, `REPLY=2`, `NOTIF=3`; `GUNYAH_RM_MAX_NUM_FRAGMENTS=62`; tamaño de mensaje de msgqueue `GUNYAH_RM_MSGQ_MSG_SIZE=240` y payload `=240−8=232` bytes.
- Cabecera de respuesta añade `__le32 err_code` con `GUNYAH_RM_ERROR_*` (0=OK, 0xFFFFFFFF=UNIMPLEMENTED, etc.).
- IDs de mensaje observados en la fuente GKI `rsc_mgr_rpc.c`: `MEM_LEND=0x51000012`, `MEM_SHARE=0x51000013`, `MEM_RECLAIM=0x51000015`, `MEM_APPEND=0x51000018`; `VM_ALLOC_VMID=0x56000001`, `VM_DEALLOC_VMID=0x56000002`, `VM_START=0x56000004`, `VM_STOP=0x56000005`, `VM_RESET=0x56000006`, `VM_CONFIG_IMAGE=0x56000009`, `VM_INIT=0x5600000b`, `VM_GET_HYP_RESOURCES=0x56000020`, `VM_GET_VMID=0x56000024`, `VM_SET_BOOT_CONTEXT=0x56000031`, `VM_SET_FIRMWARE_MEM=0x56000032`, `VM_SET_DEMAND_PAGING=0x56000033`, `VM_SET_ADDRESS_LAYOUT=0x56000034`. `VM_STOP_FLAG_FORCE_STOP=BIT(0)`, `VM_STOP_REASON_FORCE_STOP=3`.
- [INF] El kernel del dispositivo, al tener los mismos símbolos y el binding `gunyah_rsc_mgr` activo, usa este protocolo sobre el msgqueue/doorbell declarado en el nodo DT `qcom,resource-manager-rpc@…` (`qcom,rx-message-size`, `tx-message-size`, `*-queue-depth`, `qcom,free-irq-start`, `qcom,is-full-duplex`, `interrupts`).
- [OBS] Existe además una segunda implementación Qualcomm (`gh_rm_drv.ko`, `gh_msgq.ko`, `gh_dbl.ko`, `gh_arm_drv.ko`) con funciones `gh_msgq_send/recv/register`, `gh_dbl_send/set_mask/rx_register/tx_register`, `gh_rm_tx/rx`, `gh_rm_call`-equivalente y su propio misc `/dev/gunyah`? [INF] convive con la GKI: `/proc/misc` muestra **dos** nodos (`gunyah` 260 y `qgunyah` 270), y los módulos Qualcomm están cargados. La asignación exacta de qué cliente usa cada pila (p. ej. AVF/qvirt usando la Qualcomm vs. kernel GKI) no se ha determinado en este análisis [?].

---

## 7. Capacidades de creación y administración de VMs

### 7.1 Lo que expone el RM (imagen `hyp_b`) [OBS]+[SRC]

Cadenas/rutas que muestran implementación de:
- **Creación de VMs**: `src/vm_creation/vm_creation.c` (público), `vm_creation_rtc.c`, `vm_creation_smmu.c` (no público), `vm_creation_pv_time.c` (no público), `platform/qcom/src/vm_creation/dtb_selection.c`, `pil_image.c` (no públicos), `vm_firmware/vm_firmware.c`, `vm_config/vm_config.c`, `vm_config_smmu.c`, `vm_config_rtc.c`, `dtb_parser.c`, `src/vm_dt/vm_dt.c`, `src/vm_dt/dt_overlay.c`, `src/vm_ipa/vm_ipa.c`, `src/vm_passthrough_config/vm_passthrough_config.c`, `src/vm_mgnt/vm_mgnt.c`, `platform/qcom/src/vm_memory.c`, `platform/qcom/src/vm_client.c`, `platform/qcom/src/vm_config.c`, `vm_config_minidump.c`.
- **Mensajes**: `allocated vmid=%d`, `hlos_vm_create ret=%d`, `create_dt_nodes: vmid %d, %s (%d), error %d`, `Error: image memparcel is not exclusive to VM`, `Error: phdr %d is outside image memparcel`, `Error: firmware-address unspecified for memparcel %d`, `Failed to attach VMID {:d} to SMMU: err {:d}`, `Failed to patch SMMU node: VMID %d, error %d`, `doorbell: cannot setup peer as itself`, `doorbell: config not identical between two VMs`, `Memory is not owned by VMID: %d, uInputAddr : %x, Size : %x`, `VM {:d} denied call SIP_SHM_BRIDGE_CREATE/DELETE`.
- **Recursos/parcelas**: `memparcel: acl[%i] duplicate vmid`, `memparcel: acl[%d]: invalid vmid or rights`, `memparcel: attr_list[%i] duplicate vmid`, `accept_memparcel*`, `IRQ_RELEASED`/`NOTIFY_VM_IRQ_RELEASED`, `attach VMID … to SMMU`.

[INF] El RM de `hyp_b` implementa el ciclo completo de VM Gunyah: parseo del `vm-config` desde DT/overlay, selección de DTB, carga/autenticación de imagen (PIL vía TZ SMC), asignación de VMID, configuración de SMMU/IPA/passthrough, concesión de memparcelas (share/lend/accept/reclaim con ACL), doorbells, msgqueues, IRQs virtuales, vCPU y RTC/PV-time. Correspondencia con el repo público `quic/gunyah-resource-manager` en las rutas comunes (§3.2).

### 7.2 Lo que expone el kernel GKI al espacio de usuario [OBS]+[SRC]

- `/dev/gunyah` (misc de `rsc_mgr.c`) con `gunyah_dev_ioctl` → `gunyah_dev_vm_mgr_ioctl`; `vm_mgr.c` implementa `gunyah_dev_ioctl_create_vm` y las operaciones de VM (`gunyah_vm_ioctl`, `gunyah_vm_mmio_write`, `gunyah_vm_add_io_handler`, `gunyah_vm_function_register`, `gunyah_vm_add_resource_ticket`, `gunyah_vm_get/put`, demand paging con `gunyah_gup_setup_demand_paging`, `gunyah_vm_parcel_to_paged`). [INF] API estilo KVM/VMM (crosvm/qcrosvm) para crear y ejecutar VMs gestionadas por el RM.
- `/dev/qgunyah` (minor 270, root) — [INF] segundo nodo, probablemente de la pila Qualcomm `gh_*` (usado por qvirt/qcrosvm/AVF).
- [OBS] En `/sys/bus/platform/drivers/` hay `gh_secure_vm_loader` con 3 nodos DT (`trustedvm`, `oemvm`, `cpusys_vm`), y el `qvirtmgr`/`qcrosvm` del dispositivo (analizado aparte) sólo tiene configuradas y en ejecución `trustedvm` y `cpusys_vm`; `oemvm` está deshabilitado y sin imagen. [INF] El host puede crear VMs genéricas vía `/dev/gunyah`/RM, pero las VMs *firmadas* (secure loader) y los servicios Qualcomm están restringidos al conjunto firmado por Qualcomm.

---

## 8. Restricciones impuestas al sistema Android anfitrión

Evidencia directa en `hyp_b`/DT (cadenas y nodos) y en el estado de arranque:

1. **Imagen firmada (MBN)**: `ph6` de `hyp_*` contiene la cadena de certificados Qualcomm (`SRoT MBN v7 Image Signing Root CA`, `CASS - SBL4`, fechas de firma) — [OBS]; el arranque seguro (`ro.boot.secureboot=1`) autentica la imagen `hyp` antes de ejecutarla. [INF]
2. **Access Control (AC) Qualcomm**: cadenas `ACCheckAndLockHLOSRegion`, `ACCommitLockHLOSRegion`, `ACCheckAndUnlockHLOSRegion`, `ACPreAllocateAssignMemory`, `AC RW Mutex …`, `TZBSP_AC_ERR_*`, `TZBSP_AC_TZ_DDR_MMU_MAP_FAILED/UNMAP_FAILED`, `qhee_ac_memory_info_type`, `hyp_ac_heap_size`, `is_ac_hlos_modem_supported`, `is_qupv3_ac_stubbed`, `is_ssc_qup_ac_config_supported`, `soc_ac_get_aperture_cpu_vms`, `ACMapMemoryRange error during camera unassign`. [INF] El hipervisor/RM consultan y bloquean rangos de memoria/recursos del HLOS y de las VMs contra una base de datos de control de acceso gestionada con TZ (`TZBSP_AC_*`, `QHEE`), con regiones HLOS “lock/unlock” y aperturas (“aperture … cpu vms”). Es una capa propietaria ausente en los repos públicos que limita qué memoria/IRQs/dispositivos puede usar cada VM.
3. **Autenticación PIL vía TZ/SMC**: cadenas `PIL auth reset smc call`, `PIL init image smc call`, `PIL set mem area smc call`, `PIL set state smc call`, `PIL unlock smc call … failed for proc id %d as TZ is busy`, `%s: PIL auth reset smc call 0x%x to tz failed`. [INF] La carga de firmware de VM (`vm_creation/pil_image.c`) requiere llamadas SMC al TZ (EL3) para autenticar/desbloquear la imagen: no se puede cargar firmware de VM arbitrario sin firma aceptada por TZ.
4. **VMs “secure” separadas y con firmware firmado**: nodos `/soc/gh-secure-vm-loader@0..2` con `qcom,firmware-name` `trustedvm`/`oemvm`/`cpusys_vm` y compatibles `qcom,gh-secure-vm-loader` (no están en el driver público); la carga usa `request_firmware` de `<vm>.mdt` + `.bNN` y el driver `gh_secure_vm_loader` (símbolos `gh_secure_vm_loader` driver). [OBS] [INF] Sólo esas VMs (y con firmware presente/firmado) pueden arrancar por esa vía; `oemvm` no tiene firmware en el sistema.
5. **Propiedad `qcom,primary-vm`** en el nodo `qcom,gunyah-panic-notifier` [OBS] — [INF] marca la VM primaria/HLOS (Android) como propietaria del canal de notificación de pánico; el hipervisor/VM pares pueden notificar a la primaria.
6. **Restricción de hypercalls entre VMs**: cadena `VM {:d} denied call SIP_SHM_BRIDGE_CREATE/DELETE` [OBS] muestra que hay llamadas SMC/SIP permitidas sólo a ciertas VMs (p. ej. sólo primary/root pueden crear/borrar *SHM bridges*); [INF] el RM/hyp validan el VMID emisor.
7. **Separación de SMMU/IPA por VMID**: `Failed to attach VMID {:d} to SMMU`, `Failed to patch SMMU node`, `apply_oem_mmio_passthrough_patches: Invalid VMID:%d`, `SID does not belong to primary VM` [OBS] — [INF] el passthrough de dispositivos sólo se concede a la VM primaria/HLOS y con validación de SID/VMID.
8. **Memoria no poseída por la VM**: `Memory is not owned by VMID: %d …`, `ACCheckAndLockHLOSRegion … IPA … Size`, `memparcel: acl[…] invalid vmid or rights` [OBS] — [INF] el RM comprueba ACL/ownership de memparcelas y rangos IPA antes de mapear.
9. **Versión del hipervisor “HypX”**: cadenas `HypXVersion`, `HypX Version Not Supported!`, `DevCfgVersionInfo` [OBS] — [INF] comprobación de versión/matriz de compatibilidad de hypercalls o “HypX” (extensión Qualcomm de features); semántica exacta no determinada [?].

---

## 9. Diferencias respecto a las implementaciones públicas de Qualcomm Gunyah

| Aspecto | Público (`quic/gunyah-hypervisor` + `gunyah-resource-manager`) | Dispositivo `yupei` (`hyp_b`) |
|---|---|---|
| Arquitectura | Hipervisor EL2 + RM como “Root VM” en repos separados | [OBS] La imagen `hyp_b` contiene código/cadenas de **ambos** (hipervisor y RM) en un solo ELF; [INF] integrados en la partición `hyp` |
| Plataforma | `platform/{arm_pl011,iommu,qemu,fvp,stubs}` en RM | [OBS] `platform/qcom/src/*` propietario: `hyp_assign`, `mpd`/`sanitiser`, `pil_image`, `dtb_selection`, `vm_config_minidump`, `platform_qcom_smc`, `uart_qupv3`, `vgic`, `platform_rtc`, `smc_invoke`, `smc_waitq`, `vm_client`, `vm_memory`, `vm_dt` |
| Seguridad/arranque | Builds `configure.py` para FVP/QEMU; sin certificado MBN en el ELF | [OBS] Segmento `PT_NULL` con certificado MBN Qualcomm (Root CA, CASS‑SBL4, firma 26‑28 ago 2026); [INF] autenticación en arranque seguro |
| Control de acceso | No presente en los repos públicos | [OBS] Marco `AC`/`TZBSP_AC_*`/`QHEE`/`ACCheck…HLOSRegion`/`SIP_SHM_BRIDGE_*` en cadenas |
| Autenticación de imágenes de VM | Carga de imágenes desde memoria/FDT en RM público | [OBS] `pil_image.c`, SMC de autenticación PIL a TZ, `gh_secure_vm_loader` con nodos DT por VM |
| Drivers kernel | `drivers/virt/gunyah` (GKI / guest driver) del árbol común | [OBS] Conviven el driver GKI (`gunyah_rsc_mgr`, `gunyah`, `/dev/gunyah`) **y** módulos Qualcomm `gh_rm_drv`, `gh_msgq`, `gh_dbl`, `gh_arm_drv`, `gh_virt_wdt`, `gunyah_loader`, `gh_*` + `/dev/qgunyah` |
| Herramientas VMM | `gunyah-support-scripts`, `crosvm-gunyah` (público/mirrors), `qemu-gunyah` | [OBS] `qcrosvm` (fork propietario en `/system_ext/bin/qcrosvm`) con rutas `vendor/qcom/opensource/crosvm-gunyah/src/main.rs`; `qvirt-service(_rs)` |
| Identificadores de build | commits públicos (`bed2973`, `9988021`); sin `93b130d12`/`057528a0f` | [OBS] `gunyah-93b130d12 perf` (activo) / `gunyah-057528a0f perf` (otra ranura); no presentes en el repo público |
| Extras | — | [OBS] `HypXVersion`, `MPD Sanitiser`, `minidump`, `DevCfgVersionInfo`, `OEM_IMAGE_UUID/VERSION_STRING`, `qrtr-gunyah-oemvm/tuivm` |

---

## 10. Huecos e hipótesis abiertas

- **[?]** Número exacto de Call-ID que espera el vector EL2 de `hyp_b` para cada hipercall: no se ha hecho el trazado de flujo del handler de `ESR_EL2`. La tabla de la §5.1 es la de la fuente pública (misma familia de código, 823 cadenas verbatim), pero **no está confirmada byte a byte en el dispositivo**.
- **[?]** Composición exacta de `hyp_b`: qué parte del ELF es hipervisor EL2 y qué parte es RM (¿RM ejecutándose en EL2 como parte del mismo binario o cargado como “root VM” por el propio loader?). Las cadenas de ambos están en el mismo ELF; la dirección `0x80000000` es el entry del hipervisor. [HYP] RM empotrado y ejecutado en el contexto de hipervisor/EL2 o como VM primordial cargada desde el mismo ELF.
- **[?]** Papel de `hvc_gunyah.ko` y de `/dev/qgunyah` en la pila real de AVF/qvirt (consola HVC y segundo nodo propietario) frente al driver GKI: no se ha instrumentado ni ejecutado nada para ver qué cliente usa qué pila.
- **[HYP]** El diseño de control de acceso (`AC`) y PIL con TZ explica las restricciones observadas empíricamente (sólo VMs firmadas `trustedvm`/`cpusys_vm` arrancan; `oemvm` sin firmware; AVF no soporta VMs no protegidas). No se ha verificado la política concreta de Gunyah RM para aceptar/rechazar `vm_configure` de una VM creada desde `/dev/gunyah`.
- **[?]** Fechas embebidas `2025-02-14 06:10:46 UTC` (a) y `2025-11-24 05:56:10 UTC` (b): probablemente timestamps de compilación de algún módulo/subcomponente (p. ej. runtime/compilador) distintos del build UUID; su origen exacto no está determinado.

---

## 11. Referencias y artefactos

**Fuentes públicas usadas** (clonadas en `/tmp/opencode/gunyah/src/`):

- `github.com/quic/gunyah-hypervisor` @ `bed2973` (2026-11-13) — `hyp/`, `docs/api/gunyah_api.md` (ABI HVC), `hyp/core/api/aarch64/hypercalls.hvc`, `hyp/interfaces/*/*.hvc`.
- `github.com/quic/gunyah-resource-manager` @ `9988021` (2026-05-07) — `src/resource-manager.c`, `src/rpc/rm-rpc*.c`, `src/vm_creation/vm_creation.c`, `src/vm_mgnt/vm_mgnt.c`, etc.
- `github.com/quic/gunyah-support-scripts` @ `9924250`; `github.com/quic/gunyah-c-runtime` @ `13bb72c`.
- `android.googlesource.com/kernel/common` rama `android15-6.6`: `drivers/virt/gunyah/{gunyah.c,gunyah_vcpu.c,gunyah_qcom.c,gunyah_platform_hooks.c,gunyah_irqfd.c,gunyah_ioeventfd.c,rsc_mgr.c,rsc_mgr.h,rsc_mgr_rpc.c,vm_mgr.c,vm_mgr.h,vm_mgr_mem.c}`, `include/linux/gunyah.h`, `arch/arm64/include/asm/gunyah.h`.
- Búsqueda de commits: `api.github.com/repos/quic/gunyah-hypervisor/commits/{93b130d12,057528a0f}` → no encontrados.

**Evidencia del dispositivo (solo lectura)**:

- `/dev/block/by-name/hyp_a`, `/dev/block/by-name/hyp_b` → `hyp_a.img`, `hyp_b.img` (SHA-256 §1.1; phdrs/entry §2.2–2.3; firmas §2.2).
- `strings -n 4/5`, `readelf -h/-l/-d`, Capstone (entry y barrido de `hvc`/`smc`).
- `/proc/kallsyms`, `/proc/modules`, `/proc/misc`, `/sys/bus/platform/drivers/*`, `/sys/class/misc/*`, `/proc/device-tree/hypervisor/*`, `/proc/device-tree/soc/*` (root).
- Módulos extraídos: `gh_ctrl.ko`, `gh_irq_lend.ko`, `gh_mem_notifier.ko`, `gh_panic_notifier.ko`, `gh_rm_booster.ko`, `gh_tlmm_vm_mem_access.ko`, `hvc_gunyah.ko` (desde `/vendor_dlkm/lib/modules`).
- No se ejecutaron hipercalls, no se modificó firmware ni particiones; todo el acceso al dispositivo fue de lectura.

**Reproducibilidad (host):**

```sh
adb exec-out "su -c 'cat /dev/block/by-name/hyp_a'" > hyp_a.img
adb exec-out "su -c 'cat /dev/block/by-name/hyp_b'" > hyp_b.img
sha256sum hyp_a.img hyp_b.img
readelf -h -l -d hyp_b.img
strings -n 5 hyp_b.img > hyp_b.strings
# capstone (entry 0x80000000 se mapea a file offset 0x1000, ph1)
```
