# Storage layout — current and proposed

## Current `sda` tail (verified read-only)

GPT uses 4096-byte logical LBAs. Linux sysfs reports starts/sizes in 512-byte
units; values below are converted exactly by dividing by eight.

| Partition | Start LBA | End LBA | 4096-B LBAs | Bytes |
|---|---:|---:|---:|---:|
| `super` | 241.152 | 3.649.023 | 3.407.872 | 13.958.643.712 |
| `userdata` | 3.649.024 | 64.167.930 | 60.518.907 | 247.885.443.072 |

`userdata` reaches the current GPT `last_usable_lba` exactly.

## Proposed arithmetic — not approved and not executable

| Region | Start LBA | End LBA | 4096-B LBAs | Bytes |
|---|---:|---:|---:|---:|
| `userdata` | 3.649.024 | 14.134.783 | 10.485.760 | 42.949.672.960 (40 GiB) |
| alignment gap | 14.134.784 | 14.135.295 | 512 | 2.097.152 |
| YupeiLinux ext4 | 14.135.296 | 64.167.930 | 50.032.635 | 204.933.672.960 (~190,859 GiB) |

La alineación propuesta es de 4 MiB. No se modifica `super` ni ninguna
partición anterior.

## Restricción de filesystem

Android `userdata` está cifrada mediante FBE y usa F2FS. No existe un camino
fiable soportado para reducir in-place este F2FS cifrado. Por tanto, el diseño
seguro debe asumir:

1. backup lógico de datos Android;
2. desmontaje total;
3. recreación de la entrada GPT de `userdata` con 40 GiB;
4. recreación/formateo soportado por Android;
5. restauración lógica y validación de FBE;
6. creación separada de ext4 para YupeiLinux.

Reducir únicamente la entrada GPT destruiría el filesystem actual y está
prohibido.

## Checkpoint

Esta tabla solo es un diseño matemático. No se escribirá hasta disponer de ROM
exacta, backup lógico Android, prueba fastboot/fastbootd, procedimiento de
rollback revisado y aprobación humana explícita.
