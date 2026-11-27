#!/usr/bin/env bash
# Build the AlarmFix Xposed module without Gradle (javac + d8 + aapt2 + apksigner).
set -euo pipefail

cd "$(dirname "$0")"

SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
if [ -z "$SDK" ]; then
  echo "ERROR: set ANDROID_SDK_ROOT (or ANDROID_HOME) to your Android SDK path" >&2
  exit 1
fi

BT_VERSION="${BT_VERSION:-35.0.0}"
API="${API:-android-34}"
BT="$SDK/build-tools/$BT_VERSION"
AJ="$SDK/platforms/$API/android.jar"

if [ ! -f "$AJ" ]; then
  echo "ERROR: android.jar not found: $AJ" >&2
  echo "       install platform $API, or override with API=android-3x" >&2
  exit 1
fi

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) SEP=';' ;;
  *)                    SEP=':' ;;
esac

tool() {
  if [ "$SEP" = ";" ]; then        # Windows (Git Bash / MSYS)
    if   [ -f "$BT/$1.bat" ]; then printf '%s' "$BT/$1.bat"
    elif [ -f "$BT/$1.exe" ]; then printf '%s' "$BT/$1.exe"
    else                           printf '%s' "$BT/$1"
    fi
  else                              # Linux / macOS
    if   [ -f "$BT/$1" ]; then printf '%s' "$BT/$1"
    else                       printf '%s' "$BT/$1.bat"
    fi
  fi
}
D8="$(tool d8)"
AAPT2="$(tool aapt2)"
ZIPALIGN="$(tool zipalign)"
APKSIGNER="$(tool apksigner)"

APP_NAME="AlarmFix"
VERSION_NAME="2.0"
VERSION_CODE="5"

rm -rf build
mkdir -p build/classes build/stub build/dex build/apk/assets

echo "[1/6] compiling Xposed API stubs"
javac -nowarn -source 8 -target 8 -encoding UTF-8 -d build/stub $(find src/stub -name '*.java')
( cd build/stub && jar cf ../xposed-stub.jar . )

echo "[2/6] compiling module"
javac -nowarn -source 8 -target 8 -encoding UTF-8 \
  -classpath "$AJ${SEP}build/xposed-stub.jar" \
  -d build/classes $(find src/main -name '*.java')

echo "[3/6] dexing"
"$D8" --lib "$AJ" --min-api 29 --output build/dex $(find build/classes -name '*.class')

echo "[4/6] linking resources and manifest"
"$AAPT2" link -o build/apk/base.apk -I "$AJ" --manifest AndroidManifest.xml \
  --min-sdk-version 29 --target-sdk-version 34 \
  --version-code "$VERSION_CODE" --version-name "$VERSION_NAME"

echo "[5/6] packaging dex and xposed_init"
cp build/dex/classes.dex build/apk/classes.dex
cp assets/xposed_init  build/apk/assets/xposed_init
( cd build/apk && jar ufM base.apk classes.dex assets/xposed_init )
echo "apk entries:"
( cd build/apk && unzip -l base.apk 2>/dev/null || jar tf base.apk )

echo "[6/6] aligning and signing"
"$ZIPALIGN" -f 4 build/apk/base.apk build/aligned.apk
if [ ! -f build/debug.keystore ]; then
  keytool -genkeypair -keystore build/debug.keystore -storepass android -keypass android \
    -alias alarmfix -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=AlarmFix" >/dev/null 2>&1
fi
"$APKSIGNER" sign --ks build/debug.keystore --ks-pass pass:android --key-pass pass:android \
  --out "build/${APP_NAME}-${VERSION_NAME}.apk" build/aligned.apk

echo
echo "built: build/${APP_NAME}-${VERSION_NAME}.apk"
ls -l "build/${APP_NAME}-${VERSION_NAME}.apk"
