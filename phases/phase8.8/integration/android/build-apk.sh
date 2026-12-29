#!/bin/bash
# Compila el APK nativo YupeiLinux Quick Settings Tile (Kotlin, sin Gradle/WebView).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ANDROID_JAR="${ANDROID_JAR:-/home/lucas/android-sdk/platforms/android-35/android.jar}"
BT="${BUILD_TOOLS:-/home/lucas/android-sdk/build-tools/35.0.0}"
KOTLINC="${KOTLINC:-/home/lucas/kotlin/kotlinc/bin/kotlinc}"
OUT="$HERE/build"
rm -rf "$OUT"
mkdir -p "$OUT/classes" "$OUT/dex"
"$BT/aapt2" link -o "$OUT/base.apk" --manifest "$HERE/AndroidManifest.xml" -I "$ANDROID_JAR"
"$KOTLINC" -jvm-target 1.8 -classpath "$ANDROID_JAR" -include-runtime -d "$OUT/app.jar" \
  "$HERE/src/org/yupeilinux/boot/YupeiTileService.kt" \
  "$HERE/src/org/yupeilinux/boot/ConfirmActivity.kt"
"$BT/d8" --release --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/dex" "$OUT/app.jar"
cp "$OUT/base.apk" "$OUT/unsigned.apk"
(cd "$OUT/dex" && zip -q -j "$OUT/unsigned.apk" classes.dex)
"$BT/zipalign" -f 4 "$OUT/unsigned.apk" "$OUT/aligned.apk"
KS="$HERE/debug.keystore"
if [ ! -f "$KS" ]; then
  keytool -genkeypair -keystore "$KS" -storepass android -keypass android -alias yupei \
    -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=YupeiLinux Debug,O=YupeiLinux,C=ES"
fi
"$BT/apksigner" sign --ks "$KS" --ks-pass pass:android --key-pass pass:android \
  --v1-signing-enabled true --v2-signing-enabled true --out "$HERE/yupei-linux-tile.apk" "$OUT/aligned.apk"
"$BT/apksigner" verify --verbose "$HERE/yupei-linux-tile.apk" | head -n 8
ls -l "$HERE/yupei-linux-tile.apk"
