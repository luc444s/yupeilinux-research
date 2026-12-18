# Checkpoint 4.3 — Turnip/Zink on Adreno 825

Rootfs v5 SHA-256:
`e0db382d15de2ad447239d8b1f5264d723058c68fb5d984ef0dd2815a0bbff6d`.

## Hardware acceleration proof

`gpu-validation.raw` records direct device evidence:

- Vulkan device `Turnip Adreno (TM) 825`, ID `0x44030000`;
- Mesa Turnip driver from commit `b5ba6d998c`;
- Zink renderer `zink Vulkan 1.4(Turnip Adreno (TM) 825 (MESA_TURNIP))`;
- 30 off-screen 3200×2136 passes at 253.7 fps;
- centre pixel `64,128,191 (correct)`, exit status 0;
- no `llvmpipe` or `lavapipe` renderer;
- systemd remains `running`, with zero failed units.

`gpu-load.raw` additionally samples 95–99% through KGSL during a sustained
load, proving that work reaches the physical GPU.

## Stability limitation

An intentionally oversized 3000-draw batch without intermediate flushes
triggered `gpu timeout ctx 1 ts 1`, a KGSL snapshot and Vulkan device loss.
This failure is retained in the evidence and is not treated as success.

The driver recovered: `gpu-recovery.raw` shows 120, 300, 600 and 1200-pass
tests all returning status 0 with correct pixels. The 120-pass test is Yupei
Arch's default workload. The timeout must still be investigated during the
performance/stability checkpoint; ordinary hardware rendering is nevertheless
directly proven.

**Checkpoint 4.3 basic acceleration: PASS, with stress limitation recorded.**
