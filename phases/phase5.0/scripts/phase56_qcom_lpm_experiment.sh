#!/bin/sh
# Checkpoint 5.6 controlled qcom_lpm / sleep_disabled experiment (runtime-only).
# Stock HyperOS evidence: init.kernel.post_boot-tuna_default_2_3_2_1.sh and
# init.target.rc write N/n to sleep_disabled (kstrtobool -> false), which
# enables deep states; driver default is true (WFI only).
set -u
. /tmp/phase56_lib.sh
OUTDIR=${OUTDIR:-/tmp/phase56_lpm}
mkdir -p "$OUTDIR"
log "QCOM_LPM EXPERIMENT START OUTDIR=$OUTDIR RUN_SECS=$RUN_SECS"

cleanup() {
    # Runtime rollback of the software settings. Module unload is expected to
    # fail (no module_exit); a clean reboot is the documented full rollback.
    echo 1 > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null || true
    echo menu > /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null || true
    restore_all
}
trap cleanup EXIT INT TERM

dump_lpm() {
    tag=$1
    {
        echo "=== $tag ==="
        echo "driver=$(cat /sys/devices/system/cpu/cpuidle/current_driver 2>/dev/null) governor=$(cat /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null) avail=$(cat /sys/devices/system/cpu/cpuidle/available_governors 2>/dev/null)"
        echo "sleep_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled 2>/dev/null) prediction_disabled=$(cat /sys/devices/system/cpu/qcom_lpm/parameters/prediction_disabled 2>/dev/null)"
        for d in /sys/devices/system/cpu/qcom_lpm/cluster-pd/D*; do [ -d "$d" ] && echo "$(basename $d)/disable=$(cat $d/disable 2>/dev/null)"; done
        echo "params:"
        for p in /sys/devices/system/cpu/cpufreq/policy*; do echo "$(basename $p)=$(cat $p/scaling_governor 2>/dev/null)"; done
        echo "dmesg:"; dmesg | grep -iE 'qcom_lpm|qcom-cpu-lpm|cpuidle: using governor|lpm' | tail -30
    } > "$OUTDIR/lpm_state_${tag}.txt"
}

log "ensure B state (display off, wifi associated, bt disabled)"
display_off
bt_off
wifi_on
conditions LPM_before
dump_lpm before
log "loading qcom_lpm"
/usr/local/sbin/yupei-modload.sh qcom_lpm 2>&1 | tail -20
sleep 3
dump_lpm after_load
conditions LPM_after_load
sleep 5
report_run phase5.6_qcom_lpm_default_sleep_disabled1
conditions LPM_after_default_run

log "controlled change: echo 0 > sleep_disabled (stock HyperOS setting)"
echo 0 > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled
sleep 1
dump_lpm sleep_disabled0
conditions LPM_sleep_disabled0_before
sleep 20
run_triple phase5.6_qcom_lpm_sleep_disabled0_performance
conditions LPM_sleep_disabled0_after
log "rollback: restore sleep_disabled=1, governor=menu"
echo 1 > /sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled
echo menu > /sys/devices/system/cpu/cpuidle/current_governor 2>/dev/null || true
sleep 2
dump_lpm rollback
rmmod qcom_lpm 2>&1 | tee "$OUTDIR/rmmod_attempt.txt" || true
dump_lpm after_rmmod
log "QCOM_LPM EXPERIMENT COMPLETE (clean reboot required to clear qcom_lpm module)"
