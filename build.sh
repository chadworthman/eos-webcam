#!/bin/zsh
# Tests, builds and signs "build/EOS Webcam.app". Pass --skip-tests to go straight to the build.
set -euo pipefail
cd "$(dirname "$0")"
[[ "${1:-}" == --skip-tests ]] || swift test
swift build -c release --product EOSWebcam
app="build/EOS Webcam.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
rm -f "$app/Contents/MacOS/EOSWebcam" # A running copy keeps its old file.
cp "$(swift build -c release --show-bin-path)/EOSWebcam" "$app/Contents/MacOS/EOSWebcam"
# A real certificate keeps the camera permission across rebuilds. "-" is ad hoc.
id=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --sign "${id:--}" "$app"
codesign --verify --strict "$app"
echo "Built $PWD/$app"
