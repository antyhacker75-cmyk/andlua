#!/usr/bin/env bash
set -euo pipefail

ROOT="${GITHUB_WORKSPACE:-$(pwd)}"
WORK="$ROOT/build/android16"
BASE="$WORK/base.apk"
DECODED="$WORK/base"
OUT="$ROOT/app/build/AndLua-plus-android16.apk"

rm -rf "$WORK" "$ROOT/app/build"
mkdir -p "$WORK" "$ROOT/app/build"

BASE_URL="https://gitee.com/three-to-three/and-lua-a/releases/download/6.8/AndLua%20_6.8-beta5.apk"
curl -fL --retry 3 --retry-delay 2 -o "$BASE" "$BASE_URL"

curl -fL --retry 3 --retry-delay 2 -o "$WORK/apktool.jar" https://github.com/iBotPeaches/Apktool/releases/download/v2.11.1/apktool_2.11.1.jar
java -jar "$WORK/apktool.jar" d -f --no-res -o "$DECODED" "$BASE" >/dev/null

python3 - "$DECODED/AndroidManifest.xml" <<'PY'
import sys, xml.etree.ElementTree as ET
p=sys.argv[1]
ns='http://schemas.android.com/apk/res/android'
ET.register_namespace("android", ns)
t=ET.parse(p); r=t.getroot()
uses=r.find("uses-sdk")
if uses is None:
    uses=ET.Element("{%s}uses-sdk" % ns)
    r.insert(0, uses)
uses.set("{%s}minSdkVersion" % ns, "21")
uses.set("{%s}targetSdkVersion" % ns, "36")
for activity in r.findall(".//activity"):
    for f in activity.findall("intent-filter"):
        acts=[x.get("{%s}name" % ns) for x in f.findall("action")]
        cats=[x.get("{%s}name" % ns) for x in f.findall("category")]
        if "android.intent.action.MAIN" in acts and "android.intent.category.LAUNCHER" in cats:
            activity.set("{%s}exported" % ns, "true")
            break
ET.indent(t, space="    ")
t.write(p, encoding="utf-8", xml_declaration=True)
PY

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
