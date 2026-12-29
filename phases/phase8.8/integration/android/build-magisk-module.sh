#!/bin/bash
# Empaqueta el módulo Magisk (sin su, sin servicios) y el envoltorio Termux.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BIN="${1:-$HERE/../../../phase8.7/yupei-boot/target/aarch64-linux-android/release/yupei-boot}"
OUT="$HERE/build/module"
rm -rf "$HERE/build"
mkdir -p "$OUT/system/bin"
cp -a "$HERE/magisk-module/." "$OUT/"
install -m 0755 "$BIN" "$OUT/system/bin/yupei-boot"
chmod 0755 "$OUT/customize.sh"
(cd "$OUT" && zip -q -r "$HERE/yupei-boot-magisk-v0.1.0.zip" .)
install -m 0755 "$HERE/termux/yupei-boot" "$HERE/termux/yupei-boot.installed"
ls -l "$HERE/yupei-boot-magisk-v0.1.0.zip" "$HERE/termux/yupei-boot"
sha256sum "$BIN" "$OUT/system/bin/yupei-boot" "$HERE/yupei-boot-magisk-v0.1.0.zip"
