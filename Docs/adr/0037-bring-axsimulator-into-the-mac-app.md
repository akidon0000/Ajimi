---
title: "AXSimulator をこのリポジトリに取り込み、Mac アプリを単体で同じように使えるようにする"
status: Accepted
proposed: 2027-01-01
accepted: 2027-01-01
supersedes:
---

# AXSimulator をこのリポジトリに取り込み、Mac アプリを単体で同じように使えるようにする

## Decision（決定事項）

**`akidon0000/ax-simulator`（92f8d4b）の画面、`AXSimBridge`、`AXSimCore`、`axsim-mcp`、テストを `Apps/Mac` に写し、Ajimi.app だけで AXSimulator と同じことをできるようにする。見た目も AXSimulator と同じにする。**

- PR を開く流れと小皿は残し、最近の PR は左のサイドバーの下に置く。
- PR のアプリは、チェックを入れて開いている端末すべてに入れる。あとからチェックした端末にも入れる。窓が無いときは 1 台を選ぶ。
- MCP サーバーは `Ajimi.app/Contents/MacOS/axsim-mcp`。
- 通知名とキャッシュの場所は Ajimi の ID にして、AXSimulator.app と混ざらないようにする。

## Context（経緯・背景情報）

Ajimi は単体で AXSimulator と同じ使い方ができる想定だった。これまでは `AXSimCore` を取り込んだだけで、読み上げ順、監査、設定、保存データ、MCP が無かった（2027-01-01）。

## Consideration（比較・検討内容）

| 案 | 判定 |
|----|------|
| 案1: 現状維持（`AXSimCore` だけを参照） | 不採用。単体では足りない |
| 案2: ax-simulator の画面をライブラリにして参照する | 不採用。このリポジトリの中で持ちたい。非公開の依存も残る |
| 案3: このリポジトリに写す | 採用 |

## Consequences（影響・結果）

- Mac アプリのビルドに、非公開のリポジトリが要らなくなる。
- アプリと MCP は、xcode-select の先が壊れていても、/Applications の一番新しい使える Xcode を選ぶ。指の操作は引き続き Xcode 27 が要る。
- AXSimulator の直しは自動では届かない。
- ADR 0033 の「画面の部品は持ってこない」と、ADR 0036 の窓の構成（PR の一覧と端末だけ）は、この決定で置き換える。小皿の決定は残る。
- iPhone Duo の開閉は、Device Hub のスライダーと同じ形（非公開）で角度を送る。途中の姿は Ajimi が立体で描く。厚みは Xcode が持つ立体モデルの実測（片側 約 5.2 mm）に合わせる。
- コードが参照する AXSimulator の ADR 番号は、ax-simulator のリポジトリのもの。

## References（参考）

- [ADR 0033](0033-show-the-simulator-inside-the-mac-app.md)、[ADR 0036](0036-show-a-filling-dish-while-opening.md)
