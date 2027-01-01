---
title: "URL を固定するときは、Cloudflare の名前付きトンネルをトークンで動かす"
status: Accepted
proposed: 2026-11-23
accepted: 2026-11-23
supersedes:
---

# URL を固定するときは、Cloudflare の名前付きトンネルをトークンで動かす

## Decision（決定事項）

> **環境変数 `TUNNEL_TOKEN` と `PUBLIC_URL` を渡すと、Session Manager が `cloudflared tunnel run --token` を起動し、`PUBLIC_URL` を案内する。渡さなければ、今までどおりクイックトンネル（ADR 0010）。**

`/ready` で、エッジにつながったことを待つのは同じ（ADR 0010）。

## Context（経緯・背景情報）

クイックトンネルの URL は起動のたびに変わる。参加 URL を人に渡しておくには、固定したい。ADR 0010 の案 2 を採る。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: Cloudflare の名前付きトンネル（トークン） | Cloudflare のアカウントと、Cloudflare に載せたドメインが要る。ダッシュボードで作ったトークンだけで動き、`cloudflared login` が要らない | 採用 |
| 案2: `cloudflared login` と設定ファイル | Mac に証明書と設定ファイルを置く。手順が増える | 不採用 |
| 案3: Tailscale Funnel、ngrok | ドメインが要らない。Cloudflare を使っているので、増やさない | 不採用 |

## Consequences（結果）

- 事前に、人がダッシュボードで次を行う（[Publish.md](../../server/Publish.md)）。トンネルを作る、公開ホスト名を `http://127.0.0.1:<PORT>`（既定 8787）に向ける、トークンを控える。
- トンネルは Mac ごとに 1 本作る。同じトンネルに複数の機器をつなぐと、どの機器に通信が届くか分からなくなる。
- トークンは秘密。リポジトリに入れない。環境変数で渡す。

## References（参照）

- 実装: `Services/SessionManager/src/http/tunnel.ts` の `startNamedTunnel`
- 関連 ADR: 0010（クイックトンネル。案 2 をここで採る）、0011
