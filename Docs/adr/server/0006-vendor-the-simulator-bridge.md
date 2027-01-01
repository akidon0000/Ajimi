---
title: "CoreSimulator への橋渡し（Objective-C）は、このリポジトリに取り込んで持つ"
status: Accepted
proposed: 2026-11-22
accepted: 2026-11-22
supersedes:
---

# CoreSimulator への橋渡し（Objective-C）は、このリポジトリに取り込んで持つ

## Decision（決定事項）

> **画面の取得（IOSurface）とタッチ・キーの注入（dtuhidd）に使う Objective-C の橋渡し `AXSimBridge` を、`Services/SimulatorAgent/Sources/SimBridge/` に取り込んで使う。**

## Context（経緯・背景情報）

画面の取得と入力の注入には、CoreSimulator の非公開フレームワークを実行時に読む層が要る。同じ層を、自作の `ax-simulator` がすでに持っている。`simctl` だけでは、画面は静止画（約 2〜3fps 相当）、入力は注入の手段が無い。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: `simctl io screenshot` と `idb` だけで作る | 公開のコマンドだけ。画面の更新の通知が無く、タッチは idb（Python）の導入が要る | 不採用 |
| 案2: `ax-simulator` を SwiftPM の依存にする | 重複しない | 不採用。橋渡しの層が公開された product ではない。相手のブランチが動いているあいだ、こちらが壊れる |
| 案3: 橋渡しの `.m` と `.h` をコピーして持つ | 重複する。こちらだけで build できる | 採用 |

## Consequences（結果）

- Xcode を上げて非公開 API が変わったら、`ax-simulator` と、ここの両方を直す。そろえるときは、`AXSimBridge.m` を差し替える。
- 画面の取得は、Simulator.app を出さなくても動く。タッチは dtuhidd 経由で届く（Xcode 27.1、iOS 27.3 で確認）。
- 非公開 API を使うので、App Store には出せない。自分の Mac で動かす前提。
- キーボードは、HID のキーボードのページ（0x07）で送る。英数字と記号は直接、日本語などは `simctl pbcopy` で貼る（日本語の入れ方は ADR 0009 で変えた）。

## References（参照）

- `ax-simulator` の `Docs/adr/0004`（非公開フレームワークを実行時に読む判断）
- 関連 ADR: 0004
