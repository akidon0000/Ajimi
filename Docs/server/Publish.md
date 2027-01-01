# サーバーを外に公開する

- 読み手: [Setup.md](Setup.md) で動かしたサーバーを、ほかの人に使ってもらう人
- 目的: URL の固定、ログイン、PR との連携、映像の中継を設定する手順を示す。要るものだけを、上から順に行う

## URL を固定する

クイックトンネルの URL は起動のたびに変わる。固定するには、Cloudflare の名前付きトンネルを使う（[ADR 0012](../adr/server/0012-fix-the-url-with-a-named-cloudflare-tunnel.md)）。Cloudflare のアカウントと、Cloudflare に載せたドメインが要る。

1. Cloudflare の Zero Trust > Networks > Tunnels で、トンネルを作る（Cloudflared を選ぶ）。表示されるトークンを控える。
2. トンネルは Mac ごとに 1 本にする（ADR 0012）。「Public Hostname」を足す。ホスト名は `ios.example.com` のように決め、転送先は `HTTP` の `127.0.0.1:8787`。
3. 次のように動かす。トークンは秘密なので、リポジトリに入れない。

   ```bash
   TUNNEL_TOKEN=<トークン> PUBLIC_URL=https://ios.example.com make tunnel
   ```

   `PORT` を変えているときは、ステップ 2 の転送先も同じポートにする。

## ログインした人だけに見せる（Cloudflare Access）

PdM やデザイナーに、アプリを入れてもらわずに安全に見せるための設定（[ADR 0030](../adr/server/0030-require-cloudflare-access-login.md)）。先に「URL を固定する」を済ませる。操作は Cloudflare の Zero Trust で行う。

1. Integrations > Identity providers に One-time PIN が無ければ足す。見る人が Cloudflare のアカウントを持っていなくても、メールに届く番号でログインできる。
2. Access controls > Applications > Create new application で Self-hosted and private を選び、Add public hostname でトンネルと同じホスト名（`ios.example.com`）を入れる。パスは空にする。ポリシーは Allow にし、見せる人のメールアドレスか、会社のドメイン（`@example.com`）を入れる。
3. ログインできない相手のために、アプリの Edit > Destinations > Public path overrides > Manage public paths で、次のパスを足す。Apply のあと、アプリの Save まで押さないと反映されない。どちらも受付が別の鍵で確かめる。
   - `/api/github/webhook`: GitHub からの通知
   - `/api/mac/app`: Mac アプリがビルド済みのアプリを受け取る（1 回限りの鍵で確かめる。[ADR 0032](../adr/app/0032-open-pr-builds-on-the-local-simulator.md)）
   - `/hosts/connect`: `make join` でつなぐ別の Mac（使わないなら要らない）
4. チーム名と AUD タグを調べ、次のように起動する。どちらも秘密の値ではなく、ログインせずに `curl -sI https://ios.example.com` を実行すると、`location` のホスト名（チーム名）と `kid`（AUD タグ）に出る。

   ```bash
   ACCESS_TEAM_DOMAIN=<チーム名>.cloudflareaccess.com ACCESS_AUD=<AUD タグ> \
     TUNNEL=1 TUNNEL_TOKEN=<トークン> PUBLIC_URL=https://ios.example.com PR_REPO=owner/name make previews
   ```

5. 確かめる。許可していないメールアドレスでは入れず、許可したメールアドレスでは `/prs` が開くこと。

有効にすると、この Mac の `http://localhost` からも開けなくなる。管理画面も公開 URL で開く。「Cloudflare Access でのログインが要る」と出るときは、AUD タグとチーム名が合っているかを見る。

## PR ごとの自動プレビューと GitHub App をつなぐ

リポジトリの開いている PR のアプリを `/pr/<番号>` から試せるようにするには、`PR_REPO` を付けて起動し、管理画面から自前の GitHub App を作成する（[ADR 0028](../adr/server/0028-pr-previews.md)、[ADR 0029](../adr/server/0029-integrate-pr-previews-with-github-app.md)）。アプリは GitHub Actions がビルドするので、先に [Tools/ajimi-workflow.yml](../../Tools/ajimi-workflow.yml) を対象のリポジトリの `.github/workflows/ajimi.yml` に置く（[ADR 0039](../adr/server/0039-build-previews-once-on-github-actions.md)）。

1. 固定 URL（名前付きトンネルなど）で `make previews` を起動する。

   ```bash
   TUNNEL=1 TUNNEL_TOKEN=<トークン> PUBLIC_URL=https://ios.example.com \
     PR_REPO=owner/name make previews
   ```

2. 起動時に表示される管理画面（`https://ios.example.com/#admin=<管理トークン>`）をブラウザで開く。
3. 「GitHub App（PR プレビュー連携）」の欄で（Organization 配下に作るときだけ Organization 名を入れ）**「GitHub App を自動作成する」** を押す。
4. GitHub の確認画面で App を作成すると、秘密鍵と Webhook Secret がこの Mac（`Services/SessionManager/.data/github-app.json`、権限 `0600`）に自動保存される。続けて表示される **「リポジトリにインストールする」** から対象リポジトリを許可する。

以後は個人の `gh` ログイン無しで、PR の作成・push・クローズが Webhook（`/api/github/webhook`）で即座に反映され、PR 画面の Check Run（`Ajimi Preview`）と Bot コメントが自動更新される。ビルドは 30 秒ごとに確かめる。

2027-01-01 より前に作った GitHub App には、Actions を読む権限が無い。GitHub の Settings > Developer settings > GitHub Apps で App を開き、Permissions & events > Repository permissions > Actions を Read-only にして保存し、届く確認を承認する。それまでは、この Mac の `gh`（`gh auth login` 済み）で読む。

PR の Bot コメントの「Mac アプリで味見」を押すと、同じアプリが Mac の Ajimi で開く（[ADR 0032](../adr/app/0032-open-pr-builds-on-the-local-simulator.md)）。初めてのサーバーでは、アドレスが自分のチームのものかを見て「許可して開く」を押す。

見る人にログインを求めるには、上の「ログインした人だけに見せる」の設定をする。

## WebRTC の中継（TURN）を使う

映像は WebRTC で送り、つながらないときは JPEG に戻る（[ADR 0020](../adr/server/0020-send-video-over-webrtc.md)）。会社の回線など、直接つながらない相手にも WebRTC で届けるには、Cloudflare の TURN を使う。無くても、STUN だけで動く。

1. Cloudflare のダッシュボードの Realtime > TURN Server で、キーを作る。Key ID と API Token を控える。
2. トンネルのトークンと同じ場所（`hq/secrets/web-ios-simulator/`）に、`turn-key-id` と `turn-api-token` を権限 600 で保存する。リポジトリにもチャットにも書かない。
3. `Tools/run-tunnel.sh` から起動すると、2 つのファイルがあれば環境変数 `CLOUDFLARE_TURN_KEY_ID` と `CLOUDFLARE_TURN_API_TOKEN` として渡る。手で動かすときは、同じ環境変数を渡す。

資格情報は、閲覧者が WebRTC を始めるたびに Session Manager が短命のものを発行する。発行できなかったときは、STUN だけで続ける。
