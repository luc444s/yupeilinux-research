# Phase 8.0 — Storage and boot-chain audit

## Estado

**En curso.** El plan maestro está en
`PHASE8_YUPEILINUX_PERSISTENCE_NATIVE_DUAL_BOOT.md`.

La primera comprobación del host no encontró la tablet conectada ni por ADB ni
por fastboot. Por ello todavía no existe una captura Phase 8.0 vigente de la
GPT. No se ha escrito en el dispositivo ni se ha cambiado el slot.

La tablet también puede auditarse mientras ejecuta YupeiLinux/Debian mediante
el enlace de recuperación USB NCM/Telnet:

```bash
cd phases/phase8.0
./scripts/collect-debian-readonly-audit.sh
```

## Captura de solo lectura

Con HyperOS arrancado, depuración USB autorizada y Magisk disponible:

```bash
cd phases/phase8.0
./scripts/collect-readonly-audit.sh
```

El script:

- exige exactamente un dispositivo ADB autorizado y acceso root;
- resuelve `userdata` mediante `/dev/block/by-name/userdata`;
- recoge tamaños de LUN, sectores, `uevent`, fstab, cifrado, LP/snapshots,
  propiedades AVB y estado Boot Control HAL;
- calcula hashes de las particiones de arranque sin copiarlas;
- escribe exclusivamente en el host bajo `evidence/`;
- no llama a fastboot ni ejecuta escrituras sobre dispositivos de bloque.

## Límites de seguridad actuales

Hasta completar y revisar la auditoría y los backups de Phase 8.1 queda
prohibido ejecutar `fastboot flash`, `fastboot erase`, `fastboot set_active`,
`sgdisk` sobre la tablet, `dd ... of=/dev/block/...`, formateos o resizes.
