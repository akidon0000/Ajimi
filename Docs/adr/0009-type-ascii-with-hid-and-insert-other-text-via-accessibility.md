---
title: "英数字は英語キーボードの HID で打ち、日本語はブラウザで確定させてアクセシビリティで書き足す"
status: Accepted
proposed: 2026-11-22
accepted: 2026-11-22
supersedes:
---

# 英数字は英語キーボードの HID で打ち、日本語はブラウザで確定させてアクセシビリティで書き足す

## Decision（決定事項）

> **端末のキーボードは英語（QWERTY）だけにする。英数字と記号は HID のキーで打つ。日本語など HID のキーに無い文字は、参加者のブラウザの IME で確定させてから送り、Agent がアクセシビリティで編集中の欄の値に書き足す。**

- キーボードの設定は、端末を起動する前に `.GlobalPreferences.plist` の `AppleKeyboards` に書く。起動中なら一度止めてから書く。
- 書き足す先は、アクセシビリティのツリーの `focusedElementID` が指す要素。値の末尾に足し、カーソルの位置は見ない。

## Context（経緯・背景情報）

端末は Mac の言語を引き継ぎ、日本語かなキーボードで起動していた。この状態で HID のキーを送ると、英字が変換待ちに入り、スペースは変換キーとして食われる（「wifi Test」が「wifiTest」になった）。

日本語は HID のキーで直接は打てない。最初はペーストボード（`simctl pbcopy` と Cmd+V）で貼っていたが、2 つの理由で入らなかった。

1. Session Manager から起動した Agent には `LANG` が無く、`simctl pbcopy` が日本語を読めずに失敗していた。
2. `LANG` を直しても、iOS が「ほかのアプリからのペースト」の許可を求めて止まる。Spotlight と Safari の両方で、貼り付けは起きなかった（ログに `not expected to prompt for paste authorization`）。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: すべてペーストで入れる | IME を通らない | 不採用。iOS のペースト許可で止まる。パスワード欄はペーストを受け付けないことがある |
| 案2: 日本語キーボードのまま、ローマ字を HID で打つ | 変換は端末で行う | 不採用。漢字の変換候補を選べない。参加者が打った結果と変わる |
| 案3: 英語キーボードにして、日本語はアクセシビリティで書き足す | 参加者は自分の端末の IME で変換する。英数字はキー入力なのでパスワード欄にも入る | 採用 |

## Consequences（結果）

- Safari のアドレス欄に「wifi Test 日本語です!」が入ることを、トンネル越しに確かめた。スペースも残る。
- 端末を初期化（`simctl erase`）したあとの初回起動でも、英語キーボードの設定は残った。初回起動はデータの移行で約 30 秒延びる。
- 日本語はカーソルの位置ではなく、欄の末尾に入る。文の途中に日本語を差し込む操作はできない。
- Spotlight（システムの画面）では、日本語の書き足しが効かなかった。アプリの中の入力欄が対象。
- 端末の表示言語（`AppleLanguages`）は日本語のまま。キーボードだけを変える。

## References（参照）

- 実装: `Services/SimulatorAgent/Sources/sim-agent/InputInjector.swift`、`DeviceCatalog.swift` の `useEnglishKeyboard`
- ブラウザ側: `Apps/Web/src/components/KeyboardCatcher.tsx`
- 関連 ADR: 0006、0008
