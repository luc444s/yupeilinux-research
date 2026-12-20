# Phase 8.5 — Auditoría y procedimiento de restauración de HyperOS

Estado: **auditoría y plan completados; NO ejecutado. Requiere aprobación
explícita antes de formatear `userdata`, reescribir `metadata` o escribir
`misc`.**

Documentos:

- [`ROM_AUDIT.md`](ROM_AUDIT.md) — estado actual de GPT, backups verificados,
  auditoría completa de la ROM `OS4.0.2.0.XPZMIXM` y riesgos.
- [`RESTORE_PLAN.md`](RESTORE_PLAN.md) — procedimiento exacto de escritura,
  comandos, particiones afectadas, validación, rollback y riesgos.

Scripts:

- `scripts/restore-android-data.sh` — dry-run por defecto; `--apply` exige
  `--confirm-userdata-wipe=I_APPROVE_WIPE_USERDATA_40G`.
- `scripts/receive-rootfs-backup.py` — receptor HTTP PUT con verificación
  SHA-256 y sin sobrescritura.
- `scripts/save-rootfs-backup.sh` — empaquetado lógico de Debian en `/run`.

Resultado de la auditoría:

- GPT actual verificada contra hashes de los sectores primario y secundario.
- Backups previos de GPT y particiones críticas revalidados completos.
- Backup lógico actualizado de Debian: `697.111.269` bytes, SHA-256
  `67b9758dab275832b73bf70850a89433708fc0c704c6bbe8e7bbe85d36497b8e`,
  en `/mnt/no-tocar/yupei-phase8/backups/phase8.5/rootfs-live-20261220T042403Z.tar.gz`.
- `userdata.img` stock mide 45 GiB y **no cabe** en `userdata` de 40 GiB.
- Se validó en host F2FS sparse de exactamente 40 GiB con features stock
  (`encrypt, verity, extra_attr, project_quota, quota_ino, casefold`).
- Plan mínimo: reescribir `metadata` (64 MiB), `userdata` (F2FS 40 GiB) y
  `misc` (ceros); no tocar GPT, `super`, imágenes de arranque ni firmware.

Evidencia: `evidence/`, `backups/current-gpt/`.
