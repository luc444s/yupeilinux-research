#!/bin/sh
# Run only on Yupei Debian. Never unload the live module.
set -eu

PATCHED=${1:?usage: install-device.sh PATCHED_MODULE}
TARGET=/opt/yupei/mods/vendor_dlkm/nanosic_driver.ko
BACKUP=/opt/yupei/mods/vendor_dlkm/nanosic_driver.ko.phase89-original
EXPECTED_ORIGINAL=241273c2fc7033694c02c5852df1fa0cba909db38ef96a00279400957652a431
EXPECTED_PATCHED=a386bab4968fae30412163317042604116b8de634af3cf3407b639c7dbfed21c

[ "$(sha256sum "$TARGET" | awk '{print $1}')" = "$EXPECTED_ORIGINAL" ] || {
    echo "target is not the known original; refusing" >&2
    exit 1
}
[ "$(sha256sum "$PATCHED" | awk '{print $1}')" = "$EXPECTED_PATCHED" ] || {
    echo "patched artifact hash mismatch; refusing" >&2
    exit 1
}

install -m 0644 "$TARGET" "$BACKUP"
sync
[ "$(sha256sum "$BACKUP" | awk '{print $1}')" = "$EXPECTED_ORIGINAL" ]
install -m 0644 "$PATCHED" "$TARGET.phase89-new"
sync
mv "$TARGET.phase89-new" "$TARGET"
sync
systemctl disable --now yupei-auto-suspend.service 2>/dev/null || true
echo "installed; reboot required (never rmmod nanosic_driver live)"
