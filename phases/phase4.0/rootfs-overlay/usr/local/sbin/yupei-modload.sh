#!/bin/bash
# yupei-modload.sh: load stock vendor modules (vendor_dlkm/vendor_boot) against the
# yupeilinux kernel, resolving modules.dep/softdep and passing <mod>.<param>= from /proc/cmdline.
MODDIRS=(/opt/yupei/mods/kernel /opt/yupei/mods/vendor_dlkm /opt/yupei/mods/vendor_boot)
DEPFILES=(/opt/yupei/mods/kernel/modules.dep /opt/yupei/mods/vendor_dlkm/modules.dep /opt/yupei/mods/vendor_boot/modules.dep)
SOFTDEPS=(/opt/yupei/mods/kernel/modules.softdep /opt/yupei/mods/vendor_dlkm/modules.softdep /opt/yupei/mods/vendor_boot/modules.softdep)
ATTEMPTED=" "

find_mod() {
    local n=$1 d
    for d in "${MODDIRS[@]}"; do [ -f "$d/$n.ko" ] && { echo "$d/$n.ko"; return 0; }; done
    return 1
}
deps_of() {
    local n=$1 f line
    for f in "${DEPFILES[@]}"; do
        [ -f "$f" ] || continue
        line=$(grep -E "(^|/)$n\.ko:" "$f" | head -n 1)
        if [ -n "$line" ]; then
            echo "$line" | sed 's/^[^:]*://' | tr ' ' '\n' | while read -r p; do
                [ -n "$p" ] && basename "$p" .ko
            done
            return 0
        fi
    done
}
softdeps_of() {
    local n=$1 f
    for f in "${SOFTDEPS[@]}"; do
        [ -f "$f" ] || continue
        sed -n "s/^softdep $n pre: //p" "$f"
    done
}
load_one() {
    local name=$1 path dep args t out rc n2
    case " $ATTEMPTED " in *" $name "*) return 0 ;; esac
    ATTEMPTED="$ATTEMPTED$name "
    n2=${name//-/_}
    if [ -d "/sys/module/$name" ] || [ -d "/sys/module/$n2" ]; then
        echo "already loaded: $name"
        return 0
    fi
    path=$(find_mod "$name") || { echo "missing module: $name"; return 1; }
    for dep in $(softdeps_of "$name"); do load_one "${dep%.ko}"; done
    for dep in $(deps_of "$name"); do load_one "$dep"; done
    args=""
    for t in $(cat /proc/cmdline); do
        case "$t" in
            "$name".*=*) args="$args ${t#"$name".}" ;;
            "$n2".*=*) args="$args ${t#"$n2".}" ;;
        esac
    done
    out=$(/sbin/insmod "$path" $args 2>&1); rc=$?
    if [ $rc -eq 0 ]; then
        echo "loaded: $name ($path)"
    else
        echo "insmod FAILED: $name ($path): $(echo "$out" | tr '\n' ' ' | cut -c1-300)"
    fi
    return 0
}
[ $# -gt 0 ] || { echo "usage: $0 module [module...]"; exit 2; }
for m in "$@"; do load_one "${m%.ko}"; done
