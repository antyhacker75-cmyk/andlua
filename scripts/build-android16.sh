#!/usr/bin/env bash
set -euo pipefail

ROOT="${GITHUB_WORKSPACE:-$(pwd)}"
WORK="$ROOT/build/android16-source"
RUNTIME="$WORK/AndroLua_pro"
OUT="$ROOT/app/build/AndLua-plus-android16.apk"
SOURCE_REPO="https://github.com/nirenr/AndroLua_pro.git"
SOURCE_REF="${ANDROLUA_SOURCE_REF:-master}"

rm -rf "$WORK" "$ROOT/app/build"
mkdir -p "$WORK" "$ROOT/app/build"

command -v git >/dev/null || { echo "::error::git is required"; exit 1; }
command -v python3 >/dev/null || { echo "::error::python3 is required"; exit 1; }
command -v gradle >/dev/null || { echo "::error::Gradle is required"; exit 1; }

echo "Cloning open-source AndroLua runtime source..."
git clone --depth 1 --branch "$SOURCE_REF" "$SOURCE_REPO" "$RUNTIME"

test -f "$RUNTIME/app/src/main/jni/Android.mk"
test -f "$RUNTIME/app/src/main/jni/Application.mk"
test -f "$RUNTIME/app/src/main/AndroidManifest.xml"

echo "Patching Android build configuration for API 36 and both ARM ABIs..."
python3 - "$RUNTIME" <<'PY'
from pathlib import Path
import re, sys

root = Path(sys.argv[1])
app_gradle = root / "app/build.gradle"
text = app_gradle.read_text()
text = re.sub(r"android\s*\{", "android {\n    namespace 'com.androlua'", text, count=1)
text = re.sub(r"compileSdkVersion\s+\d+", "compileSdkVersion 36", text)
text = re.sub(r"minSdkVersion\s+\d+", "minSdkVersion 21", text)
text = re.sub(r"targetSdkVersion\s+\d+", "targetSdkVersion 36", text)
text = text.replace("compileSdkVersion 36", "compileSdkVersion 36" + chr(10) + "    ndkVersion '27.2.12479018'", 1)
text = re.sub(r"buildToolsVersion\s+['\"][^'\"]+['\"]\s*", "", text)
text = re.sub(r"abiFilters[^\n]*", "abiFilters 'arm64-v8a', 'armeabi-v7a'", text)
text = text.replace("src/main/jni/android.mk", "src/main/jni/Android.mk")
if "namespace 'com.androlua'" not in text:
    raise SystemExit("Could not add Android namespace")
if "compileSdkVersion 36" not in text or "targetSdkVersion 36" not in text:
    raise SystemExit("Could not set Android SDK 36")
app_gradle.write_text(text)

# Android 12+ requires explicit exported values for activities with intent filters.
manifest = root / "app/src/main/AndroidManifest.xml"
text = manifest.read_text()
text = re.sub(r'\s+package="[^"]+"', "", text, count=1)
for activity in ("com.androlua.Main", "com.androlua.LuaActivity", "com.androlua.Welcome"):
    pattern = r'(<activity\b(?=[^>]*android:name="' + re.escape(activity) + r'")[^>]*)(>)'
    text, count = re.subn(pattern, lambda m: m.group(1) + ' android:exported="true"' + m.group(2), text, count=1, flags=re.S)
    if count != 1:
        raise SystemExit("Could not set android:exported for " + activity)
manifest.write_text(text)

# OpenGL name-stack selection is not part of OpenGL ES; the legacy wrapper
# references glInitNames(), which Android GLES headers do not provide.
luagl = root / "app/src/main/jni/luagl/luagl.c"
text = luagl.read_text()
if "  glInitNames();" not in text:
    raise SystemExit("Could not find unsupported glInitNames call")
text = text.replace("  glInitNames();", '  return luaL_error(L, "glInitNames is not supported by OpenGL ES");', 1)
luagl.write_text(text)

# Android's stdio declarations for large-file seeking need feature macros
# defined before any system header is included.
liolib = root / "app/src/main/jni/lua/liolib.c"
text = liolib.read_text()
if "_LARGEFILE_SOURCE" not in text:
    text = text.replace("/*\\n** $Id:", "#define _LARGEFILE_SOURCE 1" + chr(10) + "#define _FILE_OFFSET_BITS 64" + chr(10) + "/*\\n** $Id:", 1)
liolib.write_text(text)

# getpid() is declared by unistd.h; older source omitted this include.
mkstemp = root / "app/src/main/jni/zip/mkstemp.c"
text = mkstemp.read_text()
if "#include <unistd.h>" not in text:
    text = text.replace("#include", "#include <unistd.h>" + chr(10) + "#include", 1)
mkstemp.write_text(text)

root_gradle = root / "build.gradle"
text = root_gradle.read_text()
text = re.sub(r"com\.android\.tools\.build:gradle:[0-9.]+", "com.android.tools.build:gradle:8.9.1", text)
root_gradle.write_text(text)

for name in ("Android.mk", "Application.mk"):
    path = root / "app/src/main/jni" / name
    text = path.read_text()
    text = re.sub(r"(?m)^\s*APP_ABI\s*[:?+]?=.*$", "APP_ABI := arm64-v8a armeabi-v7a", text)
    if "APP_ABI := arm64-v8a armeabi-v7a" not in text:
        text = "APP_ABI := arm64-v8a armeabi-v7a\n" + text
    path.write_text(text)
PY

echo "Bundling this repository's AndLua+ 6.6 project files..."
ASSETS="$RUNTIME/app/src/main/assets/AndLuaPlus-6.6"
mkdir -p "$ASSETS"
for item in init.lua main.lua libs res; do
  if [[ -e "$ROOT/$item" ]]; then
    cp -a "$ROOT/$item" "$ASSETS/"
  fi
done
for item in "$ROOT"/*.alp "$ROOT"/*.zip; do
  [[ -f "$item" ]] && cp -f "$item" "$ASSETS/"
done
cp "$RUNTIME/LICENSE.txt" "$ASSETS/ANDROLUA_PRO_LICENSE.txt"

echo "Generating a modern Gradle wrapper..."
gradle -p "$RUNTIME" wrapper --gradle-version 8.11.1 --distribution-type bin

echo "Building the AndroLua runtime from source..."
(
  cd "$RUNTIME"
  ./gradlew --no-daemon --stacktrace assembleDebug
)

APK="$RUNTIME/app/build/outputs/apk/debug/app-debug.apk"
test -s "$APK" || { echo "::error::Gradle completed without producing the expected APK"; exit 1; }
cp "$APK" "$OUT"

echo "Verifying both native ARM architectures..."
unzip -Z1 "$OUT" | grep -q '^lib/arm64-v8a/' || { echo "::error::APK is missing arm64-v8a native libraries"; exit 1; }
unzip -Z1 "$OUT" | grep -q '^lib/armeabi-v7a/' || { echo "::error::APK is missing armeabi-v7a native libraries"; exit 1; }

echo "APK build and ABI verification succeeded."
ls -lh "$OUT"
