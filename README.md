# Ajimi

iOS の PR を、マージの前に味見する。リンクを開くだけで、PR のアプリを Mac の Simulator かブラウザで触れる。名前は「味見」から（旧名 Hidouzo、web-ios-simulator）。

同じ名前の iOS 向けフィードバック用ライブラリ [nakajijapan/Ajimi](https://github.com/nakajijapan/Ajimi) とは別のもの。

基本設計は [Docs/Architecture.md](Docs/Architecture.md)（Version 0.1、Draft）。実装の構成図と通信の流れは [Docs/Overview.md](Docs/Overview.md)。

## 動かす

必要なもの: Xcode 27（iOS Simulator のランタイム入り）、Node 24、pnpm 10（`.mise.toml`）、`cloudflared`（外へ公開するときだけ）。

新しい Mac に入れるときは [Docs/Setup.md](Docs/Setup.md)。`make bootstrap` で足りないものを入れてビルドする。

```bash
make bootstrap  # 新しい Mac で一度だけ（何度流してもよい）
make install    # Node の依存
make run        # Agent と Web をビルドして、セッションを 1 つ作り、デモ URL を出す
make tunnel     # 上に加えて、Cloudflare のクイックトンネルで外へ公開する
make test       # 型とテスト
make mac        # PR のアプリを手元の Simulator で開く Mac アプリを作る（Docs/Setup.md）
make join URL=https://…  # この Mac の端末を、別の Mac で動いている受付に貸し出す（Docs/Setup.md）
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
- GitHub のブランチのアプリを入れるときは、`make app APP_REPO=owner/name APP_BRANCH=main APP_DIR=Apps/MyApp` を実行する（スキームがプロジェクトの名前と違うときは `APP_SCHEME` も渡す）。先頭のコミットを取ってきてビルドし、動いているサービスの端末を、空いているものから入れ替える。使用中の端末は、返却されてから新しくなる。2 回目からは `make app` だけでよい。非公開のリポジトリは、先に `gh auth login` と `gh auth setup-git` を済ませる。登録したブランチに書き込める人は、この Mac でコードを動かせるので、信頼できるリポジトリだけにする（[ADR 0027](Docs/adr/0027-build-the-app-in-a-separate-process.md)）。`APP_PATH` を付けて起動したサービスには効かない。
- 開いている PR のアプリをブラウザから試すときは、対象のリポジトリに `Tools/ajimi-workflow.yml` を置いて GitHub Actions でビルドし、`make previews PR_REPO=owner/name` を使う（[ADR 0039](Docs/adr/0039-build-previews-once-on-github-actions.md)、[ADR 0028](Docs/adr/0028-pr-previews.md)、[ADR 0029](Docs/adr/0029-integrate-pr-previews-with-github-app.md)）。公開 URL（`TUNNEL=1` または `PUBLIC_URL=https://…`）で起動して管理画面から **GitHub App を自動作成**し、対象リポジトリにインストールすると、Webhook で PR の作成・push・クローズを即座に検知し、Check Run と Bot コメント（`/pr/<番号>` のリンク）を自動更新する。環境変数（`GITHUB_APP_ID`、`GITHUB_APP_PRIVATE_KEY` または `GITHUB_APP_PRIVATE_KEY_FILE`、`GITHUB_WEBHOOK_SECRET`）でも指定できる。GitHub App 未設定の間は、この Mac の `gh` CLI（30 秒ポーリング、`PR_COMMENT=1` でコメント有効）にフォールバックする。フォークからの PR は出さない。
- `BUNDLE_ID` は、Safari（`com.apple.mobilesafari`）のような標準アプリだけに使える。自分で端末に入れたアプリは、消去で消える。自作のアプリは `APP_PATH` で指定する。
- 日本語は、参加者の端末の IME で確定させた文字が、入力欄の末尾に入る（[ADR 0009](Docs/adr/0009-type-ascii-with-hid-and-insert-other-text-via-accessibility.md)）。
- `make tunnel` の URL は、この Mac からは DNS が追いつくまで数分開けないことがある。外の端末からは開ける（[ADR 0010](Docs/adr/0010-publish-with-cloudflare-quick-tunnel.md)）。

### 設定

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
| `TUNNEL_TOKEN`、`PUBLIC_URL` | URL を固定する（[Docs/Setup.md](Docs/Setup.md)） | 起動のたびに変わる URL |
| `CLOUDFLARE_TURN_KEY_ID`、`CLOUDFLARE_TURN_API_TOKEN` | WebRTC の中継に使う Cloudflare の TURN（ADR 0020） | STUN だけ |
| `ACCESS_TEAM_DOMAIN`、`ACCESS_AUD` | Cloudflare Access でログインした人だけに見せる（[Docs/Setup.md](Docs/Setup.md)、ADR 0030） | 誰でも見られる |

### 構成

| 場所 | 中身 |
|---|---|
| `Services/SimulatorAgent/` | Swift。Simulator の起動、画面（JPEG）、タッチ、キー入力。127.0.0.1 の WebSocket |
| `Services/SessionManager/` | Node（TypeScript をそのまま実行）。HTTP、セッションの状態、トンネル |
| `Apps/Web/` | React + TypeScript。参加者の画面と主催者の画面 |
| `Apps/Mac/` | SwiftUI の Mac アプリ。PR のビルドを受け取り、手元の Simulator で動かして窓の中に出す |
| `Apps/Sample/` | SwiftUI。push した変更が Web で触れることを見せるサンプルアプリ |
| `Packages/Protocol/` | 3 者が共有するメッセージの型 |

動作確認用に、`node Services/SessionManager/scripts/probe.ts <セッション URL> --tap 0.5,0.5` でターミナルからつなげる。`scripts/reset-check.ts` は前の人のデータが残らないこと、`scripts/load-check.ts` は使用中の負荷、`scripts/fleet-check.ts` は複数の Mac への振り分けと WebRTC の映像を確かめる。

### 注意

- Swift のビルドは Xcode の `swift`（`/usr/bin/xcrun swift`）で行う。swiftly などの toolchain だと SDK が合わず落ちる。
- 非公開の API を使うので、Xcode を上げると壊れることがある（ADR 0006）。
- Mac がスリープしたりログアウトしたりすると、Simulator は止まる。`make run` は `caffeinate` でスリープを止める。

## スキル

スキルは [apm](https://microsoft.github.io/apm/) で管理する。正本は `.apm/skills/<名前>/` にあり、`apm install` で `.claude/skills/`、`.agents/skills/` などに展開する（展開先は git に入れない）。clone した直後は、次で apm を入れて展開する。

```bash
make setup
```

| スキル | 中身 |
| --- | --- |
| [write-adr](.apm/skills/write-adr/SKILL.md) | 設計判断を `Docs/adr/` に ADR として書く |
| [write-wiki](.apm/skills/write-wiki/SKILL.md) | 手順を wiki-* スキルに書く |
| [wiki-git](.apm/skills/wiki-git/SKILL.md) | ブランチ、コミット、PR の決まりと、コミットの前に流す検証 |
| [wiki-repo](.apm/skills/wiki-repo/SKILL.md) | リポジトリの構成、フォルダの名前、記録の基準、スキルの足し方 |
| [auto-create-documentation](.apm/skills/auto-create-documentation/SKILL.md) | 変更のあと、判断と手順をどこに残すかを決めて書く |
| [auto-create-pr](.apm/skills/auto-create-pr/SKILL.md) | コミット、push、PR の作成をまとめて行う |

設計判断の記録（ADR）は [Docs/adr/](Docs/adr/README.md) にある。

## ライセンス

[Apache License 2.0](LICENSE)。Copyright 2026 akidon0000
