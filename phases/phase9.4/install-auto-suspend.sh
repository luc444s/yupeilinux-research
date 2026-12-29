#!/bin/sh
# Install the Phase 9.4 yupei-auto-suspend fix.
set -eu
SRC="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/yupei-auto-suspend"
TARGET=/usr/local/sbin/yupei-auto-suspend
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
[ -f "$SRC" ] || { echo "missing $SRC" >&2; exit 1; }
sh -n "$SRC"
cp -a "$TARGET" "$TARGET.bak-$(date -u +%Y%m%d-%H%M%S)"
install -m 0755 "$SRC" "$TARGET"
systemctl restart yupei-auto-suspend.service
echo "installed $TARGET ($(sha256sum "$TARGET" | awk '{print $1}'))"
systemctl --no-pager --lines=0 status yupei-auto-suspend.service || true
