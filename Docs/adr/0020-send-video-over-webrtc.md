---
title: "映像は H.264 の WebRTC で送り、JPEG の WebSocket はフォールバックとして残す"
status: Accepted
proposed: 2026-11-23
accepted: 2026-11-23
supersedes: "0005 の、WebRTC は後で測って決める部分"
---

# 映像は H.264 の WebRTC で送り、JPEG の WebSocket はフォールバックとして残す

## Decision（決定事項）

> **映像を、Session Manager が閲覧者ごとの WebRTC の映像トラックで送る。sim-agent は VideoToolbox で H.264 にして Session Manager へ渡すだけにする。WebRTC がつながらないときは、今の JPEG の WebSocket に戻す。操作とシグナリングは、既存の WebSocket のまま使う。**

- 目的は、タップから画面が変わるまでの遅延を減らすこと。
- TURN は Cloudflare のものを使う。資格情報は Session Manager が短命のものを発行する。
- 設計と手順は [Docs/WebRTC.md](../WebRTC.md)。

## Context（経緯・背景情報）

- ADR 0005 は、クイックトンネルが UDP を通さず、TURN も無かったため、JPEG の WebSocket で始めた。WebRTC は遅延を測って決めるとした。
- いまは固定ドメインと名前付きトンネルがある（ADR 0012、0013）ので、Cloudflare のアカウントは前提にできる。
- 同じ Mac の中では、スクロール中に 8〜14fps、1 枚約 50KB だった。外のネットワークの遅延は測っていない。
- 遅延を減らしたいという要望があり、WebRTC へ移すと決めた。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: 現状維持（JPEG の WebSocket） | 実装が小さい。帯域を食い、TCP で詰まると遅れが積もる | 不採用。遅延を減らしたい |
| 案2: sim-agent が WebRTC を直接話す | 経路が最短。閲覧者ごとの接続を Agent が持ち、ADR 0004 の分担から外れる。Swift 用のライブラリが大きい | 不採用 |
| 案3: Agent は H.264 を渡し、Session Manager が WebRTC で配る | 分担が今のまま。閲覧者への配り分けが楽。Mac 内で 1 回経由する | 採用 |
| 案4: H.264 を WebSocket で送り、WebCodecs で復号 | UDP も TURN も要らない。TCP なので、詰まると遅れる | 不採用。遅延が目的 |

## Consequences（結果）

- 遅延が縮むかは、実機で測る。先に今の JPEG 方式のベースラインを取る（WebRTC.md の 6、7）。
- JPEG の経路は残るので、コードは当面 2 本になる。外すかどうかは、安定してから別の ADR で決める。
- 自宅の回線によっては、直接つながらず TURN 経由になる。経路をログに残す。
- Cloudflare の API トークンを、トンネルのトークンと同じく非公開ファイルで持つ。
- `node-datachannel` 0.33.6 は、Node 24 の arm64 で動き、H.264 を RTP にして送れた。ブラウザ（Chrome 系）で映像が再生された。
- 同じ Mac のブラウザでの、タップから画面が変わるまでの中央値は、JPEG が 28 ms、WebRTC が 33 ms で、差は無かった（各 10 回）。外のネットワークでの比較は、まだ測っていない。ここで差が出なければ、この移行は効果が無かったと判断する。
- キーフレームは、2 秒ごとと、閲覧者の入室時に出す。使うライブラリがブラウザからの PLI を受ける部品を公開していないため。
- 未確認: スマホ回線と TURN 経由の遅延。10 秒で JPEG に戻る動き。
- 操作を DataChannel に移すかは、映像だけ替えた結果を見て、別の ADR で決める。

## References（参照）

- 設計: [Docs/WebRTC.md](../WebRTC.md)
- 関連 ADR: 0004（Agent と Session Manager の分担）、0005（置き換える部分）、0012・0013（名前付きトンネル）
