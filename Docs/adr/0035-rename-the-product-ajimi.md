---
title: "製品とリポジトリの名前を Ajimi に変える"
status: Accepted
proposed: 2027-01-01
accepted: 2027-01-01
supersedes: 0031
---

# 製品とリポジトリの名前を Ajimi に変える

## Decision（決定事項）

**製品の名前を Ajimi（味見）、GitHub のリポジトリを `akidon0000/ajimi` にする。画面、Mac アプリ、リンク（`ajimi://`）、GitHub App の既定の名前、Check Run（`Ajimi Preview`）、文書を新しい名前にそろえる。**

- 同じ名前の iOS 向けライブラリ [nakajijapan/Ajimi](https://github.com/nakajijapan/Ajimi) がある。用途が違い、活発に開発されている様子もないので、事前の断りは入れない。README には別のものだという説明を書かない（2027-01-01 に、書く決まりから変更）。
- 動いているものの作り直しになる名前は、ADR 0031 のとおり残す（公開 URL、トンネル、launchd、端末の名前、`@wis/`、`WIS_*`、`wis-preview`）。

## Context（経緯・背景情報）

Mac アプリが主な使い方になる見込みになった。Hidouzo は「URL を渡して、どうぞ」が由来で、手元の Mac で開く使い方には合いにくい。マージの前にチームで触って確かめることは、料理を出す前の味見と同じであり、ブラウザでも Mac でも意味が変わらない。「味見お願いします」と、普段の会話でもそのまま使える。

## Consideration（比較・検討内容）

| 案 | 判定 |
|----|------|
| 案1: 現状維持（Hidouzo） | 不採用。由来が Mac アプリに合いにくく、綴りも伝わりにくい |
| 案2: PullRun、PullSim、Pullover | 不採用。機能は伝わるが、名前に込めた意味が薄い |
| 案3: Temoto（手元）、Sawatte（さわって） | 不採用。Ajimi のほうが「出す前に確かめる」ことまで表せる |
| 案4: Makanai（まかない） | 不採用。チームで囲む意味は合うが、確かめる意味が薄い |
| 案5: Dokumi（毒味） | 不採用。クックパッドに、PR を自動で調べる同名の道具（cookpad/dokumi）がある |
| 案6: Ajimi | 採用。ADR 0031 では同名のライブラリを理由に外した。アプリに組み込むフィードバック用の部品で、用途が違う（スター 18、README は Swift 3 の頃のもの。2027-01-01） |

## Consequences（結果）

- 受付と Mac アプリは同時に新しくする。古い Mac アプリは `ajimi://` を開けない。Mac アプリはバンドル ID も変わるので、別のアプリとして入り、初めてのサーバーの確認がもう一度出る。
- PR プレビューは Webhook のリポジトリ名を照合するので、リポジトリの名前と `PR_REPO` を同時に変える。
- 作者から申し出があったら、名前を見直す。
- 商標は未確認。公開する前に確かめる。

## References（参照）

- 関連 ADR: [0031](0031-name-the-product-hidouzo.md)、[0032](0032-open-pr-builds-on-the-local-simulator.md)
