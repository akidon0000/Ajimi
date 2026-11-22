---
title: "外への公開は cloudflared のクイックトンネルで行い、つながったかは cloudflared の /ready で判定する"
status: Accepted
proposed: 2026-11-22
accepted: 2026-11-22
supersedes:
---

# 外への公開は cloudflared のクイックトンネルで行い、つながったかは cloudflared の /ready で判定する

## Decision（決定事項）

> **`TUNNEL=1`（`make tunnel`）のとき、Session Manager が `cloudflared tunnel --url` を子プロセスで起動し、出てきた `https://〇〇.trycloudflare.com` をデモ URL にする。URL を案内するのは、cloudflared の metrics の `/ready` が 200 を返してから。公開 URL へ自分から問い合わせて確かめない。**

トンネルが張れなかったときは、警告を出してローカルの URL のまま動き続ける。

## Context（経緯・背景情報）

設計書の Phase 3 は「自宅以外のネットワークから URL を開いて操作できる」。Cloudflare のアカウントや DNS の設定なしで始めたい。

最初の実装では、Claude Code のサンドボックスの中で cloudflared が「Requesting new quick Tunnel」で止まり、URL が出なかった。サンドボックスの外では 4 秒で URL が出る。

URL が出た直後に公開 URL の `/api/health` を確かめる実装も試した。新しいホスト名を早く引きすぎると、この Mac の DNS（ルーター）に「無い」がキャッシュされ、数分引けなくなった。同じとき 1.1.1.1 では引けて、外からは届いていた。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: クイックトンネル（アカウント不要） | `cloudflared` 1 つで https の URL が出る。URL は起動のたびに変わる。稼働の保証は無い | 採用 |
| 案2: 名前付きトンネル（アカウントと独自ドメイン） | URL が固定。Access で守れる | 後で判断。Cloudflare のアカウントとドメインが要る |
| 案3: 公開 URL の `/api/health` で到達を確かめる | 本当に届くかを確かめられる | 不採用。この Mac の DNS に否定応答がキャッシュされる |
| 案4: cloudflared の metrics の `/ready` で判定 | DNS を使わない。エッジへの接続が 1 本でも登録されれば 200 | 採用 |

## Consequences（結果）

- `make tunnel` で、URL が出てから約 10 秒でデモ URL が出る。トンネル越しに画面の受信（6 秒で 40 枚）と、タップ・文字入力を確かめた。
- この Mac で公開 URL を開くと、DNS が追いつくまで引けないことがある。外の端末からは開ける。手元で確かめるときは `dig @1.1.1.1` で IP を引き、`curl --resolve` で叩く。
- クイックトンネルは WebSocket を通す。WebRTC の UDP は通らない（ADR 0005）。
- URL は起動のたびに変わる。固定したくなったら、案 2 を新しい ADR で決める。

## References（参照）

- 実装: `Services/SessionManager/src/tunnel.ts`
- 設計書: [Architecture.md](../Architecture.md) の 3.2、7（Phase 3）
- 関連 ADR: 0005、0007
