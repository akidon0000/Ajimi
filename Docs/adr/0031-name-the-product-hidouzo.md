---
title: "製品とリポジトリの名前を Hidouzo にする"
status: Superseded
proposed: 2026-12-31
accepted: 2026-12-31
supersedes:
---

# 製品とリポジトリの名前を Hidouzo にする

## Decision（決定事項）

**製品の名前を Hidouzo（Hi、どうぞ）、GitHub のリポジトリを `akidon0000/hidouzo` にする。画面、GitHub App の既定の名前、Check Run（`Hidouzo Preview`）、文書を新しい名前にそろえる。**

次のものは、変えると動いているものを作り直すことになるので、`web-ios-simulator` や `wis` のまま残す。

- 公開 URL、Cloudflare のトンネル、launchd の名前、ログと秘密情報の置き場所
- Simulator の専用端末の名前（`WebIOSSim …`）と、端末のロックの置き場所
- パッケージの接頭辞 `@wis/`、環境変数 `WIS_*`、Bot コメントの目印 `wis-preview`

## Context（経緯・背景情報）

ほかの iOS 開発チームも使える OSS として公開し、KWDC27 でも話すため、覚えてもらえる名前が要る。GitHub App の名前は PR のコメントに出るので、App を作る前に決めた。相手に準備を求めず、URL を渡すだけで触ってもらえることを、手渡すときの言葉で表す。

## Consideration（比較・検討内容）

| 案 | 判定 |
|----|------|
| 案1: 現状維持（web-ios-simulator） | 不採用。Apple の公式の道具に見えるおそれがあり、覚えにくい |
| 案2: PullTap、PullDozo | 不採用。機能は伝わるが、由来の言葉が弱くなる |
| 案3: Ajimi（味見） | 不採用。同じ由来の iOS 向けの道具（nakajijapan/Ajimi）がある |
| 案4: Dozo | 不採用。同名の研究プロジェクトがある |
| 案5: Haidozo | 不採用。同名の Web アプリがあり、GitHub のアカウント名も使われている |
| 案6: Hidozo | 不採用。ロサンゼルスに同名のすし店があり、GitHub のアカウント名も使われている |
| 案7: Hidouzo | 採用。npm、Homebrew、GitHub のアカウント名、ドメイン（.com、.app、.dev）で見つからなかった（2026-12-31） |

## Consequences（影響・結果）

- 古いリポジトリの URL は GitHub が転送する。`akidon0000/web-ios-simulator` や、途中で一度使った `akidon0000/haidozo` を新しく作ると転送が切れるので、作らない。
- 商標は未確認。公開する前に確かめる。

## References（参考）

- [ADR 0035](0035-rename-the-product-ajimi.md): この決定を置き換えた
- [ADR 0029](0029-integrate-pr-previews-with-github-app.md): Check Run と Bot コメント
