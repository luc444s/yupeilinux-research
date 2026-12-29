#!/bin/sh
set -eu

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ORIGINAL=${1:-$HERE/artifacts/nanosic_driver.original.ko}
OUTPUT=${2:-$HERE/artifacts/nanosic_driver.patched.ko}
EXPECTED_ORIGINAL=241273c2fc7033694c02c5852df1fa0cba909db38ef96a00279400957652a431
EXPECTED_PATCHED=a386bab4968fae30412163317042604116b8de634af3cf3407b639c7dbfed21c

actual=$(sha256sum "$ORIGINAL" | awk '{print $1}')
[ "$actual" = "$EXPECTED_ORIGINAL" ] || {
    echo "refusing unknown original: $actual" >&2
    exit 1
}

cc -std=c11 -O2 -Wall -Wextra -Werror \
    -o "$HERE/nanosic-wake-patch" "$HERE/nanosic_wake_patch.c"
rm -f "$OUTPUT"
"$HERE/nanosic-wake-patch" "$ORIGINAL" "$OUTPUT"
actual=$(sha256sum "$OUTPUT" | awk '{print $1}')
[ "$actual" = "$EXPECTED_PATCHED" ] || {
    echo "unexpected patched hash: $actual" >&2
    exit 1
}
echo "$EXPECTED_ORIGINAL  $ORIGINAL"
echo "$EXPECTED_PATCHED  $OUTPUT"
