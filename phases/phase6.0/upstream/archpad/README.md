Copied unmodified from `KoryoSony/arch-xiaomi-pad8` commit
`623f98275210b5e65109da1f2cb65686551eaf56` (2026-10-15) for the Xiaomi
Pad 8 (`yupei`) port. These are the build/config-generation scripts used to
produce the AudioReach/FastRPC/pd-mapper userspace and Xiaomi ACDB/mixer
configuration tar balls consumed by `phase60_build_profile.sh`.

The YUPEI Phase 6.0 wrapper `../phase60_audio_build.sh` runs them in an arm64
Arch Linux ARM builder container (`yupei-phase6-arm64`) against the extracted
stock ROM (`STOCK`) and writes artifacts to `AUDIO_OUT`.
