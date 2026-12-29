# Phase 8.4 kernel build artifacts

Archived from `/home/lucas/yupei-kbuild-out-p84` (full build tree is ~1.9 GB
and stays outside git). Full kernel source and the complete `out-p84` archive
are published at https://github.com/luc444s/yupei-kernel-gki
(release `gki-6.6.118-p84`). Reproducible clean build with Clang 18 and the
verified upstream/device diff are documented there in `BUILDING.md` and
`PROVENANCE.md`: the source matches AOSP `kernel/common`
`0908354dac1b8a65a215da1ca0c9c78dcd83014f` exactly except for the generated
`abi_symbollist.raw`; device-specific pieces are config, whitelist, initramfs
and the `Image-p84` initramfs block patch. `Image-p84` was produced by patching
the vendor image, not by a completed clean compile; `build-p84.log` records an
interrupted rebuild (`Terminated`).

| File | SHA-256 |
|---|---|
| `Image-original-85d9f93b` | `85d9f93b261c3776da4b97512bc4f0733ee2c62ae476a6ba61b2040a4831ad76` |
| `Image-p84` | `c5131bb97a1ec90e6427117552d21864678d00da9bd172909fbe2b8f57e6ba97` |
| `Module.symvers-original` | `5fb33787e8a144b47344b532f18b3d9e5e885bc4b868630135afdb67bf82808c` |

`Image-p84` replaces only the compressed embedded initramfs (root discovery by
PARTUUID plus USB NCM recovery shell); kernel code, modules and KMI are
unchanged. `System.map`, `config-p84` and `build-p84.log` come from the same
`out-p84` build tree.
