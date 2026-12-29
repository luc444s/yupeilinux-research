#!/bin/sh
# Restore the original module, then reboot normally.
set -eu
TARGET=/opt/yupei/mods/vendor_dlkm/nanosic_driver.ko
BACKUP=/opt/yupei/mods/vendor_dlkm/nanosic_driver.ko.phase89-original
EXPECTED_ORIGINAL=241273c2fc7033694c02c5852df1fa0cba909db38ef96a00279400957652a431

[ -f "$BACKUP" ]
[ "$(sha256sum "$BACKUP" | awk '{print $1}')" = "$EXPECTED_ORIGINAL" ]
install -m 0644 "$BACKUP" "$TARGET.phase89-rollback"
sync
mv "$TARGET.phase89-rollback" "$TARGET"
sync
systemctl disable --now yupei-auto-suspend.service 2>/dev/null || true
echo "original restored; reboot required"
