#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bt=${BUILD_TOOLS:-"${ANDROID_HOME}/build-tools/35.0.0"}
platform=${ANDROID_JAR:-"${ANDROID_HOME}/platforms/android-35/android.jar"}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/classes" "$work/dex"
curl -fsSL https://repo.maven.apache.org/maven2/com/google/zxing/core/3.5.3/core-3.5.3.jar -o "$work/core.jar"
echo "8d8064c1636fdaef7189dd9055c7d59950a8940a12f2293956446ec3c109fd82  $work/core.jar" | sha256sum -c -
javac --release 8 -encoding UTF-8 -classpath "$platform:$work/core.jar" -d "$work/classes" src/app/lyricdesk/mobile/*.java
jar cf "$work/app.jar" -C "$work/classes" .
"$bt/d8" --lib "$platform" --min-api 29 --release --output "$work/dex" "$work/app.jar" "$work/core.jar"
"$bt/aapt2" compile --dir res -o "$work/resources.zip"
"$bt/aapt2" link "$work/resources.zip" -o "$work/base.apk" --manifest AndroidManifest.xml -I "$platform"
(cd "$work/dex" && zip -q "$work/base.apk" classes.dex)
"$bt/zipalign" -f 4 "$work/base.apk" "$work/aligned.apk"
"$bt/apksigner" sign --ks "${LYRIC_KEYSTORE:?}" --ks-key-alias lyric --ks-pass env:LYRIC_STORE_PASS --out "$work/Lyric.apk" "$work/aligned.apk"
"$bt/apksigner" verify --verbose "$work/Lyric.apk"
cp "$work/Lyric.apk" ../Lyric.apk
