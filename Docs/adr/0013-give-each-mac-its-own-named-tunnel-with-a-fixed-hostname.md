---
title: "Mac ごとに専用の名前付きトンネルを作り、固定ホスト名は web-simulator.akidon0000.com にする"
status: Accepted
proposed: 2026-11-23
accepted: 2026-11-23
supersedes:
---

# Mac ごとに専用の名前付きトンネルを作り、固定ホスト名は web-simulator.akidon0000.com にする

## Decision（決定事項）

> 名前付きトンネルは、1 台の Mac に 1 本ずつ作る。今回は `web-ios-simulator-mac` を作り、公開ホスト名は `web-simulator.akidon0000.com`（転送先 `http://127.0.0.1:8788`）にする。トークンは環境変数で渡し、リポジトリにもチャットにも書かない。

## Context（経緯・背景情報）

- ADR 0012 で、名前付きトンネルをトークンで動かす方式を採った。その検証に入る前に、ドメイン `akidon0000.com` を Cloudflare で取得した。
- Cloudflare の Zero Trust にはすでに `web-ios-simulator` というトンネルがあった。Healthy だが、公開ホスト名は 0 件で、別の機器のコネクタが 1 本つながっていた。このトンネルのトークンを使うと、同じトンネルに複数の機器がつながり、どの機器に通信が届くか分からなくなる。そのため、このトンネルは使わない。
- ドメインの登録後、ダッシュボードの **Continue** は、コネクタが 1 本つながるまで押せなかった。先に cloudflared でつないでから、公開ホスト名を登録した。
- 8787 は別のプロセスが使っていたため、8788 で動かした。
- 公開ホスト名は、途中で `ios`、`simulator`、`web-simulator` と変えた。最終的に `web-simulator` にした。`ios` と `simulator` のルートは、まだ削除していない。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: 既存の `web-ios-simulator` トンネルを使う | 作り直しが要らない | 不採用。別の機器のコネクタが混ざる |
| 案2: Mac ごとに専用の名前付きトンネルを作る | トンネルの数だけ、どの機器がつながっているかを切り分けられる | 採用 |
| 案3: 現状維持（クイックトンネル） | アカウントもドメインも要らないが、URL が起動のたびに変わる | 不採用。固定 URL が目的 |

ホスト名の案は、`ios`、`simulator`、`web-simulator` を比べた。`ios` は iOS 以外の用途を含むため、使わない。`web-simulator` は用途が分かり、既存のドメインの下に収まる。

## Consequences（結果）

- 公開 URL は `https://web-simulator.akidon0000.com/` になる。`make tunnel` を再起動しても変わらない。
- トークンは、リポジトリの外の非公開ファイル（権限 600）に保存した。チャットには表示していない。トークンが漏れたら、ダッシュボードの **Refresh token**（Rotate token）で作り直す。
- 機器を増やすときは、同じ手順でトンネルを作り直す。
- ドメインは Cloudflare Registrar で取得した。年額の更新料は、更新の時点の金額になる。サブドメインは追加料金なし。
- 残っているルート `ios.akidon0000.com` と `simulator.akidon0000.com` は、同じ端末に向いている。削除するまで、どちらの URL でも開ける。
- 未確認: 別のネットワークの端末からのタップと文字入力。画面の「貼り付け」。

## References（参照）

- 関連 ADR: 0010（クイックトンネル）、0012（名前付きトンネルの方式）
- 手順: Docs/Setup.md の「URL を固定する」（ホスト名の例 `ios.example.com` と、転送先のポート 8787 は、この決定に合わせて読み替える）
