# Mesa Turnip/Zink build

This is a Debian ARM64 adaptation of Yupei Arch's `mesa/build-mesa.sh`.
Its graphics choices are unchanged: Wayland only, Zink Gallium, freedreno
Vulkan, both `msm` and `kgsl` KMDs, GBM/EGL/GLVND, no LLVM and no software
driver substitute.

Differences are limited to Debian dependency names, a reproducible Mesa commit
(`b5ba6d998cce717e477eba32a73721c61c4a03f7`, main observed 2026-12-17), and
the required experimental prefix `/opt/yupei/graphics/mesa`.
