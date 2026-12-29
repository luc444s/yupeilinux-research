#!/bin/bash
# Instala yupei-boot en Debian (no modifica particiones de arranque).
set -euo pipefail
ROOT="${1:-/}"
BIN_SRC="${2:-$(dirname "$0")/../../yupei-boot/target/aarch64-unknown-linux-gnu/release/yupei-boot}"
UNIT_SRC="$(dirname "$0")/yupei-boot-mark-successful.service"

install -D -m 0755 "$BIN_SRC" "$ROOT/usr/local/sbin/yupei-boot"
ln -sfn ../sbin/yupei-boot "$ROOT/usr/local/bin/yupei-boot"
install -D -m 0644 "$UNIT_SRC" "$ROOT/etc/systemd/system/yupei-boot-mark-successful.service"
if [ -d "$ROOT/run/systemd/system" ] && [ "$ROOT" = "/" ]; then
  systemctl daemon-reload
  systemctl enable yupei-boot-mark-successful.service
fi
echo "yupei-boot instalado en $ROOT/usr/local/sbin/yupei-boot"
