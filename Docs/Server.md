# サーバーを動かす

- 読み手: ブラウザで Simulator を操作するためのサーバーを、自分の Mac で動かす人
- 目的: 起動のしかた、アプリの指定、設定を 1 か所で示す。新しい Mac への構築と、固定 URL やログインの設定は [Setup.md](Setup.md)

## 起動する

```bash
make bootstrap  # 新しい Mac で一度だけ（何度流してもよい）
make run        # セッションを 1 つ作り、デモ URL を出す
make tunnel     # 上に加えて、Cloudflare のクイックトンネルで外へ公開する
make previews PR_REPO=owner/name  # 開いている PR を /pr/<番号> から試せるようにする
make join URL=https://…  # この Mac の端末を、別の Mac で動いている受付に貸し出す（Setup.md）
```

`make run` は次のように出す。この URL を開くと、ブラウザから iOS Simulator を操作できる。

```text
管理画面: http://localhost:8787/#admin=<管理トークン>
=== デモ URL（この URL を開くと操作できる）===
http://localhost:8787/s/<セッション ID>
```

- 管理画面でセッションを作り直せる。デモ URL が相手に渡すもの。セッション ID は推測できない長さで、終了すると使えなくなる。
- 対象のアプリは、`make run APP_PATH=/path/to/MyApp.app`（Simulator 向けビルド）か `BUNDLE_ID=com.example.app`（入っているアプリ）で指定する。省略すると、ホーム画面から始まる。
- 設定は環境変数で渡す（下の「設定」）。
- 専用の端末（名前 `WebIOSSim iPhone 17 Pro #1` など）を `MAX_SESSIONS` 台作って使う。起動時と、使い終わるたびに消去する。消去から貸せるようになるまで 1 台ずつ約 80 秒かかる（M4 の Mac mini の実測）。
- GitHub のブランチのアプリを入れるときは、`make app APP_REPO=owner/name APP_BRANCH=main APP_DIR=Apps/MyApp` を実行する（スキームがプロジェクトの名前と違うときは `APP_SCHEME` も渡す）。先頭のコミットを取ってきてビルドし、動いているサービスの端末を、空いているものから入れ替える。使用中の端末は、返却されてから新しくなる。2 回目からは `make app` だけでよい。非公開のリポジトリは、先に `gh auth login` と `gh auth setup-git` を済ませる。登録したブランチに書き込める人は、この Mac でコードを動かせるので、信頼できるリポジトリだけにする（[ADR 0027](adr/0027-build-the-app-in-a-separate-process.md)）。`APP_PATH` を付けて起動したサービスには効かない。
- 開いている PR のアプリをブラウザから試すときは、対象のリポジトリに `Tools/ajimi-workflow.yml` を置いて GitHub Actions でビルドし、`make previews PR_REPO=owner/name` を使う（[ADR 0039](adr/0039-build-previews-once-on-github-actions.md)、[ADR 0028](adr/0028-pr-previews.md)、[ADR 0029](adr/0029-integrate-pr-previews-with-github-app.md)）。公開 URL（`TUNNEL=1` または `PUBLIC_URL=https://…`）で起動して管理画面から **GitHub App を自動作成**し、対象リポジトリにインストールすると、Webhook で PR の作成・push・クローズを即座に検知し、Check Run と Bot コメント（`/pr/<番号>` のリンク）を自動更新する。環境変数（`GITHUB_APP_ID`、`GITHUB_APP_PRIVATE_KEY` または `GITHUB_APP_PRIVATE_KEY_FILE`、`GITHUB_WEBHOOK_SECRET`）でも指定できる。GitHub App 未設定の間は、この Mac の `gh` CLI（30 秒ポーリング、`PR_COMMENT=1` でコメント有効）にフォールバックする。フォークからの PR は出さない。
- `BUNDLE_ID` は、Safari（`com.apple.mobilesafari`）のような標準アプリだけに使える。自分で端末に入れたアプリは、消去で消える。自作のアプリは `APP_PATH` で指定する。
- 日本語は、参加者の端末の IME で確定させた文字が、入力欄の末尾に入る（[ADR 0009](adr/0009-type-ascii-with-hid-and-insert-other-text-via-accessibility.md)）。
- `make tunnel` の URL は、この Mac からは DNS が追いつくまで数分開けないことがある。外の端末からは開ける（[ADR 0010](adr/0010-publish-with-cloudflare-quick-tunnel.md)）。

## 設定

| 環境変数 | 内容 | 既定 |
|---|---|---|
| `PORT` | 待ち受けるポート | 8787 |
| `JOIN=1` | トップを開いた人に、端末を 1 台ずつ割り当てる | `make tunnel` では有効 |
| `MAX_SESSIONS` | 同時の端末の数。2 以上にすると、返却された端末の準備を待たずに次の人へ渡せる。0 なら受付だけを行い、端末は `make join` の Mac に任せる | 1 |
| `IDLE_SECONDS` | つないでいる人の操作が止まったままの時間。過ぎたら終了し、端末を消去する（ADR 0023）。誰もつないでいなくなったときは、これとは別に 60 秒の猶予のあと終了する | 60 |
| `TTL_SECONDS` | `make run` が作るセッションの最大時間（秒） | 制限なし |
| `DEVICE_TYPE` | 機種 | `iPhone 17 Pro` |
| `WIS_RUNTIME` | OS の固定（例: `iOS-27-0`） | 入っている中で一番新しいもの |
| `DEVICE_SLOT_OFFSET` | 端末の名前の番号をずらす。稼働中のサービスと同じ Mac で開発するとき、別の端末を使うため | 0 |
| `DEVICES` | `make join` で載せる端末の数 | コアとメモリから決める |
| `HOST_NAME` | 管理画面に出す Mac の名前 | Mac のホスト名 |
| `HOSTS_FILE` | 登録した Mac と参加用トークンの保存先 | `Services/SessionManager/.data/hosts.json` |
| `STATS_FILE` | アクセス数の保存先。管理画面に出る（ADR 0021） | `Services/SessionManager/.data/stats.json` |
| `TUNNEL_TOKEN`、`PUBLIC_URL` | URL を固定する（[Setup.md](Setup.md)） | 起動のたびに変わる URL |
| `CLOUDFLARE_TURN_KEY_ID`、`CLOUDFLARE_TURN_API_TOKEN` | WebRTC の中継に使う Cloudflare の TURN（ADR 0020） | STUN だけ |
| `ACCESS_TEAM_DOMAIN`、`ACCESS_AUD` | Cloudflare Access でログインした人だけに見せる（[Setup.md](Setup.md)、ADR 0030） | 誰でも見られる |

## 動きを確かめる

動作確認用に、`node Services/SessionManager/scripts/probe.ts <セッション URL> --tap 0.5,0.5` でターミナルからつなげる。`scripts/reset-check.ts` は前の人のデータが残らないこと、`scripts/load-check.ts` は使用中の負荷、`scripts/fleet-check.ts` は複数の Mac への振り分けと WebRTC の映像を確かめる。

## 注意

- Swift のビルドは Xcode の `swift`（`/usr/bin/xcrun swift`）で行う。swiftly などの toolchain だと SDK が合わず落ちる。
- 非公開の API を使うので、Xcode を上げると壊れることがある（ADR 0006）。
- Mac がスリープしたりログアウトしたりすると、Simulator は止まる。`make run` は `caffeinate` でスリープを止める。
