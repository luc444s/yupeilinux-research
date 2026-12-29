#!/bin/sh
# Install yupei-zramd on Yupei Debian. Deliberately does NOT enable or start the service.
set -eu
SRC_DIR="${1:-$(cd "$(dirname "$0")" && pwd)}"
BIN="${2:-$SRC_DIR/yupei-zramd/target/release/yupei-zramd}"
[ -x "$BIN" ] || { echo "missing built binary: $BIN" >&2; exit 1; }
[ -f "$SRC_DIR/yupei-zramd/config.toml" ] || { echo "missing config.toml" >&2; exit 1; }

install -d -m 0755 /etc/yupei-zramd
if [ -e /etc/yupei-zramd/config.toml ] && ! cmp -s "$SRC_DIR/yupei-zramd/config.toml" /etc/yupei-zramd/config.toml; then
    cp -a /etc/yupei-zramd/config.toml "/etc/yupei-zramd/config.toml.bak.$(date -u +%Y%m%dT%H%M%SZ)"
fi
install -m 0644 "$SRC_DIR/yupei-zramd/config.toml" /etc/yupei-zramd/config.toml
[ -e /etc/yupei-zramd/active-profile ] || printf 'balanced\n' > /etc/yupei-zramd/active-profile
chmod 0644 /etc/yupei-zramd/active-profile

install -m 0755 "$BIN" /usr/local/sbin/yupei-zramd
ln -sfn ../sbin/yupei-zramd /usr/local/bin/yupei-zramd
install -m 0644 "$SRC_DIR/yupei-zramd/yupei-zramd.service" /etc/systemd/system/yupei-zramd.service
install -m 0755 "$SRC_DIR/yupei-zramd/yupei-zramd-sleep" /usr/lib/systemd/system-sleep/yupei-zramd
systemctl daemon-reload

echo "installed yupei-zramd (service NOT enabled/started)"
echo "binary_sha256=$(sha256sum /usr/local/sbin/yupei-zramd | awk '{print $1}')"
echo "enable later only after approval: systemctl enable --now yupei-zramd.service"
