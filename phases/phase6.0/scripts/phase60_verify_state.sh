#!/bin/sh
# Read-only verification of the Phase 6.0 hardware/audio profile.
# Run on the device over the USB-NCM telnet shell; prints key=value evidence.
echo "=== identity"
echo "device_utc=$(date -u +%FT%TZ)"
echo "uptime=$(cat /proc/uptime)"
echo "boot_id=$(cat /proc/sys/kernel/random/boot_id)"
uname -a
echo "=== profile"
cat /etc/yupei-profile 2>&1 || true
echo "=== systemd"
echo "systemd_state=$(systemctl is-system-running 2>&1 || true)"
echo "failed_units=$(systemctl --failed --no-legend --no-pager 2>/dev/null | wc -l)"
systemctl --failed --no-legend --no-pager 2>&1 || true
for u in yupei-qcom-lpm.service yupei-powerkey.service yupei-gnome-shell.service yupei-pd-mapper.service yupei-audiopd.service yupei-dsp.service yupei-audio-modules.service; do
    printf '%s enabled=%s active=%s\n' "$u" "$(systemctl is-enabled "$u" 2>&1 || true)" "$(systemctl is-active "$u" 2>&1 || true)"
done
echo "=== lpm"
echo "sleep_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null || echo absent)"
echo "prediction_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/prediction_disabled 2>/dev/null || echo absent)"
echo "current_driver=$(cat /sys/devices/system/cpu/cpuidle/current_driver 2>/dev/null || echo absent)"
echo "current_governor=$(cat /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null || echo absent)"
echo "=== buttons"
grep -E '^(qcom_pon|pm8941_pwrkey|xiaomi_hall|frpc_adsprpc|machine_dlkm|sia91xx_dlkm|spf_core_dlkm) ' /proc/modules 2>&1 || true
for name in gpio-keys pmic_pwrkey pmic_resin; do
    echo -n "input_${name}="; grep -l "\"$name\"" /sys/class/input/input*/name 2>/dev/null | wc -l
done
ls -l /dev/input/event* 2>&1 | head -30
echo "=== desktop / power"
echo "display bl_power=$(cat /sys/class/backlight/panel0-backlight/bl_power 2>/dev/null || echo absent) dpms=$(cat /sys/class/drm/card0-DSI-1/dpms 2>/dev/null || echo absent) drm=$(grep -m1 'active=' /sys/kernel/debug/dri/0/state 2>/dev/null | tr -d '[:space:]' || echo absent)"
echo "graphical=$(systemctl is-active graphical.target 2>&1 || true) multi_user=$(systemctl is-active multi-user.target 2>&1 || true)"
ps -eo pid,user,args | grep -E '[g]nome-shell|[g]sd-media-keys|[y]upei-powerkey|[y]upei-session-manager|[p]ipewire|[w]ireplumber' | head -30
echo "logind_power=$(systemctl show -p HandlePowerKey --value 2>/dev/null || true)"
echo "=== audio core"
for r in /sys/class/remoteproc/remoteproc*; do
    [ -e "$r/state" ] || continue
    echo "remoteproc $(basename "$r") name=$(cat "$r/name" 2>/dev/null) state=$(cat "$r/state" 2>/dev/null)"
done
echo "--- /proc/asound/cards"; cat /proc/asound/cards 2>&1
echo "--- /proc/asound/pcm"; cat /proc/asound/pcm 2>&1 | head -80
echo "--- /dev/snd"; ls -la /dev/snd 2>&1
echo "--- audio nodes"; ls -ld /dev/aud_pasthru_adsp /dev/apr_apps2 /dev/msm_audio_ion* /dev/fastrpc* 2>&1 || true
echo "--- audio modules"; grep -E '^(spf_core_dlkm|audio_pkt_dlkm|audpkt_ion_dlkm|gpr_dlkm|machine_dlkm|sia91xx_dlkm|sia91xx_tuning_dlkm|wsa884x_dlkm|aw882xx_dlkm|tas25xx_dlkm|frpc_adsprpc) ' /proc/modules 2>&1 | head -60
echo "--- ADSP firmware links"; ls -l /lib/firmware/adsp.mdt /lib/firmware/adsp_dtb.mdt /vendor/dsp/adsp 2>&1 | head -20
echo "--- audio user services"
systemctl status yupei-pd-mapper.service yupei-audiopd.service yupei-dsp.service yupei-audio-modules.service --no-pager -l 2>&1 | head -120
echo "--- audio recent logs"
journalctl -b -u yupei-pd-mapper.service -u yupei-audiopd.service -u yupei-dsp.service -u yupei-audio-modules.service --no-pager 2>&1 | tail -120
echo "=== PipeWire/WirePlumber (as yupei)"
UID_N=$(id -u yupei)
setpriv --reuid="$UID_N" --regid="$UID_N" --init-groups env XDG_RUNTIME_DIR="/run/user/$UID_N" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$UID_N/bus" wpctl status 2>&1 | head -120
echo "=== dmesg audio/button"
dmesg 2>/dev/null | grep -iE 'tuna-mtp|snd|asoc|AudioReach|audio_pkt|aud_pkt|gpr|adsp|fastrpc|qrtr|spf|sipa|wsa|wcd|q6|pon|pwrkey' | tail -160
