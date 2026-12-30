#!/bin/bash
# Builds build/Chipper.app for Apple silicon and Intel Macs.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Chipper.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS"

jobs=()
for arch in arm64 x86_64; do
    swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" \
        Sources/*.swift -o "build/Chipper-$arch" &
    jobs+=($!)
done
for job in "${jobs[@]}"; do wait "$job"; done
lipo -create build/Chipper-arm64 build/Chipper-x86_64 -output "$APP/Contents/MacOS/Chipper"
rm build/Chipper-arm64 build/Chipper-x86_64

cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $APP"
