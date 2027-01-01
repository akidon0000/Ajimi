#!/bin/bash
# Mac アプリ（Apps/Mac）を Apps/Mac/.build/Ajimi.app に組み立てる。
set -euo pipefail

cd "$(dirname "$0")/../Apps/Mac"
/usr/bin/xcrun swift build -c release
app=.build/Ajimi.app
/bin/rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/Ajimi "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
# この Mac で使うための署名。ほかの Mac に配るには Developer ID での署名と公証が要る（ADR 0032）
codesign --force --sign - "$app"
echo "できた: $(pwd)/$app"
