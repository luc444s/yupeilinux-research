# Phase 8.2 — Persistent Debian rootfs

## Reversible validation target

The first target is a standalone ext4 filesystem image built from the final
Phase 7.2 rootfs. It is created on host/external storage and does not touch UFS.

```bash
./scripts/build-ext4-rootfs-image.sh
```

Defaults:

- source: Phase 7.2 tarball with pinned SHA-256;
- output: `/mnt/no-tocar/yupei-phase8/rootfs-phase8.2-ext4.img`;
- filesystem label: `YUPEILINUX_ROOT`;
- size: 8 GiB sparse image;
- numeric ownership preserved using the isolated guestfish appliance;
- offline `e2fsck -fn`, filesystem metadata and SHA-256 saved alongside it.

This validates image construction only. Multiple hardware boots, mount-error
fallback and unexpected-power-loss recovery remain required before internal
storage changes.

## Resultado actual

Imagen creada y validada:

- `/mnt/no-tocar/yupei-phase8/rootfs-phase8.2-ext4.img`
- tamaño: 8 GiB;
- label: `YUPEILINUX_ROOT`;
- UUID: `d0a27ce9-2aac-4251-8582-273fb7a2773d`;
- SHA-256: `6126c37c4f2e0020668af2b00456118d90159458fc00e3c5847203fd5a6e5984`;
- `e2fsck -fn`: limpio;
- `/etc/shadow`: UID 0, GID 42, modo 0640 (propiedad preservada).

El primer intento con libguestfs quedó marcado
`rootfs-phase8.2-ext4.img.failed-libguestfs-20261219T1929Z`; falló porque
supermin no tenía permiso de lectura sobre el kernel del host. No es un
artefacto válido.
