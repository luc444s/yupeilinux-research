#!/bin/sh
# Read-only benchmark snapshot for yupei-zramd tests (run on Yupei Debian).
set -u
stamp=$(date -u +%FT%TZ)
echo "stamp=$stamp"
echo "uptime=$(cut -d' ' -f1 /proc/uptime)"
for k in MemTotal MemFree MemAvailable Buffers Cached SwapCached Active Inactive Active\(anon\) Inactive\(anon\) Active\(file\) Inactive\(file\) AnonPages Shmem Slab SReclaimable SwapTotal SwapFree; do
    v=$(awk -v k="$k:" '$1==k{print $2}' /proc/meminfo)
    echo "meminfo.$k=${v:-0}"
done
for k in pswpin pswpout pgmajfault workingset_refault_anon pgsteal_anon pgscan_anon pgsteal_kswapd pgscan_kswapd pgsteal_direct pgscan_direct oom_kill allocstall_normal allocstall_movable; do
    v=$(awk -v k="$k" '$1==k{print $2}' /proc/vmstat)
    echo "vmstat.$k=${v:-0}"
done
read -r zmm < /sys/block/zram0/mm_stat
i=0
for v in $zmm; do
    case $i in 0) n=orig_data_size;; 1) n=compr_data_size;; 2) n=mem_used_total;; 3) n=mem_limit;; 4) n=mem_used_max;; 5) n=same_pages;; 6) n=pages_compacted;; 7) n=huge_pages;; 8) n=huge_pages_since;; esac
    echo "zram.mm.$n=$v"; i=$((i+1))
done
read -r zst < /sys/block/zram0/stat
set -- $zst
echo "zram.reads=$1"
echo "zram.read_sectors=$3"
echo "zram.writes=$5"
echo "zram.write_sectors=$7"
read -r zio < /sys/block/zram0/io_stat
set -- $zio
echo "zram.failed_reads=$1"
echo "zram.failed_writes=$2"
echo "zram.notify_free=$4"
for p in /proc/pressure/memory /proc/pressure/cpu /proc/pressure/io; do
    n=${p##*/}
    awk -v n="$n" '$1=="some"{print "psi."n".some.avg10="substr($2,7)"\npsi."n".some.avg60="substr($3,7)"\npsi."n".some.avg300="substr($4,7)"\npsi."n".some.total="substr($5,7)} $1=="full"{print "psi."n".full.avg10="substr($2,7)"\npsi."n".full.avg60="substr($3,7)}' "$p"
done
if [ -r /sys/class/power_supply/battery/status ]; then
    echo "power.status=$(cat /sys/class/power_supply/battery/status)"
    echo "power.capacity=$(cat /sys/class/power_supply/battery/capacity)"
    echo "power.current_now=$(cat /sys/class/power_supply/battery/current_now 2>/dev/null || echo NA)"
    echo "power.voltage_now=$(cat /sys/class/power_supply/battery/voltage_now 2>/dev/null || echo NA)"
fi
for p in /sys/class/power_supply/usb /sys/class/power_supply/wireless /sys/class/power_supply/ucsi-source-psy-soc:qcom,pmic_glink:qcom,ucsi1; do
    [ -r "$p/online" ] && echo "power.$(basename "$p").online=$(cat "$p/online")"
done
# Daemon and kdamond process accounting.
dpid=$(cat /run/yupei-zramd/daemon.pid 2>/dev/null || true)
if [ -n "${dpid:-}" ] && [ -r "/proc/$dpid/stat" ]; then
    awk -v p="$dpid" '{print "daemon.pid="p"\ndaemon.utime_ticks="$14"\ndaemon.stime_ticks="$15"\ndaemon.rss_pages="$24}' "/proc/$dpid/stat"
    awk '/^voluntary_ctxt_switches:/{print "daemon.voluntary_ctxt_switches=" $2} /^nonvoluntary_ctxt_switches:/{print "daemon.nonvoluntary_ctxt_switches=" $2}' "/proc/$dpid/status"
fi
kpid=$(cat /sys/kernel/mm/damon/admin/kdamonds/0/pid 2>/dev/null || true)
if [ -n "${kpid:-}" ] && [ -r "/proc/$kpid/stat" ]; then
    awk -v p="$kpid" '{print "kdamond.pid="p"\nkdamond.utime_ticks="$14"\nkdamond.stime_ticks="$15}' "/proc/$kpid/stat"
fi
if [ -r /sys/kernel/mm/damon/admin/kdamonds/nr_kdamonds ]; then
    echo "damon.nr_kdamonds=$(cat /sys/kernel/mm/damon/admin/kdamonds/nr_kdamonds)"
    echo "damon.0.state=$(cat /sys/kernel/mm/damon/admin/kdamonds/0/state 2>/dev/null || echo NA)"
    for f in nr_tried sz_tried nr_applied sz_applied qt_exceeds; do
        echo "damon.stats.$f=$(cat /sys/kernel/mm/damon/admin/kdamonds/0/contexts/0/schemes/0/stats/$f 2>/dev/null || echo NA)"
    done
fi
if [ -r /run/yupei-zramd/status ]; then
    awk -F= '{print "snap."$1"="$2}' /run/yupei-zramd/status | grep -E 'snap\.(state|profile|targets_|throttle_|effective_|zram_|swapin_|swapout_|damon_|last_error|rebuild_)'
fi
