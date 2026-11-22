---
title: "最初の版は、画面を JPEG にして WebSocket で送り、WebRTC は後で測って決める"
status: Accepted
proposed: 2026-11-22
accepted: 2026-11-22
supersedes:
---

# 最初の版は、画面を JPEG にして WebSocket で送り、WebRTC は後で測って決める

## Decision（決定事項）

> **画面は、Agent が 1 枚ずつ JPEG にして WebSocket のバイナリで送り、ブラウザは Canvas に描く。操作イベントも同じ WebSocket に載せる。WebRTC は、この方式の遅延を測ってから導入するか決める。**

JPEG は長辺 1280px、品質 0.6、最大 30fps。送れなかった画面は捨て、遅いブラウザには送らない。

## Context（経緯・背景情報）

設計書は WebRTC（Video Track と DataChannel）を前提にしている。ただ、Cloudflare のクイックトンネル（アカウント不要）が通すのは HTTP と WebSocket で、WebRTC の UDP は通らない。WebRTC を使うと、TURN サーバーの用意が先に要り、「URL が出るまで待てば使える」という最初の体験に届かない。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: WebRTC（H.264 の Video Track と DataChannel） | 設計書どおり。低遅延、帯域に強い | 後で判断。TURN と Cloudflare のアカウントが前提になる |
| 案2: JPEG を WebSocket で送る | トンネル 1 本で通る。実装が小さい。ブラウザは `createImageBitmap` で描く | 採用 |
| 案3: H.264 を WebSocket で送り、WebCodecs で復号 | JPEG より帯域が小さい | 見送り。Safari の対応と、エンコーダーの調整が要る。案 2 の実測で足りなければ検討する |

## Consequences（結果）

- 同じ Mac のブラウザで、スクロール中に 8〜14fps、1 枚あたり約 50KB を測った（iPhone 18 Pro、iOS 27.3、Mac の Agent とブラウザ）。外のネットワークでの遅延は、まだ測っていない。
- 画面が止まっているときは、フレームを送らない（0.5〜1fps）。
- 帯域が足りない相手には、`maxLongSide` と `quality` を下げる。いまは固定値で、自動では変えない。
- 映像と操作が同じ接続なので、切断時に両方が同時に切れる。ブラウザは自動でつなぎ直す。

## References（参照）

- 設計書: [Architecture.md](../Architecture.md) の 4.1、4.2
- 関連 ADR: 0004
