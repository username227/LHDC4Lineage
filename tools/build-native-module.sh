#!/bin/sh
# Build the Android helper from the same recipes used by the desktop generator.
# Usage: tools/build-native-module.sh /absolute/path/to/module.zip
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
case "${1:-}" in /*.zip) output=$1;; *) echo 'Specify an absolute output .zip path' >&2; exit 2;; esac
[ ! -e "$output" ] && [ ! -L "$output" ] || { echo 'Output already exists' >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/src" "$work/module"
cp "$root/tools/native-patcher/main.go" "$root/tools/native-locator-recipe.json" "$root/tools/native-generator-recipe.json" "$work/src/"
cp -R "$root/module/." "$work/module/"
# No Go modules or downloads required; android/arm64 uses the Android linker.
(cd "$work/src"; CGO_ENABLED=0 GOOS=android GOARCH=arm64 GOTOOLCHAIN=local go build -trimpath -ldflags='-s -w -buildid=' -o "$work/module/native-patcher" main.go)
chmod 755 "$work/module/native-patcher" "$work/module/patch-dispatch.sh"
(cd "$work/module"; zip -X -q -r "$work/module.zip" .)
# Publish only the complete ZIP. Keep the output directory outside the repo.
cp "$work/module.zip" "$output"
