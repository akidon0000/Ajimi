# サーバーを動かす

- 読み手: ブラウザで Simulator を操作するためのサーバーを、自分の Mac で動かす人
- 目的: 起動のしかた、アプリの指定、設定を 1 か所で示す。ほかの手順は次のとおり

| したいこと | 文書 |
|---|---|
| 新しい Mac に入れて動かす | [Setup.md](Setup.md) |
| URL を固定する、ログインを求める、PR とつなぐ | [Publish.md](Publish.md) |
| 別の Mac の端末も貸し出す | [AddMac.md](AddMac.md) |
| 部品の構成と通信の流れを知る | [Architecture.md](Architecture.md) |

## 起動する

```bash
make bootstrap  # 新しい Mac で一度だけ（何度流してもよい）
make run        # セッションを 1 つ作り、デモ URL を出す
make tunnel     # 上に加えて、Cloudflare のクイックトンネルで外へ公開する
make previews PR_REPO=owner/name  # 開いている PR を /pr/<番号> から試せるようにする
make join URL=https://…  # この Mac の端末を、別の Mac で動いている受付に貸し出す（AddMac.md）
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
- GitHub のブランチのアプリを入れるときは、`make app APP_REPO=owner/name APP_BRANCH=main APP_DIR=Apps/MyApp` を実行する（スキームがプロジェクトの名前と違うときは `APP_SCHEME` も渡す）。先頭のコミットを取ってきてビルドし、動いているサービスの端末を、空いているものから入れ替える。使用中の端末は、返却されてから新しくなる。2 回目からは `make app` だけでよい。非公開のリポジトリは、先に `gh auth login` と `gh auth setup-git` を済ませる。登録したブランチに書き込める人は、この Mac でコードを動かせるので、信頼できるリポジトリだけにする（[ADR 0027](../adr/server/0027-build-the-app-in-a-separate-process.md)）。`APP_PATH` を付けて起動したサービスには効かない。
- 開いている PR のアプリをブラウザから試すときは、`make previews PR_REPO=owner/name` を使う。アプリは対象のリポジトリの GitHub Actions がビルドする。GitHub App をつなぐと、PR の変化にすぐ気づき、PR にリンクのコメントを付ける（[Publish.md](Publish.md)）。つなぐまでは、この Mac の `gh` で 30 秒ごとに読む（`PR_COMMENT=1` でコメントも付ける）。フォークからの PR は出さない。
- `BUNDLE_ID` は、Safari（`com.apple.mobilesafari`）のような標準アプリだけに使える。自分で端末に入れたアプリは、消去で消える。自作のアプリは `APP_PATH` で指定する。
- 日本語は、参加者の端末の IME で確定させた文字が、入力欄の末尾に入る（[ADR 0009](../adr/server/0009-type-ascii-with-hid-and-insert-other-text-via-accessibility.md)）。
- `make tunnel` の URL は、この Mac からは DNS が追いつくまで数分開けないことがある。外の端末からは開ける（[ADR 0010](../adr/server/0010-publish-with-cloudflare-quick-tunnel.md)）。

## 設定

| 環境変数 | 内容 | 既定 |
|---|---|---|
| `PORT` | 待ち受けるポート | 8787 |
| `JOIN=1` | トップを開いた人に、端末を 1 台ずつ割り当てる | `make tunnel` では有効 |
| `MAX_SESSIONS` | 同時の端末の数。2 以上にすると、返却された端末の準備を待たずに次の人へ渡せる。0 なら受付だけを行い、端末は `make join` の Mac に任せる | 1 |
| `IDLE_SECONDS` | つないでいる人の操作が止まったままの時間。過ぎたら終了し、端末を消去する（ADR 0023）。誰もつないでいなくなったときは、これとは別に 60 秒の猶予のあと終了する | 60 |
| `PREPARE_SECONDS` | 端末 1 台の準備（消去、起動、アプリの導入）を待つ上限（秒）。遅い Mac で準備が失敗し続けるときに延ばす | 300 |
| `TTL_SECONDS` | `make run` が作るセッションの最大時間（秒） | 制限なし |
| `DEVICE_TYPE` | 機種 | `iPhone 17 Pro` |
| `WIS_RUNTIME` | OS の固定（例: `iOS-27-0`） | 入っている中で一番新しいもの |
| `DEVICE_SLOT_OFFSET` | 端末の名前の番号をずらす。稼働中のサービスと同じ Mac で開発するとき、別の端末を使うため | 0 |
| `DEVICES` | `make join` で載せる端末の数 | コアとメモリから決める |
| `HOST_NAME` | 管理画面に出す Mac の名前 | Mac のホスト名 |
| `HOSTS_FILE` | 登録した Mac と参加用トークンの保存先 | `Services/SessionManager/.data/hosts.json` |
| `STATS_FILE` | アクセス数の保存先。管理画面に出る（ADR 0021） | `Services/SessionManager/.data/stats.json` |
| `USAGE_MINUTES_PER_MONTH` | ログインした人 1 人が 1 か月に使える時間（分）。`ACCESS_TEAM_DOMAIN` と `ACCESS_AUD` も要る（ADR 0043） | 0（制限せず、記録だけ） |
| `USAGE_FILE` | 利用時間の保存先。管理画面に出る。メールアドレスが入る | `Services/SessionManager/.data/usage.json` |
| `GITHUB_APP_ID`、`GITHUB_APP_PRIVATE_KEY`（または `GITHUB_APP_PRIVATE_KEY_FILE`）、`GITHUB_WEBHOOK_SECRET` | GitHub App を管理画面で作らずに指定する（ADR 0029） | 管理画面で作ったもの |
| `TUNNEL_TOKEN`、`PUBLIC_URL` | URL を固定する（[Publish.md](Publish.md)） | 起動のたびに変わる URL |
| `CLOUDFLARE_TURN_KEY_ID`、`CLOUDFLARE_TURN_API_TOKEN` | WebRTC の中継に使う Cloudflare の TURN（ADR 0020） | STUN だけ |
| `ACCESS_TEAM_DOMAIN`、`ACCESS_AUD` | Cloudflare Access でログインした人だけに見せる（[Publish.md](Publish.md)、ADR 0030） | 誰でも見られる |

## 動きを確かめる

動作確認用に、`node Services/SessionManager/scripts/probe.ts <セッション URL> --tap 0.5,0.5` でターミナルからつなげる。`scripts/reset-check.ts` は前の人のデータが残らないこと、`scripts/load-check.ts` は使用中の負荷、`scripts/fleet-check.ts` は複数の Mac への振り分けと WebRTC の映像を確かめる。

## 注意

- Swift のビルドは Xcode の `swift`（`/usr/bin/xcrun swift`）で行う。swiftly などの toolchain だと SDK が合わず落ちる。
- 非公開の API を使うので、Xcode を上げると壊れることがある（ADR 0006）。
- Mac がスリープしたりログアウトしたりすると、Simulator は止まる。`make run` は `caffeinate` でスリープを止める。
