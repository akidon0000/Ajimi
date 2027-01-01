#!/bin/bash
# 新しい Mac を、ajimi を動かせる状態にする。何度流してもよい（入っているものは飛ばす）。
# 手順の全体は Docs/server/Setup.md。パスワードが要る設定（自動ログインなど）はここでは行わない。
set -euo pipefail
cd "$(dirname "$0")/.."

step() { printf '\n== %s\n' "$*"; }
fail() {
  printf '\n!! %s\n' "$*" >&2
  exit 1
}

NODE_VERSION=24.15.0
PNPM_VERSION=10.34.1

step "Xcode"
developer_dir=$(xcode-select -p 2>/dev/null) || fail "Xcode が無い。App Store から入れ、一度起動して追加コンポーネントを入れる"
[[ "$developer_dir" == *.app/Contents/Developer ]] ||
  fail "xcode-select が Xcode を指していない（$developer_dir）。sudo xcode-select -s /Applications/Xcode.app を実行する"
/usr/bin/xcrun simctl help >/dev/null 2>&1 || fail "simctl が動かない。Xcode を一度起動して、ライセンスに同意する（sudo xcodebuild -license accept）"
echo "Xcode: $developer_dir"

has_ios_runtime() {
  /usr/bin/xcrun simctl list runtimes -j | /usr/bin/python3 -c \
    'import json,sys; sys.exit(0 if any(r["isAvailable"] and "iOS" in r["identifier"] for r in json.load(sys.stdin)["runtimes"]) else 1)'
}
if has_ios_runtime; then
  echo "iOS ランタイム: あり"
else
  echo "iOS ランタイムを入れる（数 GB。時間がかかる）"
  /usr/bin/xcrun xcodebuild -downloadPlatform iOS
  has_ios_runtime || fail "iOS ランタイムを入れられなかった。Xcode の Settings > Components から入れる"
fi

step "Homebrew と cloudflared"
command -v brew >/dev/null || fail "Homebrew が無い。https://brew.sh の 1 行を、パスワードを入れられるターミナルで実行する"
command -v cloudflared >/dev/null || brew install cloudflared
echo "cloudflared: $(cloudflared --version 2>&1 | head -1)"

step "Node $NODE_VERSION と pnpm $PNPM_VERSION"
if command -v mise >/dev/null; then
  # .mise.toml の 2 つだけを入れる（mise install だけだと、全体の設定にある別の版まで入れようとする）
  mise install --yes "node@$NODE_VERSION" "pnpm@$PNPM_VERSION"
  PATH="$(mise where "node@$NODE_VERSION")/bin:$(mise where "pnpm@$PNPM_VERSION"):$PATH"
  export PATH
else
  [[ "$(node --version 2>/dev/null)" == v24.* ]] || brew install node@24
  PATH="$(brew --prefix)/opt/node@24/bin:$PATH"
  export PATH
  [[ "$(pnpm --version 2>/dev/null)" == 10.* ]] || npm install --global "pnpm@$PNPM_VERSION"
fi
[[ "$(node --version)" == v24.* ]] || fail "Node 24 にならない（$(node --version)）"
echo "node: $(node --version)、pnpm: $(pnpm --version)"

step "依存とビルド"
pnpm install --frozen-lockfile
(cd Services/SimulatorAgent && /usr/bin/xcrun swift build -c release)
pnpm --filter @wis/web build
pnpm -r typecheck

step "できた"
cat <<'DONE'
次で動かす。出てくる「デモ URL」を、スマホなど別のネットワークの端末で開く。

  make tunnel

この Mac からデモ URL を開くと、DNS が追いつくまで数分開けないことがある（外の端末からは開ける）。
DONE
