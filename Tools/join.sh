#!/bin/bash
# make join の本体。初めてつなぐときだけ、参加用トークンを尋ねる（履歴やプロセス一覧に残さないため、引数では受けない）。
set -euo pipefail
cd "$(dirname "$0")/.."

KEY_FILE="${HOST_KEY_FILE:-Services/SessionManager/.data/host-key}"
if [[ ! -f "$KEY_FILE" && -z "${JOIN_TOKEN:-}" && -n "${1:-}" ]]; then
  read -rsp "参加用トークン（入力は画面に出ない）: " JOIN_TOKEN
  echo
  export JOIN_TOKEN
fi
exec caffeinate -ims node Services/SessionManager/src/join.ts "${1:-}"
