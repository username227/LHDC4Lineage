#!/usr/bin/env bash
set -euo pipefail
# Builds from checked-in Java sources; does not install or modify the phone.
output="${1:-$PWD/LHDC-Control-v44-test1.apk}"
output=$(realpath -m "$output")
for cmd in javac jar keytool zip; do command -v "$cmd" >/dev/null || { echo "Missing $cmd (JDK and zip required)" >&2; exit 1; }; done
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/opt/android-sdk}}"
if [[ ! -d "$sdk/platforms" && -d "$HOME/Android/Sdk/platforms" ]]; then sdk="$HOME/Android/Sdk"; fi
bt=$(find "$sdk/build-tools" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort -V | tail -1 || true)
platform=$(find "$sdk/platforms" -name android.jar -type f 2>/dev/null | sort -V | tail -1 || true)
if [[ -n "${LHDC_ANDROID_PLATFORM:-}" ]]; then platform="$sdk/platforms/$LHDC_ANDROID_PLATFORM/android.jar"; fi
if [[ -n "${LHDC_ANDROID_BUILD_TOOLS:-}" ]]; then bt="$sdk/build-tools/$LHDC_ANDROID_BUILD_TOOLS"; fi
if [[ ! -d "$bt" || ! -f "$platform" ]]; then echo "Need Android SDK Build-Tools and one SDK Platform under $sdk (NDK alone is insufficient)." >&2; exit 1; fi
api_dir=$(basename "$(dirname "$platform")")
if [[ ! "$api_dir" =~ ^android-([0-9]+)$ ]] || (( BASH_REMATCH[1] < 34 )); then
    echo "Android SDK Platform 34 or newer required for adaptive/themed icon resources." >&2; exit 1
fi
for cmd in aapt2 d8 zipalign apksigner; do [[ -x "$bt/$cmd" ]] || { echo "Missing $bt/$cmd" >&2; exit 1; }; done
# Default to the original desktop key; override to match the installed Termux build.
key=$(realpath -m "${LHDC_SIGNING_KEY:-$HOME/.local/share/lhdc-quality-test/test.jks}")
[[ -f "$key" ]] || { echo "Signing key missing: $key" >&2; exit 1; }
alias=${LHDC_SIGNING_ALIAS:-lhdctest}
export LHDC_STORE_PASSWORD="${LHDC_STORE_PASSWORD:-android}"
export LHDC_KEY_PASSWORD="${LHDC_KEY_PASSWORD:-$LHDC_STORE_PASSWORD}"
keytool -list -keystore "$key" -storepass:env LHDC_STORE_PASSWORD -alias "$alias" >/dev/null
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
source="$root/source/lsposed-v43"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir stubclasses classes dex generated
# Keep the Xposed API stubs out of the APK.
mapfile -d '' -t stubs < <(find "$source/stub" -name '*.java' -print0 | sort -z)
mapfile -d '' -t sources < <(find "$source/src" -name '*.java' -print0 | sort -z)
(( ${#stubs[@]} && ${#sources[@]} )) || { echo "Missing source files" >&2; exit 1; }
javac --release 8 -d stubclasses "${stubs[@]}"
jar cf stub.jar -C stubclasses .
resources=()
if [[ -d "$source/res" ]]; then
    "$bt/aapt2" compile --dir "$source/res" -o resources.zip
    resources=(resources.zip)
fi
"$bt/aapt2" link -I "$platform" --manifest "$source/AndroidManifest.xml" -A "$source/assets" --java generated "${resources[@]}" -o unsigned.apk
mapfile -d '' -t generated_sources < <(find generated -name '*.java' -print0 | sort -z)
javac --release 8 -classpath "stub.jar:$platform" -d classes "${sources[@]}" "${generated_sources[@]}"
jar cf hook.jar -C classes .
"$bt/d8" --min-api 28 --lib "$platform" --classpath stub.jar --output dex hook.jar
(cd dex && zip -q ../unsigned.apk classes*.dex)
"$bt/zipalign" -f 4 unsigned.apk aligned.apk
"$bt/apksigner" sign --ks "$key" --ks-key-alias "$alias" --ks-pass env:LHDC_STORE_PASSWORD --key-pass env:LHDC_KEY_PASSWORD --out signed.apk aligned.apk
"$bt/apksigner" verify --print-certs signed.apk
"$bt/zipalign" -c 4 signed.apk
mkdir -p "$(dirname "$output")"
cp signed.apk "$output"
echo "Built: $output (not installed)"
