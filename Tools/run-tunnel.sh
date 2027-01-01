#!/bin/bash
# ログイン時に launchd から呼ばれ、固定 URL のトンネルで make tunnel を起動する。
# トークンは hq の secrets/（git に入らない）から読む。手で動かすときも、このスクリプトを使ってよい。
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TOKEN_FILE="${TUNNEL_TOKEN_FILE:-$HOME/ghq/github.com/akidon0000/hq/secrets/web-ios-simulator/tunnel-token}"

if [[ ! -r "$TOKEN_FILE" ]]; then
  echo "トークンのファイルが無い: $TOKEN_FILE" >&2
  exit 1
fi

# launchd の PATH には Homebrew が入らないので、cloudflared と node を見つけられるように足す
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

cd "$REPO"
TUNNEL_TOKEN="$(cat "$TOKEN_FILE")"
export TUNNEL_TOKEN
export PUBLIC_URL="https://web-ios-simulator.akidon0000.com"
# WebRTC の中継（TURN）。無ければ STUN だけで動く（ADR 0020）
SECRETS_DIR="$(dirname "$TOKEN_FILE")"
if [[ -r "$SECRETS_DIR/turn-key-id" && -r "$SECRETS_DIR/turn-api-token" ]]; then
  CLOUDFLARE_TURN_KEY_ID="$(cat "$SECRETS_DIR/turn-key-id")"
  export CLOUDFLARE_TURN_KEY_ID
  CLOUDFLARE_TURN_API_TOKEN="$(cat "$SECRETS_DIR/turn-api-token")"
  export CLOUDFLARE_TURN_API_TOKEN
fi
export PORT=8788
# PR ごとのプレビュー（ADR 0028）。アプリは GitHub Actions（.github/workflows/ajimi.yml）がビルドする（ADR 0039）
export PR_REPO="${PR_REPO:-akidon0000/Ajimi}"
# ログインした人だけに見せる（Cloudflare Access、ADR 0030）。どちらもログイン画面の URL に出る値で、秘密ではない
export ACCESS_TEAM_DOMAIN="restless-wind-c5ac.cloudflareaccess.com"
export ACCESS_AUD="257a386c4dc23aebca8ae0235996097a9f96dc62f32b963b1c63aa312d484854"

exec make tunnel
