#!/bin/bash
# ブラウザ用のサーバーを本物の Simulator で動かし、画面が届くことを確かめる。手元では make smoke-server。
# 使い方: Tools/smoke-server.sh <Sample.app の絶対パス>
set -euo pipefail
cd "$(dirname "$0")/.."

log=$(mktemp)
# 動いているサービスと重ならないように、ポートと端末の番号をずらす。CI の Mac は遅いので、準備を長く待つ
AUTO_SESSION=1 APP_PATH="$1" PORT=8799 AGENT_PORT=9400 DEVICE_SLOT_OFFSET=90 PREPARE_SECONDS=1200 IDLE_SECONDS=600 \
  HOSTS_FILE="$log.hosts" STATS_FILE="$log.stats" node Services/SessionManager/src/main.ts >"$log" 2>&1 &
server=$!
finish() {
  kill "$server" 2>/dev/null || true
  wait "$server" 2>/dev/null || true
}
trap finish EXIT

# 端末の消去と起動を待つ
for _ in $(seq 720); do
  url=$(grep -oE 'http://localhost:8799/s/[A-Za-z0-9_-]+' "$log" | head -1 || true)
  [ -z "$url" ] || break
  kill -0 "$server" 2>/dev/null || break
  grep -q BROKEN "$log" && break
  sleep 2
done
if [ -z "${url:-}" ]; then
  echo "だめ: セッションの URL が出なかった"
  cat "$log"
  exit 1
fi

# 画面が 1 枚も届かなければ、probe が失敗で終わる
if ! node Services/SessionManager/scripts/probe.ts "$url" --swipe 0.5,0.7,0.5,0.3 --seconds 10 --wait 300; then
  echo "だめ: 画面が届かなかった"
  tail -40 "$log"
  exit 1
fi
echo "OK: ブラウザに画面が届く"
