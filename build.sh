#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=build/Payload/Lyric.app
mkdir -p "$app"
if [[ -n "${ZIG:-}" ]]; then
  sdk="${SDKROOT:?set SDKROOT}"
  "$ZIG" cc -target aarch64-ios.14.0 -isysroot "$sdk" -F"$sdk/System/Library/Frameworks" -I"$sdk/usr/include" -L"$sdk/usr/lib" -fobjc-arc -fblocks -O2 -Wno-nullability-completeness main.m -framework AVFoundation -framework UIKit -framework Foundation -framework CoreImage -framework CoreGraphics -framework QuartzCore -lobjc -o "$app/Lyric"
else
  xcrun -sdk iphoneos clang -target arm64-apple-ios14.0 -fobjc-arc -fblocks -O2 main.m -framework AVFoundation -framework UIKit -framework Foundation -framework CoreImage -framework CoreGraphics -framework QuartzCore -o "$app/Lyric"
fi
cp Info.plist "$app/"
(cd build && zip -q -r ../Lyric.ipa Payload)
