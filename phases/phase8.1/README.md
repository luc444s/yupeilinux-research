# Phase 8.1 — Backup and disaster recovery

## Backups válidos en el host

- GPT (primer y último MiB de los seis LUN):
  `backups/gpt-edges-20261219T185311Z/`
- Particiones críticas completas:
  `backups/critical-partitions-20261219T185943Z/`

Las doce copias de bordes GPT tienen exactamente 1 MiB. El validador confirma
en los seis LUN:

- firma `EFI PART` primaria y secundaria;
- CRC32 correcto de ambas cabeceras;
- CRC32 correcto de ambas tablas de entradas;
- GUID de disco coincidente;
- LBA primaria/secundaria recíprocas.

Las 24 imágenes críticas se transfirieron en bloques reanudables y su tamaño
final se comprobó contra sysfs. `SHA256SUMS` identifica todas las imágenes.

Los intentos `185508Z` y `185613Z` están marcados
`INCOMPLETE_DO_NOT_USE.txt` y no son backups válidos.

## Bloqueo pendiente

No se encontró localmente la ROM fastboot global exacta
`OS4.0.2.0.XPZMIXM`. Debe obtenerse y verificarse antes del checkpoint de
escritura. Tener backups de particiones no sustituye una ROM de recuperación
completa ni garantiza acceso EDL.
