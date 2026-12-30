---
title: "常時動かすのは、自宅の Mac mini の 1 台に絞る"
status: Superseded
proposed: 2026-11-23
accepted: 2026-11-23
supersedes:
---

# 常時動かすのは、自宅の Mac mini の 1 台に絞る

## Decision（決定事項）

> 参加 URL を常時開けておく Mac は、自宅の Mac mini の 1 台だけにする。Session Manager、sim-agent、トンネルは、この 1 台の中で動かす。同時に使う端末は 1 台にする（`MAX_SESSIONS` の既定を 1 にする。ADR 0018）。

## Context（経緯・背景情報）

- 今の作りは、1 台の Mac の中で Session Manager と sim-agent が動く前提になっている（ADR 0004）。
- 複数の Mac に分けると、参加者をどの Mac に振るか、待機列をどこで持つかを決める必要がある。その作りは、まだ無い。
- 固定 URL のトンネルも、1 台に 1 本で済む（ADR 0013）。
- 1 台の Mac でも、2 台のシミュレーターは動かせる（ADR 0011）。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: 複数の Mac で分担する | 台ごとに参加者を振り分ける | 不採用。振り分けと待機列の作り直しが要る |
| 案2: 自宅の Mac mini の 1 台に絞る | 今の作りのまま。費用は増えない | 採用 |
| 案3: 借りた Mac を常時の 1 台にする | 停電や回線の心配が減る。費用がかかる | 不採用（今は）。必要になったら、同じ手順で移す |

## Consequences（結果）

- 追加の費用はかからない。コードの変更も要らない。
- 自宅の停電、回線、Mac mini の再起動が、そのまま止まる原因になる。起動時の自動化（LaunchAgent）と、停電後の自動起動（Docs/Setup.md）で補う。
- 借りた Mac に移す場合は、Docs/Setup.md の手順で、同じように立ち上げる。その移行は、そのときに決める。

## References（参照）

- 関連 ADR: 0004（Agent と Session Manager の分離）、0011（1 台 1 人）、0013（固定 URL のトンネル）
- 置き換え先: [0024](0024-balance-by-load-across-macs.md)
