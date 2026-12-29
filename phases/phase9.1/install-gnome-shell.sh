#!/bin/sh
# Install the fixed Yupei GNOME session wrapper (adds gsd-power for brightness).
set -eu
SRC="$(dirname "$0")/yupei-gnome-shell"
TARGET=/usr/local/bin/yupei-gnome-shell
[ -x "$SRC" ] || { echo "missing $SRC" >&2; exit 1; }
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
sh -n "$SRC"
cp -a "$TARGET" "$TARGET.bak-$(date -u +%Y%m%d-%H%M%S)"
install -m 0755 "$SRC" "$TARGET"
echo "installed $TARGET ($(sha256sum "$TARGET" | awk '{print $1}'))"
echo "effective next GNOME session; for the current session start gsd-power inside the session cgroup"
