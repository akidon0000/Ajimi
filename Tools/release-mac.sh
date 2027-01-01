#!/bin/bash
# 配布用の Mac アプリを作る。Developer ID で署名し、Apple の公証を受け、zip にする。GitHub には上げない。
# 使い方: Tools/release-mac.sh
# 版は Apps/Mac/Info.plist の CFBundleShortVersionString。ビルド番号は、コミットの数から付ける。
set -euo pipefail
cd "$(dirname "$0")/.."

[ -z "$(git status --porcelain)" ] || { echo "コミットしていない変更がある"; exit 1; }
identity="Developer ID Application: Matsuyama Akihiro (XSC9AJPSP3)"
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Apps/Mac/Info.plist)
app=Apps/Mac/.build/Ajimi.app
zip="Apps/Mac/.build/Ajimi-$version.zip"

Tools/build-mac.sh
/usr/libexec/PlistBuddy -c "Set CFBundleVersion $(git rev-list --count HEAD)" "$app/Contents/Info.plist"
# この Mac のフォルダの名前などが入っている、デバッグ用の情報を落とす
/usr/bin/xcrun strip -S -x "$app/Contents/MacOS/Ajimi" "$app/Contents/MacOS/axsim-mcp"
codesign --force --options runtime --timestamp --sign "$identity" "$app/Contents/MacOS/axsim-mcp"
codesign --force --options runtime --timestamp --entitlements Apps/Mac/Ajimi.entitlements --sign "$identity" "$app"
codesign --verify --strict --deep "$app"

# 公証に使う App Store Connect の API キー。値は表示しない
config="$HOME/.asc/config.json"
key_id=$(jq -er '.keys[0].key_id' "$config")
issuer=$(jq -er '.keys[0].issuer_id' "$config")
key=$(jq -er '.keys[0].private_key_path' "$config")
/bin/rm -f "$zip"
ditto -c -k --norsrc --keepParent "$app" "$zip"
/usr/bin/xcrun notarytool submit "$zip" --wait \
  --key "$key" --key-id "$key_id" --issuer "$issuer"
# 公証の結果をアプリに付けてから、固め直す。インターネットにつながらない Mac でも開けるようにするため
/usr/bin/xcrun stapler staple "$app"
/bin/rm -f "$zip"
ditto -c -k --norsrc --keepParent "$app" "$zip"
spctl --assess --type execute -vv "$app"
echo "できた: $(pwd)/$zip"
