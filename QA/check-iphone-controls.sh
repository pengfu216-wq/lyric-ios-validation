#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -ne 2 ]]; then
    echo "Usage: $0 <connected iPhone UDID> <Apple Development Team ID>" >&2
    xcrun devicectl list devices
    exit 2
fi

device_id=$1
development_team=$2
result_dir=$(mktemp -d "${TMPDIR:-/tmp}/lyric-iphone-XXXXXX")
echo "XCTest result bundle: $result_dir/ControlCenter.xcresult"
xcodegen generate
xcodebuild test \
    -project Lyric.xcodeproj -scheme Lyric -configuration Release \
    -destination "platform=iOS,id=$device_id" \
    -parallel-testing-enabled NO -testLanguage en -testRegion US \
    -only-testing:Acceptance/Acceptance/testControlCenterTransport \
    -derivedDataPath "$result_dir/build" -resultBundlePath "$result_dir/ControlCenter.xcresult" \
    -allowProvisioningUpdates "DEVELOPMENT_TEAM=$development_team" CODE_SIGN_STYLE=Automatic
