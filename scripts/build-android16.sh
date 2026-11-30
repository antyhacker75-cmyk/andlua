#!/usr/bin/env bash
set -euo pipefail

ROOT="${GITHUB_WORKSPACE:-$(pwd)}"
WORK="$ROOT/build/android16"
BASE="$WORK/base.apk"
DECODED="$WORK/base"
OUT="$ROOT/app/build/AndLua-plus-android16.apk"

rm -rf "$WORK" "$ROOT/app/build"
mkdir -p "$WORK" "$ROOT/app/build"

APK_URL="${ANDLUA_BASE_APK_URL:-}"
if [[ -z "$APK_URL" ]]; then
  echo "::error::Missing base APK URL. Run the workflow manually and provide a direct .apk download URL."
  exit 1
fi
if [[ "$APK_URL" != https://* ]]; then
  echo "::error::Only HTTPS direct APK URLs are accepted."
  exit 1
fi

echo "Downloading AndLua runtime base APK..."
curl -fL --retry 3 --retry-delay 2 --connect-timeout 20 -o "$BASE" "$APK_URL"

if ! unzip -t "$BASE" >/dev/null 2>&1; then
  echo "::error::The supplied URL did not return a valid APK/ZIP file. Do not paste a store or details webpage URL."
  exit 1
fi
if ! unzip -l "$BASE" | grep -q 'AndroidManifest.xml'; then
  echo "::error::Downloaded archive is not an Android APK."
  exit 1
fi
if ! unzip -l "$BASE" | grep -q 'lib/arm64-v8a/'; then
  echo "::error::Base APK has no arm64-v8a native libraries; it will not install on your 64-bit-only device."
  exit 1
fi
if ! unzip -l "$BASE" | grep -q 'lib/armeabi-v7a/'; then
  echo "::error::Base APK has no armeabi-v7a native libraries."
  exit 1
fi

curl -fL --retry 3 --retry-delay 2 -o "$WORK/apktool.jar" https://github.com/iBotPeaches/Apktool/releases/download/v2.11.1/apktool_2.11.1.jar
java -jar "$WORK/apktool.jar" d -f --no-res -o "$DECODED" "$BASE" >/dev/null

rm -rf "$DECODED/assets"
mkdir -p "$DECODED/assets"
rsync -a "$ROOT/" "$DECODED/assets/" --exclude=".git/" --exclude=".github/" --exclude="build/" --exclude="app/" --exclude="AndLua+6.6.alp" --exclude="AndLua+6.6.zip" --exclude="README*" --exclude="LICENSE"

next=0
while [[ -f "$DECODED/classes.dex" || -f "$DECODED/classes$next.dex" ]]; do
  if [[ $next -eq 0 ]]; then next=2; else next=$((next+1)); fi
done
for dex in "$ROOT"/libs/classes*.dex; do
  [[ -f "$dex" ]] || continue
  if [[ $next -eq 0 ]]; then name="classes.dex"; next=2; else name="classes${next}.dex"; next=$((next+1)); fi
  cp "$dex" "$DECODED/$name"
done

java -jar "$WORK/apktool.jar" b --no-res "$DECODED" -o "$WORK/unsigned.apk" >/dev/null
BT=$(ls -d "$ANDROID_SDK_ROOT"/build-tools/* | sort -V | tail -1)
"$BT/zipalign" -p -f 4 "$WORK/unsigned.apk" "$WORK/aligned.apk"

keytool -genkeypair -v -keystore "$WORK/debug.keystore" -storepass android -keypass android -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Android Debug,O=Android,C=US" >/dev/null 2>&1
"$BT/apksigner" sign --ks "$WORK/debug.keystore" --ks-pass pass:android --key-pass pass:android --out "$OUT" "$WORK/aligned.apk"
"$BT/apksigner" verify --verbose "$OUT"

echo "Built APK using the supplied runtime base. This does not rebuild the AndLua native runtime or guarantee Android 16 runtime compatibility."
