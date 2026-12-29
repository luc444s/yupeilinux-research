#!/bin/sh
# Install the fixed Yupei session manager (idle-delay screen blanking).
set -eu
SRC="$(dirname "$0")/yupei-session-manager.js"
TARGET=/usr/lib/yupei/yupei-session-manager.js
[ -f "$SRC" ] || { echo "missing $SRC" >&2; exit 1; }
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
cp -a "$TARGET" "$TARGET.bak-$(date -u +%Y%m%d-%H%M%S)"
install -m 0644 "$SRC" "$TARGET"
echo "installed $TARGET ($(sha256sum "$TARGET" | awk '{print $1}'))"
echo "restart the GNOME session/yupei-gnome-shell.service to load it"
