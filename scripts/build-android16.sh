#!/usr/bin/env bash
set -euo pipefail

ROOT="${GITHUB_WORKSPACE:-$(pwd)}"
WORK="$ROOT/build/android16"
BASE="$WORK/base.apk"
DECODED="$WORK/base"
OUT="$ROOT/app/build/AndLua-plus-android16.apk"

rm -rf "$WORK" "$ROOT/app/build"
mkdir -p "$WORK" "$ROOT/app/build"

# 7.0-beta5 is reported as arm64-v8a + armeabi-v7a, unlike the
# official 6.8-beta5 runtime which is armeabi-v7a only.
BASE_URL="https://sharess.app/page/app/detail?id=NA44eaALezLqrVfQa20_FZHWxj0Q_ZEBt0IEtbn55IxV"
echo "Downloading arm64-capable AndLua+ 7.0-beta5 runtime..."
curl -fL --retry 3 --retry-delay 2 -o "$WORK/source.html" "$BASE_URL"

# The download URL is not exposed as a stable direct URL by the page.
# Fail clearly rather than silently building an ABI-incompatible APK.
APK_URL="${ANDLUA_BASE_APK_URL:-}"
if [[ -z "$APK_URL" ]]; then
  echo "ERROR: ANDLUA_BASE_APK_URL is not configured."
  echo "Set it to a direct AndLua+ 7.0-beta5 APK URL before running this workflow."
  exit 1
fi
curl -fL --retry 3 --retry-delay 2 -o "$BASE" "$APK_URL"

if ! unzip -l "$BASE" | grep -q 'lib/arm64-v8a/'; then
  echo "ERROR: base APK does not contain arm64-v8a native libraries."
  exit 1
fi
if ! unzip -l "$BASE" | grep -q 'lib/armeabi-v7a/'; then
  echo "ERROR: base APK does not contain armeabi-v7a native libraries."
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
