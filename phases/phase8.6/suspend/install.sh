#!/bin/sh
set -eu

SRC=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
install -m 0755 "$SRC/yupei-auto-suspend" /usr/local/sbin/yupei-auto-suspend
install -d -m 0755 /usr/lib/systemd/system-sleep
install -m 0755 "$SRC/yupei-radio-sleep" /usr/lib/systemd/system-sleep/yupei-radio-sleep
install -m 0644 "$SRC/yupei-auto-suspend.service" /etc/systemd/system/yupei-auto-suspend.service
install -d -m 0755 /etc/systemd/sleep.conf.d
install -m 0644 "$SRC/yupei-sleep.conf" /etc/systemd/sleep.conf.d/yupei.conf
systemctl daemon-reload
systemctl enable yupei-auto-suspend.service
echo "Installed but not started. Validate once with RTC before starting it."
