#!/bin/bash
# try.sh <checkout folder>: builds the test program, starts it and talks to its door as an outside client does.
set -uo pipefail
co="$PWD/$1"; dd="$RUNNER_TEMP/dd-$1"; meet="$(mktemp -d)"; here="$(cd "$(dirname "$0")" && pwd)"
cp "$here/GoldenDoorHost.swift" "$co/FourDSTEMStudioTests/"
args=(-project "$co/FourDSTEMStudio.xcodeproj" -scheme FourDSTEMStudio -configuration Debug -destination platform=macOS -derivedDataPath "$dd" -jobs 4
  -disableAutomaticPackageResolution -skipPackagePluginValidation -parallel-testing-enabled NO -only-testing:FourDSTEMStudioTests/GoldenDoorHost
  -testLanguage en -testRegion US SWIFT_OPTIMIZATION_LEVEL=-O CODE_SIGNING_ALLOWED=NO)
xcodebuild build-for-testing "${args[@]}" > "$RUNNER_TEMP/build-$1.log" 2>&1 || { grep -E "error:" "$RUNNER_TEMP/build-$1.log" | sort -u | head -30; tail -5 "$RUNNER_TEMP/build-$1.log"; exit 1; }
echo "built"; git -C "$co" status --porcelain
TEST_RUNNER_GOLDEN_DOOR="$meet" TEST_RUNNER_GOLDEN_PID=$$ xcodebuild test-without-building "${args[@]}" > "$RUNNER_TEMP/host-$1.log" 2>&1 & host=$!
python3 "$here/client.py" "$meet" FourDSTEMStudio; rc=$?
touch "$meet/stop"; wait $host; echo "the test program ended with $?"
grep -E "error:|Test Case|TEST " "$RUNNER_TEMP/host-$1.log" | head -20
exit $rc
