# 新しい Mac に構築する

- 読み手: 自宅の Mac mini などに、このリポジトリを入れて動かす人とエージェント
- 目的: 何も入っていない Mac から、外のネットワークで開けるデモ URL が出るまでを示す

## エージェントに頼むとき

Mac 上の Claude Code のセッションで、次の 1 文を送る。

```text
akidon0000/ajimi を ghq get して、Docs/Setup.md の手順で構築し、make tunnel でデモ URL を出して
```

エージェントは下の「流れ」を上から実行する。パスワードが要る操作（下の「人がやること」）に当たったら、そこで止まって頼んでくる。

## 流れ

```mermaid
flowchart TD
  A["clone<br/>ghq get akidon0000/ajimi"] --> B["make bootstrap"]
  B --> C{"足りないものは？"}
  C -- "Xcode / Homebrew が無い<br/>ライセンス未同意" --> H["人がやること（パスワードが要る）"]
  H --> B
  C -- "iOS ランタイム、cloudflared、Node、pnpm" --> B2["スクリプトが自分で入れる"]
  B2 --> D["make tunnel"]
  C -- "そろっている" --> D
  D --> E["デモ URL を外の端末で開く"]
```

1. リポジトリを取る。非公開なので、`gh auth status` で GitHub にログインしていることを先に確かめる。

   ```bash
   ghq get akidon0000/ajimi   # ghq が無ければ: gh repo clone akidon0000/ajimi
   cd ~/ghq/github.com/akidon0000/ajimi
   ```

2. 構築する。何度流してもよい。

   ```bash
   make bootstrap
   ```

   | 確かめるもの | 無いとき |
   |---|---|
   | Xcode と `xcode-select` の向き | 止まる。人が入れる |
   | iOS のランタイム | `xcodebuild -downloadPlatform iOS` で入れる（数 GB） |
   | Homebrew | 止まる。人が入れる |
   | cloudflared | `brew install` で入れる |
   | Node 24、pnpm 10 | mise があれば mise で、無ければ Homebrew の `node@24` と npm で入れる |
   | 依存とビルド | `pnpm install`、sim-agent（Swift）、Web クライアントをビルドし、型検査を流す |

3. 動かす。

   ```bash
   make tunnel
   ```

   1〜2 分で次が出る。

   ```text
   管理画面: https://〇〇.trycloudflare.com/#admin=<管理トークン>
   === 参加 URL（開いた人に端末を 1 台ずつ割り当てる。同時に 1 台まで）===
   https://〇〇.trycloudflare.com/
   ```

   参加 URL を開いた人ごとに、iPhone 17 Pro の専用端末（`WebIOSSim iPhone 17 Pro #1`、`#2` …）が 1 台ずつ付く（[ADR 0011](adr/0011-assign-one-iphone-17-pro-per-session.md)）。同時の数は `MAX_SESSIONS`（既定 1）で変える。初めて使う端末は作って初回起動するので、数分かかる。

4. 確かめる。参加 URL を、スマホなど別のネットワークの端末で開き、タップと文字入力が通ることを見る。画面の「貼り付け」で、PC のクリップボードの文字を端末へ送れる（`Cmd+V` でも入る）。この Mac から開くと、DNS が追いつくまで数分開けないことがある（[ADR 0010](adr/0010-publish-with-cloudflare-quick-tunnel.md)）。

## URL を固定する

クイックトンネルの URL は起動のたびに変わる。固定するには、Cloudflare の名前付きトンネルを使う（[ADR 0012](adr/0012-fix-the-url-with-a-named-cloudflare-tunnel.md)）。Cloudflare のアカウントと、Cloudflare に載せたドメインが要る。

1. Cloudflare の Zero Trust > Networks > Tunnels で、トンネルを作る（Cloudflared を選ぶ）。表示されるトークンを控える。
2. 「Public Hostname」を足す。ホスト名は `ios.example.com` のように決め、転送先は `HTTP` の `127.0.0.1:8787`。
3. 次のように動かす。トークンは秘密なので、リポジトリに入れない。

   ```bash
   TUNNEL_TOKEN=<トークン> PUBLIC_URL=https://ios.example.com make tunnel
   ```

   `PORT` を変えているときは、ステップ 2 の転送先も同じポートにする。

## PR ごとの自動プレビューと GitHub App をつなぐ

リポジトリの開いている PR のアプリを `/pr/<番号>` から試せるようにするには、`PR_REPO` を付けて起動し、管理画面から自前の GitHub App を作成する（[ADR 0028](adr/0028-pr-previews.md)、[ADR 0029](adr/0029-integrate-pr-previews-with-github-app.md)）。アプリは GitHub Actions がビルドするので、先に [Tools/ajimi-workflow.yml](../Tools/ajimi-workflow.yml) を対象のリポジトリの `.github/workflows/ajimi.yml` に置く（[ADR 0039](adr/0039-build-previews-once-on-github-actions.md)）。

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

見る人にログインを求めるには、次の節の設定をする。

## 手元の Simulator で開く（Mac アプリ）

PR のアプリを、ブラウザではなく自分の Mac の Simulator で動かす（[ADR 0032](adr/0032-open-pr-builds-on-the-local-simulator.md)）。macOS 15 以降の Apple Silicon の Mac と、Xcode 27 が要る。

1. 使う Mac でこのリポジトリを取り、`make mac` を実行する。できた `Apps/Mac/.build/Ajimi.app` を「アプリケーション」に移し、一度開く。
2. 試したいアプリのリポジトリに、[Tools/ajimi-workflow.yml](../Tools/ajimi-workflow.yml) を `.github/workflows/ajimi.yml` として置く。プロジェクトがルートに無いときは、`PROJECT_DIR` を直す。サーバーも Cloudflare も要らない（[ADR 0038](adr/0038-hand-over-pr-builds-through-github.md)）。
3. Ajimi の左下の「開いている PR」の + で、リポジトリを足す。`gh auth login` が済んでいれば、ログインは要らない。無ければ、設定（⌘,）の「PR」でトークンを入れる。
4. 一覧の PR を押すと、左でチェックした端末すべてに、そのアプリが入って開く。

ブラウザ用のサーバーを動かしているときは、PR の Bot コメントの「Mac アプリで味見」からも開ける。初めてのサーバーでは、アドレスが自分のチームのものかを見て「許可して開く」を押す。

アプリは Ajimi の窓の中で動く（[ADR 0033](adr/0033-show-the-simulator-inside-the-mac-app.md)）。クリックがタップ、ドラッグがスワイプになり、Mac のキーボードで打てる。

準備の間は、画面の上に小皿が出る。中身が満ちるとアプリが開く（[ADR 0036](adr/0036-show-a-filling-dish-while-opening.md)）。端末は、左の一覧で選ぶ。スクリーンショットと録画はデスクトップに保存する。

PR を開かなくても、起動中の Simulator の読み上げ順、監査、設定、保存データを扱える（[ADR 0037](adr/0037-bring-axsimulator-into-the-mac-app.md)）。MCP サーバーは次で登録する。

```bash
claude mcp add axsimulator -- /Applications/Ajimi.app/Contents/MacOS/axsim-mcp
```

## ログインした人だけに見せる（Cloudflare Access）

PdM やデザイナーに、アプリを入れてもらわずに安全に見せるための設定（[ADR 0030](adr/0030-require-cloudflare-access-login.md)）。先に「URL を固定する」を済ませる。操作は Cloudflare の Zero Trust で行う。

1. Integrations > Identity providers に One-time PIN が無ければ足す。見る人が Cloudflare のアカウントを持っていなくても、メールに届く番号でログインできる。
2. Access controls > Applications > Create new application で Self-hosted and private を選び、Add public hostname でトンネルと同じホスト名（`ios.example.com`）を入れる。パスは空にする。ポリシーは Allow にし、見せる人のメールアドレスか、会社のドメイン（`@example.com`）を入れる。
3. ログインできない相手のために、アプリの Edit > Destinations > Public path overrides > Manage public paths で、次のパスを足す。Apply のあと、アプリの Save まで押さないと反映されない。どちらも受付が別の鍵で確かめる。
   - `/api/github/webhook`: GitHub からの通知
   - `/api/mac/app`: Mac アプリがビルド済みのアプリを受け取る（1 回限りの鍵で確かめる。[ADR 0032](adr/0032-open-pr-builds-on-the-local-simulator.md)）
   - `/hosts/connect`: `make join` でつなぐ別の Mac（使わないなら要らない）
4. チーム名と AUD タグを調べ、次のように起動する。どちらも秘密の値ではなく、ログインせずに `curl -sI https://ios.example.com` を実行すると、`location` のホスト名（チーム名）と `kid`（AUD タグ）に出る。

   ```bash
   ACCESS_TEAM_DOMAIN=<チーム名>.cloudflareaccess.com ACCESS_AUD=<AUD タグ> \
     TUNNEL=1 TUNNEL_TOKEN=<トークン> PUBLIC_URL=https://ios.example.com PR_REPO=owner/name make previews
   ```

5. 確かめる。許可していないメールアドレスでは入れず、許可したメールアドレスでは `/prs` が開くこと。

有効にすると、この Mac の `http://localhost` からも開けなくなる。管理画面も公開 URL で開く。「Cloudflare Access でのログインが要る」と出るときは、AUD タグとチーム名が合っているかを見る。

## WebRTC の中継（TURN）を使う

映像は WebRTC で送り、つながらないときは JPEG に戻る（[ADR 0020](adr/0020-send-video-over-webrtc.md)）。会社の回線など、直接つながらない相手にも WebRTC で届けるには、Cloudflare の TURN を使う。無くても、STUN だけで動く。

1. Cloudflare のダッシュボードの Realtime > TURN Server で、キーを作る。Key ID と API Token を控える。
2. トンネルのトークンと同じ場所（`hq/secrets/web-ios-simulator/`）に、`turn-key-id` と `turn-api-token` を権限 600 で保存する。リポジトリにもチャットにも書かない。
3. `Tools/run-tunnel.sh` から起動すると、2 つのファイルがあれば環境変数 `CLOUDFLARE_TURN_KEY_ID` と `CLOUDFLARE_TURN_API_TOKEN` として渡る。手で動かすときは、同じ環境変数を渡す。

資格情報は、閲覧者が WebRTC を始めるたびに Session Manager が短命のものを発行する。発行できなかったときは、STUN だけで続ける。

## 人がやること（パスワードが要る）

エージェントはこれらを行わない。必要になったら頼む。

| やること | 方法 | なぜ |
|---|---|---|
| Xcode を入れる | App Store。一度起動し、追加コンポーネントを入れる | 本体 |
| ライセンスに同意する | `sudo xcodebuild -license accept` | simctl が動かない |
| Homebrew を入れる | https://brew.sh の 1 行 | cloudflared と Node を入れる |
| 自動ログイン | システム設定 > ユーザとグループ > 自動ログイン | Simulator はログイン中のユーザーでしか動かない。再起動のあと手で戻さずに済む |
| 停電のあとに起動 | `sudo pmset -a autorestart 1` | 留守中の停電から戻す |

`make tunnel` の間は `caffeinate` でスリープしない。動かしていない間のスリープ設定は変えなくてよい。

## 出先から起動する

デモ URL は `make tunnel` を起動するたびに変わる。出先から Mac mini に入って起動し、URL を読む。

- Tailscale を Mac mini にも入れ、出先から `ssh` で入る。
- 入ったら `cd ~/ghq/github.com/akidon0000/ajimi && make tunnel`。止めるときは Ctrl+C（端末は消さずに残す）。

## つまずいたとき

- エージェントが動かすとき、`cloudflared` と Simulator の操作は、Claude Code のサンドボックスの外で実行する。中だと cloudflared が URL を出さずに止まる。
- `make tunnel` が「トンネルを張れなかった」と警告したら、ローカルの URL のまま動いている。`cloudflared tunnel --url http://127.0.0.1:8787` を単体で流し、URL が出るかを見る。
- 文字入力は、Spotlight ではなくアプリの入力欄で試す（[ADR 0009](adr/0009-type-ascii-with-hid-and-insert-other-text-via-accessibility.md)）。

## 別の Mac を足す

受付（`make tunnel`）を動かしている Mac とは別の Mac（MacBook など）の端末も、同じ参加 URL で貸し出せる（[ADR 0025](adr/0025-hosts-connect-out-to-the-server.md)）。受付は https の URL で公開しておく。両方の Mac で、同じ版のリポジトリを使う。

1. 足す Mac で、リポジトリを取り、`make bootstrap` を流す（上の「流れ」の 1 と 2）。
2. 受付の Mac で、参加用トークンを確かめる。秘密なので、チャットやリポジトリに書かない。

   ```bash
   jq -r .joinToken Services/SessionManager/.data/hosts.json
   ```

3. 足す Mac で参加する。初めてのときだけ、トークンを聞かれる。

   ```bash
   make join URL=https://ios.example.com
   ```

   「受付 つながった」と出て、1 台につき 1 分半ほどで、管理画面の「Mac と端末」に空きとして並ぶ。

- 載せる台数は、コアとメモリから決まる（10 コア・32 GB で 4 台、10 コア・16 GB で 2 台）。変えるときは `DEVICES=2 make join URL=…`。
- MacBook を電池で使っている間は、ほかの Mac が埋まってから使われる。残り 30% を切ると、新しい人は来ない。
- 外すときは、管理画面で「割り当てを止める」を押し、使用中の人が終わってから Ctrl+C で止める。
- 蓋を閉じるとスリープし、使用中のセッションは 80 秒ほどで終わる（切れたと分かるまで最大 20 秒、戻るのを待つ 60 秒）。端末は、次に起きたときに消去する。
- 受付と同じ Mac で `make join` も動かすことは、ふつう要らない（`MAX_SESSIONS` を増やす）。試すときは `DEVICE_SLOT_OFFSET=20 AGENT_PORT=9300` を付けて、端末とポートをずらす。重なっていれば、理由を出して起動しない。
- `APP_PATH` でアプリを入れるときは、同じアプリを両方の Mac に置き、それぞれで指定する。
- `make app` でビルドしたアプリは、ほかの Mac には配られない。両方の Mac で、同じ `make app` を実行する。
