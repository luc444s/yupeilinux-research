# GPT audit — Xiaomi Pad 8 (`yupei`)

## Estado de evidencia

| Elemento | Estado | Fuente |
|---|---|---|
| Captura Phase 8.0 vigente | **Realizada desde Debian, solo lectura** | `evidence/phase8.0-debian-audit-20261219T183459Z/` |
| Topología histórica de LUN | Disponible, requiere revalidación | `reports/YUPEI_PHASE3.0_NATIVE_DEBIAN_BOOT.md` |
| GPT primaria/secundaria binaria | No capturada en Phase 8 | Pendiente Phase 8.1 |
| PARTUUID, inicio y tamaño expuestos por kernel | Validados | `02_partition_uevents.txt`, `04_lsblk.txt` |
| Estado A/B | Histórico, no vigente | `reports/YUPEI_PHASE2_RAMBOOT.md` |

## Baseline histórico (no usar para escribir)

La evidencia de Phase 3 observó seis LUN UFS (`sda`–`sdf`). En aquel momento:

- `sda` era el LUN de aproximadamente 256 GB;
- `super` resolvía a `sda33`, con 27.262.976 sectores (aprox. 13 GiB);
- `userdata` resolvía a `sda34`, con 484.151.256 sectores (aprox. 242 GB);
- existían 135 enlaces bajo `/dev/block/by-name`;
- `userdata` era F2FS con FBE/Keymaster;
- el slot activo era `_b`; el slot A figuraba no arrancable en una captura
  anterior y B figuraba successful/bootable.

Estos datos son solamente una referencia histórica. **No se asumirá que
`userdata` sigue siendo `sda34`**, ni que tamaños, slot o metadata continúan
iguales.

## Captura vigente desde YupeiLinux

Captura UTC `2026-12-19T18:34:59Z`, Debian 13.8, kernel personalizado
`6.6.118-4k #20`, systemd en estado `running`. El enlace `by-name` confirma en
esta captura —sin asumirlo de antemano— que `userdata` resuelve a `/dev/sda34`.

### LUN UFS

Todos los LUN reportan sectores lógicos y físicos de 4096 bytes. Los valores
`START` y `SIZE` de sysfs se expresan, como prescribe la ABI de bloques Linux,
en unidades de 512 bytes.

| LUN | Unidades sysfs | Bytes |
|---|---:|---:|
| `sda` | 513.343.488 | 262.831.865.856 |
| `sdb` | 24.576 | 12.582.912 |
| `sdc` | 24.576 | 12.582.912 |
| `sdd` | 16.384 | 8.388.608 |
| `sde` | 3.031.040 | 1.551.892.480 |
| `sdf` | 131.072 | 67.108.864 |

Modelo observado: SK hynix `HN8T171EJKX151`.

### `super` y `userdata`

| PARTLABEL | Nodo actual | PARTUUID | Inicio (512 B) | Tamaño (512 B) | Bytes |
|---|---|---|---:|---:|---:|
| `super` | `/dev/sda33` | `86b7b0eb-4e4c-72d1-d08a-2456aa506236` | 1.929.216 | 27.262.976 | 13.958.643.712 |
| `userdata` | `/dev/sda34` | `e4198da1-e1b9-cf3e-ac82-67bcb8700ad0` | 29.192.192 | 484.151.256 | 247.885.443.072 |

`userdata` termina en la unidad 513.343.447; quedan 40 unidades de 512 bytes
hasta el final del LUN, coherente con espacio reservado para la GPT secundaria.
Esto todavía **no sustituye** una validación de cabecera, tabla y CRC de ambas
copias GPT.

El dispositivo de bloque `userdata` no presenta una firma de filesystem a
Debian, coherente con una capa Android cifrada/FBE. `metadata` sí es F2FS 1.16.
No se ha intentado montar ni descifrar `userdata`.

### Cálculo preliminar, no ejecutable

Exactamente 40 GiB equivalen a 83.886.080 unidades de 512 bytes. Conservando
el inicio actual, el final matemático de una futura `userdata` de 40 GiB sería
113.078.271. Si una futura partición Linux comenzara en la siguiente alineación
de 4 MiB (113.082.368), quedarían aproximadamente 190,859 GiB hasta el final
actual de `userdata`, con un hueco de alineación de 2 MiB.

Este cálculo **no es aún una tabla propuesta**: faltan validar GPT primaria y
secundaria, CRC, F2FS/FBE, backups, restauración Android y política de
alineación antes del checkpoint humano.

### Integridad observada

- No aparecen errores GPT, corrupción, errores UFS/E/S ni errores ext4/F2FS en
  el filtro del `dmesg` capturado.
- Los hashes actuales de `boot_b`, `init_boot_b` y `vendor_boot_b` coinciden
  con la evidencia Phase 3.
- La primera captura agotó el tiempo durante hashes; la segunda alcanzó
  `dtbo_a` antes de cerrarse la sesión Telnet. No se presenta una lista parcial
  como backup completo.

## Datos obligatorios antes de proponer una tabla

1. Tamaño lógico y físico de sector de cada LUN.
2. LBA inicial/final utilizable y ubicación de ambas cabeceras GPT.
3. Para cada entrada: número, PARTLABEL, PARTUUID, LBA inicial/final, sectores,
   bytes y alineación.
4. Resolución actual de todos los enlaces `by-name`.
5. Identificación inequívoca de `userdata`, tipo real de filesystem y capas
   device-mapper/cifrado.
6. Estado de `super`, metadata LP, Virtual A/B y snapshots.
7. Salud UFS y ausencia de errores de E/S/GPT.

Hasta obtener esos datos no se calculará ni aplicará ninguna modificación GPT.
