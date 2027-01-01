#!/bin/bash
# Mac アプリ（Apps/Mac）を Apps/Mac/.build/Ajimi.app に組み立てる。
set -euo pipefail

cd "$(dirname "$0")/../Apps/Mac"
/usr/bin/xcrun swift build -c release
app=.build/Ajimi.app
/bin/rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Ajimi .build/release/axsim-mcp "$app/Contents/MacOS/"
# 画面の文言の翻訳
/usr/bin/xcrun xcstringstool compile Localizable.xcstrings --output-directory "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
# 外形は macOS の標準の角丸（1024 のうち 824 角、半径 185）に合わせる。違う形だと、灰色の枠に入れて縮められる
cp AppIcon.icns ../../Tools/ajimi-workflow.yml "$app/Contents/Resources/"
# この Mac で使うための署名。ほかの Mac に配るものは Tools/release-mac.sh で作る（ADR 0042）
codesign --force --sign - "$app"
echo "できた: $(pwd)/$app"
