---
title: "端末を載せる Mac から受付へつなぎ、Mac ごとの鍵で確かめる"
status: Accepted
proposed: 2026-12-28
accepted: 2026-12-28
---

# 端末を載せる Mac から受付へつなぎ、Mac ごとの鍵で確かめる

## Decision（決定事項）

> **端末を載せる Mac が、受付へ WebSocket（wss）でつなぎに行く。登録は参加用トークンで一度だけ行い、以後は Mac ごとの鍵を使う。**

- 映像（WebRTC）は、端末のある Mac からブラウザへ直接送る。受付を通すのは、操作、取り決め、WebRTC が使えないときの JPEG だけ。
- 受付には鍵のハッシュだけを置く。管理画面から 1 台ずつ取り消せる。取り消すと、参加用トークンも新しくなる。
- `ws://` は、同じ Mac の中だけで許す。
- 接続が切れたら新しい割り当てをすぐ止め、60 秒は戻るのを待つ。戻らなければ、受付はセッションを終え、Mac は使用中の端末を自分で消去する。

## Context（経緯・背景情報）

- MacBook は、自宅の外のネットワークにもいる。受付から MacBook へは、つなぎに行けない。
- 受付は、すでに Cloudflare のトンネルで https の URL を持っている（ADR 0012）。
- MacBook はスリープや移動で接続が切れる。切れた後の端末に、前の人のデータを残せない。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: 受付から各 Mac へつなぐ | 各 Mac にもトンネルか固定の住所が要る | 不採用。MacBook を足す手間が大きい |
| 案2: Mac ごとに今の仕組みを丸ごと動かし、前に振り分けを置く | 実装は少ない。待機列、管理画面、集計が Mac ごとに分かれる | 不採用。まとめて管理できない |
| 案3: 各 Mac から受付へつなぐ | 受付の URL だけで参加できる | 採用 |

## Consequences（結果）

- MacBook では `make join URL=<受付の URL>` だけで参加できる。
- 受付の Mac が止まると、全体が止まる。二重化はしない。
- 受付と Mac は、同じ版で動かす。版が違えば断り、理由を出す。
- `APP_PATH` のアプリは、Mac ごとに同じものを置く。自動の配布は段階 3 で作る。

## References（参照）

- 実装: `Services/SessionManager/src/hostProtocol.ts`、`hostGateway.ts`、`remoteHost.ts`、`hostLink.ts`、`hostRegistry.ts`、`join.ts`
- 関連 ADR: 0007（管理トークン）、0012（URL の固定）、0020（WebRTC）、0024
