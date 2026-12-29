#!/bin/bash
# Build Shrinkroll under the external build root and verify basic simulator bundle integrity.
set -euo pipefail
cd "$(dirname "$0")"

release=0
if [ "${1:-}" = "--release" ]; then
    release=1
    shift
fi

if [ "$#" -gt 0 ]; then
    echo "Usage: bash build.sh [--release]" >&2
    exit 2
fi

build_root="$HOME/Library/Developer/Projects/Shrinkroll"
derived="$build_root/Build/DerivedData"
mkdir -p "$derived"

python3 generate_project.py

if [ "$release" -eq 1 ]; then
    xcodebuild \
        -project Shrinkroll.xcodeproj \
        -scheme Shrinkroll \
        -configuration Release \
        -sdk iphoneos \
        -destination 'generic/platform=iOS' \
        -derivedDataPath "$derived" \
        CODE_SIGNING_ALLOWED=NO \
        build
    echo "Release device compile succeeded."
    exit 0
fi

xcodebuild \
    -project Shrinkroll.xcodeproj \
    -scheme Shrinkroll \
    -configuration Debug \
    -sdk iphonesimulator \
    -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
    -derivedDataPath "$derived" \
    build

app_bundle="$derived/Build/Products/Debug-iphonesimulator/Shrinkroll.app"
python3 Tests/check_signing.py --basic "$app_bundle"
