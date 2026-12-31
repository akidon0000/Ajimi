---
title: "Mac アプリの窓の中に、AXSimulator の部品で Simulator の画面を出す"
status: Accepted
proposed: 2026-12-31
accepted: 2026-12-31
supersedes:
---

# Mac アプリの窓の中に、AXSimulator の部品で Simulator の画面を出す

## Decision（決定事項）

**Mac アプリは、PR のアプリを Device Hub ではなく自分の窓の中に出す。画面、指、キー、ホームボタンのやり取りには、`akidon0000/ax-simulator` の `AXSimCore` を SwiftPM で取り込んで使う。**

- 画面を出せないときは、これまでどおり Device Hub（無ければ Simulator.app）を開く（[ADR 0032](0032-open-pr-builds-on-the-local-simulator.md)）。出せているときも、メニューからそちらを開ける。
- `AXSimCore` は Apple の非公開の仕組みを使うので、動きを確かめたコミットに固定する。
- 表示の部品（`DeviceScreen`、`DeviceView`）は Hidouzo に置く。AXSimulator の画面は VoiceOver の操作と結び付いているので、持ってこない。
- Mac のキーは、いつも端末へ送る。
- 読み上げ順と監査の表示は、このあとの別の変更で足す。

## Context（経緯・背景情報）

Device Hub では、どの PR を見ているかが窓から分からず、画面の上に何かを重ねることもできない。Hidouzo と AXSimulator は、最終的につなげたい（2026-12-31）。AXSimulator の [ADR 0009](https://github.com/akidon0000/ax-simulator/blob/92f8d4be4bed816aa8e5aad9c4d472903a6da8d5/Docs/adr/0009-keep-web-streaming-out-of-scope.md) も、画面の取り方を共有する道を残している。

## Consideration（比較・検討内容）

| 案 | 判定 |
|----|------|
| 案1: 現状維持（Device Hub を開く） | 不採用。窓が分かれ、読み上げ順などを重ねられない |
| 案2: `AXSimCore` を取り込む | 採用。1 つのアプリで済み、直した内容を両方で使える |
| 案3: AXSimulator を別のアプリとして開く | 不採用。使う人がアプリを 2 つ入れることになる |
| 案4: サーバー側の sim-agent と同じく、橋渡しの部品だけを写して使う（[ADR 0006](0006-vendor-the-simulator-bridge.md)） | 不採用。非公開のリポジトリに頼らずに済むが、このあと足したい読み上げ順と監査は `AXSimCore` にあり、写す量が増え続ける |

## Consequences（影響・結果）

- `ax-simulator` は非公開なので、読める人しか Mac アプリをビルドできない。Hidouzo を公開する前に、`ax-simulator` を公開するか、共有する部分を公開のリポジトリに分ける。
- ADR 0006 はサーバー側の決定として残る。当時は `AXSimCore` が公開された product ではなかった。Xcode が変わったときは、`ax-simulator` と、サーバー側の写しの 2 か所を直す。
- 対応する macOS は、14 以上から 15 以上に上がる。
- 指とキーは Xcode 27 の仕組み（dtuhidd）で送る。使えない Xcode では画面だけが出て、Device Hub か Simulator.app で開くよう案内する。
- 端末を横向きにしたときの表示は確かめていない。

## References（参考）

- [ADR 0032](0032-open-pr-builds-on-the-local-simulator.md)
- AXSimulator の [ADR 0004](https://github.com/akidon0000/ax-simulator/blob/92f8d4be4bed816aa8e5aad9c4d472903a6da8d5/Docs/adr/0004-read-simulator-through-private-frameworks.md)（画面の取り方）と [ADR 0013](https://github.com/akidon0000/ax-simulator/blob/92f8d4be4bed816aa8e5aad9c4d472903a6da8d5/Docs/adr/0013-send-touch-through-dtuhidd.md)（指の送り方）
