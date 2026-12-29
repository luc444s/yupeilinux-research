#!/bin/sh
# Benchmark de consumo con la pantalla apagada.
# Uso: yupei-benchmark-screen-off [segundos]   (por defecto 120 s)
set -u

DURATION="${1:-120}"
LABEL="${2:-test}"
case "$DURATION" in
    ''|*[!0-9]*) echo "Uso: $0 [segundos]" >&2; exit 2 ;;
esac
[ "$DURATION" -ge 5 ] || { echo "El tiempo mínimo es 5 segundos" >&2; exit 2; }

DPMS=/sys/class/drm/card0-DSI-1/dpms
BAT=/sys/class/power_supply/battery
LABEL=$(printf '%s' "$LABEL" | tr -c 'A-Za-z0-9_.-' '_')
[ -n "$LABEL" ] || LABEL=test
STAMP=$(date +%Y%m%d-%H%M%S)
if [ -n "${BENCH_OUT:-}" ]; then
    LOG="$BENCH_OUT"
elif [ -w /root ]; then
    LOG="/root/yupei-benchmark-${LABEL}-${STAMP}.txt"
else
    LOG="${HOME:-/tmp}/yupei-benchmark-${LABEL}-${STAMP}.txt"
fi
SAMPLES=$(mktemp "${TMPDIR:-/tmp}/yupei-bench-XXXXXX") || exit 1
trap 'rm -f "$SAMPLES"' EXIT INT TERM
trap '' HUP

rail_state() {
    for d in /sys/class/regulator/regulator.*; do
        if [ "$(cat "$d/name" 2>/dev/null)" = "$1" ]; then
            cat "$d/state" 2>/dev/null
            return
        fi
    done
    echo "?"
}

# Guardar todo en el log y también mostrar por pantalla.
benchmark() {
echo "=== Benchmark de batería con pantalla apagada ==="
echo "Resultado: $LOG"
echo "Duración de la medición: ${DURATION}s"
echo "Estado inicial: dpms=$(cat "$DPMS" 2>/dev/null || echo ?) l22=$(rail_state pmxr2230_l22) l23=$(rail_state pmxr2230_l23) status=$(cat "$BAT/status" 2>/dev/null || echo ?)"
echo

for n in 3 2 1; do
    echo "HACIENDO BENCHMARK EN $n..."
    sleep 1
done

echo "APAGA LA PANTALLA AHORA (cierra la tapa o pulsa el botón de apagado)"
echo "Esperando a que la pantalla quede apagada (máximo 60 s)..."
TRIES=0
while [ "$(cat "$DPMS" 2>/dev/null)" != "Off" ]; do
    sleep 0.5
    TRIES=$((TRIES + 1))
    if [ "$TRIES" -ge 120 ]; then
        echo "ERROR: no se detectó la pantalla apagada a tiempo." 
        exit 1
    fi
done

echo "Pantalla apagada detectada. Esperando 3 s para que se estabilice..."
sleep 3

STATUS=$(cat "$BAT/status" 2>/dev/null || echo "?")
echo "Iniciando medición durante ${DURATION}s (estado=$(cat "$BAT/status" 2>/dev/null || echo ?), dpms=$(cat "$DPMS" 2>/dev/null || echo ?), l22=$(rail_state pmxr2230_l22))..."
if [ "$STATUS" = "Charging" ]; then
    echo "AVISO: la batería está CARGANDO. Para medir descarga real, desconecta el USB/cargador y repite."
fi

i=1
while [ "$i" -le "$DURATION" ]; do
    st=$(cat "$BAT/status" 2>/dev/null || echo "?")
    cur=$(cat "$BAT/current_now" 2>/dev/null || echo 0)
    vol=$(cat "$BAT/voltage_now" 2>/dev/null || echo 0)
    printf '%s %s %s\n' "$st" "$cur" "$vol" >> "$SAMPLES"
    sleep 1
    i=$((i + 1))
done

CAP_START=$(cat "$BAT/capacity" 2>/dev/null || echo ?)
CHARGE_FULL=$(cat "$BAT/charge_full" 2>/dev/null || echo 0)
DPMS_END=$(cat "$DPMS" 2>/dev/null || echo ?)
L22_END=$(rail_state pmxr2230_l22)
L23_END=$(rail_state pmxr2230_l23)
SERVICE=$(systemctl is-active yupei-pogo-governor.service 2>/dev/null || true)

echo
echo "=== RESULTADO ==="
echo "dpms_final=$DPMS_END l22_final=$L22_END l23_final=$L23_END governor=$SERVICE capacity_final=$(cat "$BAT/capacity" 2>/dev/null || echo ?)%"
awk -v charge_full_uAh="$CHARGE_FULL" '
{
    n++
    st=$1; i=$2+0; v=$3+0
    if (i < 0) i = -i
    sumI += i
    sumV += v
    sumP += (i * v) / 1e9   # i en uA, v en uV -> resultado en mW
    if (i > maxI) maxI = i
    if (minI == 0 || i < minI) minI = i
    if (st == "Charging") chg++
    if (st == "Discharging") dis++
    if (st == "Not charging") notch++
}
END {
    if (n == 0) { print "Sin muestras"; exit 1 }
    avgI = sumI / n / 1000.0        # mA
    avgV = sumV / n / 1000000.0     # V
    avgP = sumP / n                 # mW
    printf "muestras=%d  corrientes_media=%.1f mA  voltaje_medio=%.3f V  potencia_media=%.1f mW\n", n, avgI, avgV, avgP
    printf "corriente_min=%.1f mA  corriente_max=%.1f mA  charging=%d discharging=%d not_charging=%d\n", minI/1000.0, maxI/1000.0, chg+0, dis+0, notch+0
    if (charge_full_uAh > 0 && avgI > 0) {
        mAh = charge_full_uAh / 1000.0
        printf "porcentaje_estimado=%.2f %%/h  horas_hasta_vaciar=%.1f h  (charge_full=%.0f mAh)\n", (avgI / mAh) * 100.0, mAh / avgI, mAh
    } else {
        print "porcentaje_estimado=no disponible"
    }
    if (chg+0 > 0) {
        printf "AVISO: %d de %d muestras estaban cargando; el resultado no sirve como descarga real.\n", chg, n
    }
}
' "$SAMPLES"

echo "Resultado guardado en: $LOG"
}

# Ejecutar en segundo plano con salida a fichero para sobrevivir si se
# desconecta el USB/telnet mientras la pantalla está apagada.
benchmark > "$LOG" 2>&1 &
BPID=$!
tail -n +1 --pid="$BPID" -f "$LOG" 2>/dev/null &
TPID=$!
wait "$BPID"
RC=$?
kill "$TPID" 2>/dev/null || true
if [ "$RC" -eq 0 ] && [ -w /root ] && [ "$LOG" != "/root/yupei-benchmark-screen-off.txt" ]; then
    cp "$LOG" /root/yupei-benchmark-screen-off.txt
fi
exit "$RC"
