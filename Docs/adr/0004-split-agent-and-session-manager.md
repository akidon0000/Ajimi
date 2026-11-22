---
title: "Simulator を動かす Agent（Swift）と、セッションを管理する Session Manager（Node）を別のプロセスに分ける"
status: Accepted
proposed: 2026-11-22
accepted: 2026-11-22
supersedes:
---

# Simulator を動かす Agent（Swift）と、セッションを管理する Session Manager（Node）を別のプロセスに分ける

## Decision（決定事項）

> **`sim-agent`（Swift）は、127.0.0.1 の WebSocket だけで待ち、Simulator の起動・画面・入力を受け持つ。HTTP、セッション、認証、トンネルは Session Manager（Node）が受け持ち、Agent へ WebSocket でつなぐ。**

Agent は 1 度に 1 セッションだけを持つ。Session Manager が Agent を子プロセスとして起動する。

## Context（経緯・背景情報）

設計書は、Simulator Agent をブラウザや Cloudflare の実装に依存させず、将来は Mac ごとに置いてセッションを割り当てる構成を目指している。一方で、画面の取得と入力の注入は CoreSimulator の非公開 API を叩くので Swift（Objective-C）でしか書けない。HTTP の配信、トークン、状態遷移、トンネルは、Node のほうが短く書ける。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: 全部 Swift の 1 プロセス | 配布は楽。HTTP と WebSocket のサーバーを Swift で書く（Network.framework か外部ライブラリ） | 不採用。セッション管理と配信の変更のたびに Swift を触る。将来、Agent を複数台に置くときに分けにくい |
| 案2: Agent と Manager を別プロセスに分ける | Agent は 127.0.0.1 の WebSocket のみ。Manager が外向きを持つ | 採用 |
| 案3: Agent を stdin/stdout の JSON 行で操作する | プロセス間の通信がいちばん単純 | 不採用。画面（バイナリ）の流れと、将来ホストをまたぐ構成に WebSocket のほうが素直 |

## Consequences（結果）

- Agent は外から直接つなげない（127.0.0.1 限定）。外に見えるのは Session Manager の HTTP と、`/ws/<セッション ID>` だけ。
- 将来は、Agent の接続先を `127.0.0.1` からホスト名へ変えるだけで、複数台の Mac を Manager から使える。
- Agent と Manager の間のメッセージは、`Packages/Protocol/src/index.ts` に型で書き、Swift 側は手で合わせる。ずれると実行時まで気づけない。

## References（参照）

- 設計書: [Architecture.md](../Architecture.md) の 3.2、6.2
- 関連 ADR: 0005、0006
