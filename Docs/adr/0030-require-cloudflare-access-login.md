---
title: "公開した画面の前に Cloudflare Access のログインを置き、受付でもトークンを確かめる"
status: Accepted
proposed: 2026-12-31
accepted: 2026-12-31
supersedes:
---

# 公開した画面の前に Cloudflare Access のログインを置き、受付でもトークンを確かめる

## Decision（決定事項）

**名前付きトンネル（ADR 0012）の前に Cloudflare Access を置き、許可した人だけがログインして開けるようにする。`ACCESS_TEAM_DOMAIN` と `ACCESS_AUD` を渡すと、受付も Access のトークン（JWT）の署名、宛先、発行元、期限を確かめ、合わない要求を 403 で断る。**

ログインを求めないのは次の 3 つだけにし、それぞれの鍵で守る。

| 入口 | 相手 | 守るもの |
|---|---|---|
| `POST /api/github/webhook` | GitHub | Webhook の署名（ADR 0029） |
| `/hosts/connect` | 端末を載せる Mac（`make join`） | Mac ごとの鍵（ADR 0025） |
| `/api/health` | 監視 | 秘密を返さない |

- 管理の API は、ログインに加えて、今までどおり管理トークンも要る。
- 管理者の一覧に、使っている人のメールアドレスを出す。参加者への返事には入れない。
- 設定が片方だけのときは起動を止める。両方無いときは、今までどおりログインなしで動く。

## Context（経緯・背景情報）

PR のアプリを、PdM、デザイナー、営業にもリンクで渡せるようにしたい（2026-12-30）。Tailscale は、見る人の端末にも入れてもらう必要がある。ログインなしで公開すると、URL を知った人は誰でも、公開前のアプリを開き、Mac の端末を使える。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: 現状維持（推測できない URL だけ） | 手間は無いが、`/pr/<番号>` は推測できる | 不採用 |
| 案2: Tailscale | 安全だが、見る人にアプリを入れてもらう必要がある | 不採用（自分の端末で試すときは使える） |
| 案3: 自前のログイン | 利用者、パスワード、招待を自分で管理することになる | 不採用 |
| 案4: Access だけに任せる | 受付は確かめない。Access の設定を誤ると、気づかないまま誰でも入れる | 不採用 |
| 案5: Access と、受付での確認 | 設定を誤っても、受付が断る | 採用 |

## Consequences（結果）

- 見る人は、ブラウザだけでログインして開ける。
- 有効にすると、`http://localhost` からも開けない。この Mac からも公開 URL で開く。トンネルからの要求もこの Mac の中から届き、接続元では見分けられないため。
- ログインの期限が切れても、すでにつながっている画面はセッションが終わるまで見える。
- クイックトンネル（ADR 0010）には Access を付けられない。Cloudflare に載せたドメインが要る。

## References（参照）

- 関連 ADR: 0007、0010、0012、0025、0029
- [Validate JWTs（Cloudflare）](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/authorization-cookie/validating-json/)
