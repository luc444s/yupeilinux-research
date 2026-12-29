#!/bin/sh
# Install the battery charge limiter bridge on the Yupei tablet.
# Run as root from a directory with the built yupei-pogo-governor binary.
set -eu
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
bin=${1:-$here/artifacts/yupei-pogo-governor-aarch64}
[ -x "$bin" ] || { echo "missing executable $bin" >&2; exit 1; }

stamp=$(date -u +%Y%m%d-%H%M%S)
backup=/root/yupei-phase9.3-backup-$stamp
mkdir -p "$backup"
[ -f /usr/local/bin/yupei-pogo-governor ] && cp -a /usr/local/bin/yupei-pogo-governor "$backup/"
[ -f /etc/systemd/system/upower.service.d/yupei.conf ] && cp -a /etc/systemd/system/upower.service.d/yupei.conf "$backup/"
[ -f /etc/udev/rules.d/70-yupei-battery-charge-limit.rules ] && cp -a /etc/udev/rules.d/70-yupei-battery-charge-limit.rules "$backup/"
[ -f /etc/tmpfiles.d/yupei-battery-limiter.conf ] && cp -a /etc/tmpfiles.d/yupei-battery-limiter.conf "$backup/"
[ -f /etc/polkit-1/rules.d/70-yupei-battery-limiter.rules ] && cp -a /etc/polkit-1/rules.d/70-yupei-battery-limiter.rules "$backup/"

install -m 0755 "$bin" /usr/local/bin/yupei-pogo-governor
install -m 0644 "$here/70-yupei-battery-charge-limit.rules" /etc/udev/rules.d/70-yupei-battery-charge-limit.rules
install -m 0644 "$here/yupei-battery-limiter.tmpfiles.conf" /etc/tmpfiles.d/yupei-battery-limiter.conf
install -m 0644 "$here/upower-yupei.conf" /etc/systemd/system/upower.service.d/yupei.conf
install -d /etc/polkit-1/rules.d
install -m 0644 "$here/70-yupei-battery-limiter.rules" /etc/polkit-1/rules.d/70-yupei-battery-limiter.rules

systemd-tmpfiles --create /etc/tmpfiles.d/yupei-battery-limiter.conf
udevadm control --reload-rules
udevadm trigger --action=change --subsystem-match=power_supply
udevadm settle --timeout=10 || true
systemctl daemon-reload
# Prepare the fake threshold files and refresh the running daemon first, then
# restart UPower so it re-reads the battery udev CHARGE_LIMIT property.
systemctl restart yupei-pogo-governor.service
sleep 1
systemctl restart upower.service

echo "installed phase 9.3 battery limiter bridge (backup: $backup)"
systemctl --no-pager --lines=0 status yupei-pogo-governor.service upower.service || true
