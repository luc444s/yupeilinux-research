#!/bin/sh
# YupeiLinux automated host-side installer (detect unlocked bootloader,
# choose dual boot / Linux-only and space split, repartition and install).
# Default mode is dry-run; add --apply to write to the device.
set -eu
DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec python3 "$DIR/installer/yupei_installer.py" "$@"
