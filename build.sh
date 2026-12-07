#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcodegen generate
xcodebuild archive -archivePath "$work/Lyric.xcarchive" -quiet -project Lyric.xcodeproj -scheme Lyric -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$work/derived" CODE_SIGNING_ALLOWED=NO
mkdir "$work/Payload"
cp -R "$work/Lyric.xcarchive/Products/Applications/Lyric.app" "$work/Payload/"
test -f "$work/Payload/Lyric.app/Assets.car"
(cd "$work" && zip -qr Lyric.ipa Payload)
cp "$work/Lyric.ipa" .
