#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
javac --release 8 -d "$work" "$root/source/lsposed-v43/src/org/lhdc/qualitytest/Telemetry.java" "$root/tests/TelemetryTest.java" "$root/source/lsposed-v43/src/org/lhdc/qualitytest/FormatOptions.java" "$root/tests/FormatOptionsTest.java"
java -cp "$work" org.lhdc.qualitytest.TelemetryTest "$@"

java -cp "$work" org.lhdc.qualitytest.FormatOptionsTest
