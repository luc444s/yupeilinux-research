# Recovery plan — Phase 8

## Principios

1. No tocar XBL, ABL, Gunyah/hyp, TZ, EFS ni firmware crítico.
2. No asumir EDL disponible.
3. Preferir recuperación por bootloader desbloqueado, fastboot y fastbootd.
4. Verificar producto, slot y SHA-256 antes de cualquier restauración.
5. Nunca restaurar desde directorios marcados `INCOMPLETE_DO_NOT_USE`.

## Evidencia externa disponible

Los backups residen en el host, fuera del UFS que se pretende modificar:

- `backups/gpt-edges-20261219T185311Z/`
- `backups/critical-partitions-20261219T185943Z/`

Incluyen boot/init_boot/vendor_boot/dtbo/vbmeta/recovery de ambos slots,
vbmeta_system A/B, misc, metadata, devinfo, secinfo, keystore, modemst1/2,
fsg, fsc y persist. No incluyen `userdata` completa ni `super` completa.

## Verificación previa obligatoria

```bash
sha256sum -c backups/gpt-edges-20261219T185311Z/SHA256SUMS
sha256sum -c backups/critical-partitions-20261219T185943Z/SHA256SUMS
python3 phases/phase8.1/scripts/validate-gpt-backups.py \
  backups/gpt-edges-20261219T185311Z
```

## Escenarios

### Linux no arranca, GPT intacta

Arrancar temporalmente la imagen YupeiLinux validada mediante `fastboot boot`.
No cambiar slots ni flashear hasta diagnosticar PARTUUID, ext4 y logs.

### Android no arranca, GPT intacta

Entrar en fastboot/fastbootd, leer primero estado A/B y AVB, y comparar hashes.
La restauración de una imagen solo puede hacerse tras identificar exactamente
partición y slot y recibir aprobación explícita.

### GPT inconsistente

Detener todos los arranques y escrituras. Comparar ambos encabezados y CRC con
`GPT_VALIDATION.json`. La restauración de sectores GPT será un procedimiento
separado, calculado por LBA y aprobado explícitamente; nunca usar `sgdisk -e`,
`-o` o una escritura automática por ensayo y error.

### Pérdida de userdata Android

Los backups actuales no preservan los datos de usuario. La estrategia prevista
es recrear `userdata` y restaurar Android mediante mecanismos soportados, por
lo que antes debe existir backup lógico de datos y la ROM fastboot global
exacta verificada.

## Bloqueos actuales

- ROM fastboot exacta no localizada en el host.
- Acceso fastboot y fastbootd de esta sesión todavía no revalidado.
- Backup lógico de datos personales Android pendiente.
- No existe autorización para escribir GPT, formatear o flashear.
