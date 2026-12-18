#!/bin/sh
# Executed unchanged over the recovery shell after a cold fastboot boot.
echo __YUPEI_PHASE42_COLD_BEGIN__
uname -a
cat /proc/1/comm
systemctl is-system-running || true
systemctl --failed --no-pager || true
systemctl status dbus.socket dbus.service yupei-devnodes.service \
  yupei-vendor-modules.service yupei-touchd.service --no-pager -l || true
stat -c '%n type=%F %t:%T %U:%G %a' \
  /dev/null /dev/dri/card0 /dev/dri/renderD128 /dev/kgsl-3d0 \
  /dev/xiaomi-touch /dev/uinput /dev/input/event* 2>&1 || true
for event in /sys/class/input/event*; do
  printf '%s name=' "${event##*/}"
  cat "$event/device/name" 2>/dev/null || true
done
ss -ltnp || true
lsmod | grep -E 'msm_drm|msm_kgsl|nt36532|xiaomi_touch|spi_msm|msm_gpi|bam_dma|qcom_dma|sync_fence|msm_hw_fence' || true
journalctl -b -u dbus.socket -u dbus.service -u yupei-devnodes.service \
  -u yupei-vendor-modules.service -u yupei-touchd.service --no-pager -n 200 || true
dmesg | grep -iE 'kgsl|adreno|gmu|msm_drm|nt36532|xiaomi.touch|firmware' | tail -120 || true
echo __YUPEI_PHASE42_COLD_END__
