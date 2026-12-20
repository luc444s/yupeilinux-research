# Phase 8.3 — Internal UFS layout (executed GPT)

## Applied layout on `/dev/sda` (4 KiB logical sectors)

- LBA 1–3: primary GPT header + 64-entry table.
- LBA 64.167.931–64.167.932: secondary GPT table.
- LBA 64.167.935: secondary GPT header.

Verified by reading back each written sector and SHA-256 comparison.

| Partition | Start LBA | End LBA | Size |
|---|---:|---:|---:|
| `userdata` (`sda34`) | 3.649.024 | 14.134.783 | 40 GiB |
| `yupeilinux` (`sda35`) | 14.135.296 | 64.167.930 | 190,86 GiB |

PARTUUID of `yupeilinux`: `6bc33c29-f46b-4907-a02c-b2f598331a4a`.

## Rootfs written to `sda35`

- Ext4 image built from immutable Phase 7.2 rootfs.
- Label: `YUPEILINUX_ROOT`.
- FS UUID: `6bc33c29-f46b-4907-a02c-b2f598331a4a`.
- Ext4 blocks: 50.032.635 × 4096 B = 204.933.672.960 B.
- `e2fsck -fn`: clean.
- Sparse extents transferred and written: 115 extents, 1.872.556.032 bytes.
- Remote writer result: `ROOTFS_WRITE_OK 1872556032 bytes`.

Validated after writing by read-only mount: Debian 13.8, Phase 7.2 profile,
systemd `/sbin/init`, `/dev/sda35` size 187 GiB with 184 GiB free.

## Safety notes

- Android `userdata` is only resized in GPT; its F2FS contents have not been
  reformatted or restored. Android data must be treated as pending restore.
- No XBL, ABL, Gunyah, hyp, EFS, persist or modem firmware was modified.
- Boot partitions have not been flashed yet. Persistent boot was validated via
  non-destructive `fastboot boot`.

## Evidence

- `phases/phase8.3/generated-gpt-plan-20261219/` — exact GPT sectors and plan.
- `phases/phase8.3/scripts/remote-write-rootfs.py` — sparse extent writer.
- `phases/phase8.0/STORAGE_LAYOUT.md` — layout documentation.
