---
title: "Mac アプリは、PR のアプリを GitHub から直接受け取る"
status: Accepted
proposed: 2027-01-01
accepted: 2027-01-01
supersedes:
---

# Mac アプリは、PR のアプリを GitHub から直接受け取る

## Decision（決定事項）

**GitHub Actions が PR ごとに Simulator 用の `.app` をビルドし、成果物（`ajimi-app`）として GitHub に置く。Mac アプリは、登録したリポジトリの開いている PR を一覧に出し、選ばれたものを GitHub の API で受け取る。サーバーと Cloudflare は通らない。**

- 使う人は、`Tools/ajimi-workflow.yml` を自分のリポジトリに置き、Ajimi にリポジトリの名前を足すだけでよい。
- ログインは、この Mac の `gh` コマンドのものを使う。無ければ、利用者が作ったトークンをキーチェーンに保存する。
- サイドバーに出すのは、GitHub でいま開いている PR だけにする。マージされるか閉じられると消える。開いた履歴は残さない。
- PR とビルドは、リポジトリの ID とブランチの組で結び付ける。フォークからの PR は、開く前に毎回確かめる。
- ブラウザで試す仕組み（ADR 0028）と、そこから `ajimi://` で開くリンク（ADR 0032）は残す。

## Context（経緯・背景情報）

ビルド済みのアプリは、作者の Mac で動くサーバーの中にしか無かった。そのため、Mac で開くだけでも Cloudflare Tunnel とサーバーが要り、作者以外は使えなかった。ほかの人に配って使ってもらうことが目標である（2027-01-01）。

左下の「最近の PR」は、開いた履歴だった。マージしても消えず、まだ開いている PR と誤解させる。

## Consideration（比較・検討内容）

| 案 | 判定 |
|----|------|
| 案1: 現状維持（自分のサーバーから渡す） | 不採用。使う人ごとに、常に動く Mac とトンネルが要る |
| 案2: Actions の成果物に置く | 採用。追加の設定も鍵も要らず、期限が来れば消える |
| 案3: Releases に置く | 不採用。公開のリポジトリならログインなしで受け取れるが、PR のたびに Release とタグが増え、掃除も要る |
| 案4: `.app` をリポジトリに入れる | 不採用。履歴が太り続ける |

## Consequences（影響・結果）

- 公開のリポジトリでも、成果物の受け取りには GitHub のログインが要る。
- 非公開のリポジトリでは、macOS の実行時間が Actions の無料枠を 10 倍の速さで使う。
- 成果物は 14 日で消える。そのあとは、GitHub でビルドし直す。
- PR のコメントから 1 回で開くことは、この経路ではできない。GitHub のコメントには `ajimi://` のリンクを置けないため。

## References（参考）

- [ADR 0028](../server/0028-pr-previews.md)、[ADR 0032](0032-open-pr-builds-on-the-local-simulator.md)
- [ADR 0036](0036-show-a-filling-dish-while-opening.md)
