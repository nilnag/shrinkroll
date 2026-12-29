#!/bin/bash
# Build, verify, and optionally upload an iOS TestFlight archive under the external build root.
set -euo pipefail
cd "$(dirname "$0")"

upload=0
if [ "${1:-}" = "--upload" ]; then
    upload=1
    shift
fi

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
    echo 'Usage: bash archive-testflight.sh [--upload] TEAM_ID BUNDLE_ID [BUILD_NUMBER]' >&2
    exit 2
fi

team_id="$1"
bundle_id="$2"
build_number="${3-1}"

if [[ ! "$build_number" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
    echo "FAIL: Invalid BUILD_NUMBER '$build_number'" >&2
    exit 2
fi

build_root="$HOME/Library/Developer/Projects/Shrinkroll/Build/TestFlight"
derived="$build_root/DerivedData"
archive="$build_root/Shrinkroll-b${build_number}.xcarchive"
export_dir="$build_root/Export-b${build_number}"
export_plist="$build_root/ExportOptions-b${build_number}.plist"

mkdir -p "$build_root" "$derived"
rm -rf "$archive" "$export_dir"

python3 generate_project.py \
    --team-id "$team_id" \
    --bundle-id "$bundle_id" \
    --build-number "$build_number"

xcodebuild \
    -project Shrinkroll.xcodeproj \
    -scheme Shrinkroll \
    -configuration Release \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$derived" \
    -archivePath "$archive" \
    -allowProvisioningUpdates \
    "DEVELOPMENT_TEAM=$team_id" \
    "SHRINKROLL_APP_BUNDLE_IDENTIFIER=$bundle_id" \
    "CURRENT_PROJECT_VERSION=$build_number" \
    archive 2>&1 | tee "$build_root/archive-b${build_number}.log"

app_bundle="$archive/Products/Applications/Shrinkroll.app"
python3 Tests/check_signing.py "$app_bundle"

test -f "$app_bundle/PrivacyInfo.xcprivacy"

organizer_day="$HOME/Library/Developer/Xcode/Archives/$(date +%Y-%m-%d)"
organizer_archive="$organizer_day/Shrinkroll b${build_number} $(date +%H.%M.%S).xcarchive"
mkdir -p "$organizer_day"
ditto "$archive" "$organizer_archive"
echo "Archived: $archive"

if [ "$upload" -eq 0 ]; then
    echo "Next: re-run with --upload to push to App Store Connect / TestFlight."
    exit 0
fi

cat > "$export_plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key>
	<string>upload</string>
	<key>method</key>
	<string>app-store-connect</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>${team_id}</string>
	<key>uploadSymbols</key>
	<true/>
</dict>
</plist>
EOF

# Pin PATH to system binaries so /usr/bin/rsync does not hit GNU rsync from Nix/Homebrew.
PATH="/usr/bin:/bin:/usr/sbin:/sbin" xcodebuild \
    -exportArchive \
    -archivePath "$archive" \
    -exportOptionsPlist "$export_plist" \
    -exportPath "$export_dir" \
    -allowProvisioningUpdates 2>&1 | tee "$build_root/upload-b${build_number}.log"
