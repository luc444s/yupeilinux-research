# Fase 8.7 — `yupei-boot` en Rust

CLI nativa para Android ARM64 y Debian ARM64 en
`phases/phase8.7/yupei-boot/`. Rust estable 1.100.1, edición 2021,
**sin dependencias de crates** (solo `std` y FFI libc), sin demonios, sin
polling, sin HTTP y sin procesos residentes.

## Binarios compilados (release, stripped, LTO, panic=abort)

| Target | Bytes | SHA-256 | Uso |
|---|---:|---|---|
| `aarch64-unknown-linux-gnu` | 398,064 | `8e286e429e5937acc6b9dfae3f77f98ea1894e02f1939fe86baec8c337b7b69f` | Debian `/usr/local/sbin/yupei-boot` |
| `aarch64-linux-android` | 371,536 | `17ac51b86cee57f4d195878af7846e9e482aff85e0b2f2576017015878aed198` | Módulo Magisk `/system/bin/yupei-boot` |

Compilación:
```bash
HOME=/home/lucas PATH=/home/lucas/.cargo/bin:$PATH \
CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc \
cargo build --release --target aarch64-unknown-linux-gnu --manifest-path phases/phase8.7/yupei-boot/Cargo.toml

HOME=/home/lucas PATH=/home/lucas/.cargo/bin:$PATH \
CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=/home/lucas/android-ndk/android-ndk-r27c/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android26-clang \
cargo build --release --target aarch64-linux-android --manifest-path phases/phase8.7/yupei-boot/Cargo.toml
```

## Comandos

```bash
yupei-boot status
yupei-boot doctor
yupei-boot linux [--dry-run]
yupei-boot android [--dry-run]
yupei-boot recovery [--dry-run]
yupei-boot default linux
yupei-boot default android
yupei-boot --help
yupei-boot --version
# interno, usado por systemd oneshot en Debian:
yupei-boot mark-boot-successful [--dry-run]
```

- `status`, `doctor` y cualquier `--dry-run`: **estrictamente solo lectura**
  (abren dispositivos en solo lectura; no ioctl de escritura, no BCB, no reboot).
- `default <os>`: guarda la selección persistente (GPT + UFS boot LUN) sin
  reiniciar. `linux`/`android` hacen la selección y reinician; si ya se está
  ejecutando el SO objetivo con el slot correcto, no reinician.
- `recovery`: selecciona B/Android y escribe BCB `boot-recovery` en `misc`;
  probado solo en `--dry-run` hasta la validación aprobada.
- `mark-boot-successful`: añade el bit `0x40` a las 32 parejas del slot activo
  solo si el SO en ejecución coincide con el slot activo; no escribe si ya está
  marcado. Se ejecuta una vez al arranque mediante unidad systemd oneshot.

Códigos de salida: `0` OK, `1` error de estado/operación, `2` uso incorrecto,
`3` falta root para escribir.

## Backend de selección

Reproduce el Boot Control HAL oficial de Qualcomm (`hardware/qcom/bootctrl`,
LineageOS 24.0-caf), sin offsets inventados:

1. Escanea `sd*` en `/sys/class/block`, lee GPT primaria y secundaria, valida
   firma `EFI PART`, `header_size`, CRC de cabecera y CRC de tabla, y exige que
   las dos tablas sean idénticas.
2. Lista exacta `AB_PTN_LIST` (32 parejas presentes en `sda` y `sde`; no toca
   `countrycode` ni `idmanager`).
3. `set_active`:
   - verifica exactamente un slot activo por pareja;
   - intercambia type GUID de cada pareja y actualiza el byte 54:
     destino `0x3F`, otro `attr & ~0x04`;
   - recalcula CRC de tabla y cabecera;
   - escribe primero tabla/cabecera secundaria con `fsync`, luego primaria;
   - cambia UFS boot LUN con `SG_IO` BSG (`QUERY_ATTR_IDN_BOOT_LU_EN`,
     `func=0x81`, `opcode=0x04`, `idn=0x00`): A=1, B=2;
   - si el ioctl UFS falla, restaura GPT primaria/secundaria original.
4. Comprueba `misc`: `merge_status` Virtual A/B distinto de `NONE/CANCELLED`
   (UNKNOWN=1, MERGING=2) bloquea el cambio de slot. El soporte GVMQ
   (`ro.vendor.bootctrl.enable=true`, BCB `reserved[0..2]`) está implementado,
   pero en este HyperOS está vacío/false y no se usa.
5. `mark-boot-successful` añade `0x40` en las 32 parejas del slot actual.

No lee ni escribe XBL/ABL/Gunyah/TZ/EFS/firmware ni imágenes de arranque.

## Pruebas y métricas realizadas

- Prueba unitaria host `cargo test --release` sobre copias GPT reales
  (`backups/gpt-edges-20261219T185311Z/`): B→A→B, 32 parejas, type GUID
  intercambiados y restaurados, CRC primaria/secundaria válido, `countrycode`
  intacto. Evidencia: `phases/phase8.7/gpt-roundtrip-test.log` — **1 passed**.
- Debian (lectura real, root, evidencia
  `phases/phase8.6/evidence/yupei-boot-readonly-debian.txt`):
  - `--version`, `status`, `doctor`, `linux --dry-run`, `android --dry-run`;
  - slot activo B, 32 parejas, UFS LUN lectura=2, Virtual A/B NONE,
    raíz Debian 190.86 GiB, `boot_a` aún Android (aviso correcto).
- Instalación Debian: `/usr/local/sbin/yupei-boot` (SHA-256 `8e286e42...`),
  symlink `/usr/local/bin/yupei-boot`, unidad
  `/etc/systemd/system/yupei-boot-mark-successful.service` habilitada.
  Arranque en falso como oneshot: `status=0/SUCCESS`, `Memory peak: 1.5M`,
  `CPU: 8ms`, no-op correcto porque el slot activo era B y el SO Debian
  (evidencia `phases/phase8.7/debian-install.log`).
- Android: binario ejecutado en el dispositivo; `--version` y `--help`
  correctos. `status` sin root no puede abrir GPT (esperado). El binario se
  empaquetó en el módulo Magisk (sha idéntico).
- No hay procesos residentes asociados a `yupei-boot`; el único proceso es el
  propio CLI durante su ejecución y la unidad systemd es `Type=oneshot`.

Pendiente hasta aprobación y validación real: cambios de slot efectivos,
métricas de 30 transiciones por dirección, tiempos de arranque reales con
`yupei-boot`, y prueba completa de `recovery`.
