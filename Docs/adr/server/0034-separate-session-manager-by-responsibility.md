---
title: "Session Manager を責務ごとに分け、依存の向きを一方向にする"
status: Accepted
proposed: 2027-01-01
accepted: 2027-01-01
supersedes:
---

# Session Manager を責務ごとに分け、依存の向きを一方向にする

## Decision（決定事項）

> Session Manager は 1 つのプロセスのまま、中を責務ごとに分ける。依存は「入口 → HTTP → 機能 → 共通の部品」の一方向にする。

- 機能（セッション、端末、PR プレビュー、GitHub）は HTTP を知らない。利用者に返すエラーの型は、共通の部品に置く。
- 設定（`config.ts`）は値だけを持つ。部品の組み立ては、入口（`main.ts`、`join.ts`、`updateApp.ts`）が行う。
- PR プレビューは、GitHub をインターフェース越しに使う。GitHub App と `gh` のどちらで呼ぶかは、GitHub の側で決める。

## Context（経緯・背景情報）

機能を足すたびに `src/` の直下にファイルが増え、33 個になった。エラーの型が `http.ts` にあったため、セッションや GitHub の処理が HTTP に依存し、循環もあった。`config.ts` が部品まで作るので、`make app` だけでも GitHub App の設定を確かめ、WebRTC のネイティブの部品を読み込んでいた。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: 現状維持 | 直下に並べ続ける | 不採用。1 か所の変更が、関係のない機能に届く |
| 案2: PR プレビューなどを別のプロセスやパッケージに分ける | 境界は強くなる | 不採用。1 台の Mac で動かす規模では、起動と更新の手間が増えるだけになる。機能ごとに別の Mac で動かすことになったら見直す |
| 案3: 1 つのプロセスのまま、中を分ける | 動かし方は変わらない | 採用 |

## Consequences（結果）

- 起動のコマンド、環境変数、保存するファイルの場所は変わらない。
- 新しい機能は、どの責務に入るかを先に決めてから足す。

## References（参照）

- 関連 ADR: [0004](0004-split-agent-and-session-manager.md)、[0027](0027-build-the-app-in-a-separate-process.md)、[0029](0029-integrate-pr-previews-with-github-app.md)
