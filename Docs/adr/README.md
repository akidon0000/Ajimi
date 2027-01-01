# ADR（設計判断の記録）

- 読み手: hidouzo で作業する人とエージェント
- 目的: 採用・不採用の判断と、その理由を後から辿れるようにする

判断は、理由と一緒に Markdown でリポジトリに残す。今の手順は `.apm/skills/wiki-*` に書く（0002）。確定していない判断は書かない。書き方の手順は `write-adr` スキルにある。

## 一覧

この表は、ADR を追加する変更と同じ変更で更新する。

| ID | タイトル | 状態 | 概要 | 本文 |
|----|----------|------|------|------|
| 0001 | Agent Skills は apm で管理し、正本を .apm/skills/ に置く | Superseded（0040） | 正本は `.apm/skills/`、展開先は git の外。`CLAUDE.md` は手で書いて git に入れる | [0001-manage-agent-skills-with-apm.md](0001-manage-agent-skills-with-apm.md) |
| 0002 | 判断は Docs/adr/ に、手順は wiki-* スキルに置く | Accepted | 判断と手順の置き場を分け、記録と PR のスキルを入れる | [0002-keep-decisions-in-adr-and-procedures-in-skills.md](0002-keep-decisions-in-adr-and-procedures-in-skills.md) |
| 0003 | 直下のフォルダは大文字で始まるキャメルケースにする | Accepted | `Docs`、`Tools` など。`.` で始まるフォルダは対象外 | [0003-name-folders-in-upper-camel-case.md](0003-name-folders-in-upper-camel-case.md) |
| 0004 | Simulator を動かす Agent（Swift）と、セッションを管理する Session Manager（Node）を別のプロセスに分ける | Accepted | Agent は 127.0.0.1 の WebSocket のみ。外向きは Manager が持つ | [0004-split-agent-and-session-manager.md](0004-split-agent-and-session-manager.md) |
| 0005 | 最初の版は、画面を JPEG にして WebSocket で送り、WebRTC は後で測って決める | Accepted | クイックトンネルが UDP を通さないため。遅延は実測して判断する | [0005-stream-jpeg-over-websocket-first.md](0005-stream-jpeg-over-websocket-first.md) |
| 0006 | CoreSimulator への橋渡し（Objective-C）は、このリポジトリに取り込んで持つ | Accepted | 画面の取得とタッチ・キーの注入。`ax-simulator` からコピー | [0006-vendor-the-simulator-bridge.md](0006-vendor-the-simulator-bridge.md) |
| 0007 | 参加者は推測できないセッション ID の URL で入り、主催者の API は管理トークンで守る | Accepted | 128bit の ID の URL と、起動ごとの管理トークン | [0007-protect-sessions-with-unguessable-url-and-admin-token.md](0007-protect-sessions-with-unguessable-url-and-admin-token.md) |
| 0008 | セッション用の端末は専用の 1 台（WebIOSSim）を使い回し、終了時に初期化する | Accepted | 他の端末に触れず、状態は毎回まっさら | [0008-reuse-one-dedicated-device-and-erase-on-end.md](0008-reuse-one-dedicated-device-and-erase-on-end.md) |
| 0009 | 英数字は英語キーボードの HID で打ち、日本語はブラウザで確定させてアクセシビリティで書き足す | Accepted | 変換で文字が崩れず、ペーストの許可でも止まらない | [0009-type-ascii-with-hid-and-insert-other-text-via-accessibility.md](0009-type-ascii-with-hid-and-insert-other-text-via-accessibility.md) |
| 0010 | 外への公開は cloudflared のクイックトンネルで行い、つながったかは /ready で判定する | Accepted | アカウント無しで外から開ける URL が出る | [0010-publish-with-cloudflare-quick-tunnel.md](0010-publish-with-cloudflare-quick-tunnel.md) |
| 0011 | 参加 URL を開いた人ごとに、iPhone 17 Pro の専用端末を 1 台ずつ割り当てる | Accepted | 端末は `WebIOSSim iPhone 17 Pro #N`。同時数は `MAX_SESSIONS`、超えたら満員 | [0011-assign-one-iphone-17-pro-per-session.md](0011-assign-one-iphone-17-pro-per-session.md) |
| 0012 | URL を固定するときは、Cloudflare の名前付きトンネルをトークンで動かす | Accepted | `TUNNEL_TOKEN` と `PUBLIC_URL`。無ければクイックトンネル | [0012-fix-the-url-with-a-named-cloudflare-tunnel.md](0012-fix-the-url-with-a-named-cloudflare-tunnel.md) |
| 0013 | Mac ごとに専用の名前付きトンネルを作り、固定ホスト名は web-simulator.akidon0000.com にする | Accepted | 既存トンネルは別機器のコネクタが混ざるため使わない。トークンはリポジトリ外に保存 | [0013-give-each-mac-its-own-named-tunnel-with-a-fixed-hostname.md](0013-give-each-mac-its-own-named-tunnel-with-a-fixed-hostname.md) |
| 0014 | 同時に使う端末は 2 台までとし、超えた人は待機列に入れ、端末は初期化してから次の人に渡す | Accepted | 満員の 503 を待機列に置き換える（0011 の一部）。空きは 5 秒ごとに確かめる | [0014-queue-beyond-two-devices-and-reset-before-handover.md](0014-queue-beyond-two-devices-and-reset-before-handover.md) |
| 0015 | 使われていない端末は 30 分で終了し、初期化してシミュレーターを止める | Superseded（操作の部分は 0016） | 誰もつないでいない、または入力が 30 分止まったら初期化 | [0015-shut-down-idle-devices-after-thirty-minutes.md](0015-shut-down-idle-devices-after-thirty-minutes.md) |
| 0016 | つないでいる人の操作が 1 分止まったら、端末を初期化して次の待ち人に渡す | Accepted | 操作が 1 分止まると初期化して次の人へ。`IDLE_SECONDS` 既定 60 | [0016-hand-over-after-one-minute-without-input.md](0016-hand-over-after-one-minute-without-input.md) |
| 0017 | 常時動かすのは、自宅の Mac mini の 1 台に絞る | Superseded（0024） | 複数の Mac に分けない。追加の費用もコードの変更も無い | [0017-run-on-one-always-on-mac-mini-at-home.md](0017-run-on-one-always-on-mac-mini-at-home.md) |
| 0018 | 同時に使う端末は 1 台にする（MAX_SESSIONS の既定を 1 にする） | Accepted | 2 人目以降は待機列で順番に使う。0014 の 2 台の部分を置き換える | [0018-use-one-device-at-a-time.md](0018-use-one-device-at-a-time.md) |
| 0019 | 終わった端末は消去せず、起動したまま次の人に渡す | Superseded（0023） | 消去と消去の待ちをやめる。0008 と 0014 の一部を置き換える（サンプル運用） | [0019-keep-device-booted-on-handover.md](0019-keep-device-booted-on-handover.md) |
| 0020 | 映像は H.264 の WebRTC で送り、JPEG の WebSocket はフォールバックとして残す | Accepted | 遅延を減らすため。Agent は H.264 を渡し、Session Manager が配る。0005 の「後で決める」を置き換える | [0020-send-video-over-webrtc.md](0020-send-video-over-webrtc.md) |
| 0021 | アクセス数を、訪問と利用に分けて日別に数える | Accepted | join と割り当てを数え、IP は日替わりのハッシュで重複を除く。管理画面に出す | [0021-count-visits-and-uses-per-day.md](0021-count-visits-and-uses-per-day.md) |
| 0022 | 稼働中のセッションを、見るだけで観戦できるようにする | Accepted | `?watch=1` は入力を捨て、操作時刻・状態・WebRTC に触らない。管理画面にリンクを置く | [0022-watch-sessions-read-only.md](0022-watch-sessions-read-only.md) |
| 0023 | 端末は返却のたびに消去し、準備の済んだ端末を渡す | Accepted | 0019 を置き換える。複製はデータが原本に漏れるので使わない | [0023-erase-and-prewarm-devices.md](0023-erase-and-prewarm-devices.md) |
| 0024 | 複数の Mac で端末を貸し、使用中の割合と CPU の空きで振り分ける | Accepted | 0017 を置き換える。電池の Mac は最後に使い、メモリや電池が足りない Mac は避ける | [0024-balance-by-load-across-macs.md](0024-balance-by-load-across-macs.md) |
| 0025 | 端末を載せる Mac から受付へつなぎ、Mac ごとの鍵で確かめる | Accepted | `make join`。映像は各 Mac から直接送る。切れて 60 秒で消去する | [0025-hosts-connect-out-to-the-server.md](0025-hosts-connect-out-to-the-server.md) |
| 0026 | サンプルアプリを同じリポジトリに置き、GitHub のブランチから取得する | Accepted | `Apps/Sample/` に置く。リポジトリ、ブランチ、フォルダで指定する。タグは追わない | [0026-keep-the-sample-app-in-this-repository.md](0026-keep-the-sample-app-in-this-repository.md) |
| 0027 | アプリの取得とビルドを受付と別のプロセスで行い、ファイルで切り替える | Accepted | `make app`。空いている端末から 1 台ずつ入れ替え、使用中の端末は返却されてから新しくなる | [0027-build-the-app-in-a-separate-process.md](0027-build-the-app-in-a-separate-process.md) |
| 0028 | PR ごとにアプリを自動ビルドし、`/pr/<番号>` からブラウザで試せるようにする | Accepted | `make previews`。PR ごとに `.app` だけ保管し、`MAX_SESSIONS` 台の端末を使い回す。マージで削除 | [0028-pr-previews.md](0028-pr-previews.md) |
| 0029 | PR プレビューの GitHub 連携を GitHub App で行い、Webhook と Check Run を使う | Accepted | Manifest で自前 App を作成し、Installation Token・Webhook 即時検知・Check Run・Bot コメントで動かす | [0029-integrate-pr-previews-with-github-app.md](0029-integrate-pr-previews-with-github-app.md) |
| 0030 | 公開した画面の前に Cloudflare Access のログインを置き、受付でもトークンを確かめる | Accepted | `ACCESS_TEAM_DOMAIN` と `ACCESS_AUD` で有効になる。Webhook、`make join`、health だけはログインなし | [0030-require-cloudflare-access-login.md](0030-require-cloudflare-access-login.md) |
| 0031 | 製品とリポジトリの名前を Hidouzo にする | Superseded（0035） | 公開 URL、端末の名前、`@wis/` などの内部の名前は残す | [0031-name-the-product-hidouzo.md](0031-name-the-product-hidouzo.md) |
| 0032 | PR のアプリを、Mac アプリで手元の Simulator に開けるようにする | Accepted | `/pr/<番号>/mac` が 1 回限りの鍵を出し、`hidouzo://` で開く。受け取りの `/api/mac/app` は Access の外に置く | [0032-open-pr-builds-on-the-local-simulator.md](0032-open-pr-builds-on-the-local-simulator.md) |
| 0033 | Mac アプリの窓の中に、AXSimulator の部品で Simulator の画面を出す | Accepted | `ax-simulator` の `AXSimCore` を取り込む。出せないときは Device Hub を開く。公開の前に `ax-simulator` の公開か切り出しが要る | [0033-show-the-simulator-inside-the-mac-app.md](0033-show-the-simulator-inside-the-mac-app.md) |
| 0034 | Session Manager を責務ごとに分け、依存の向きを一方向にする | Accepted | 入口 → HTTP → 機能 → 共通の部品。設定は値だけを持ち、部品は入口が組み立てる | [0034-separate-session-manager-by-responsibility.md](0034-separate-session-manager-by-responsibility.md) |
| 0035 | 製品とリポジトリの名前を Ajimi に変える | Accepted | 0031 を置き換える。同名のライブラリとは別のものであることを README に書く | [0035-rename-the-product-ajimi.md](0035-rename-the-product-ajimi.md) |
| 0036 | Mac アプリは、開いている途中を小皿で見せ、窓を PR と端末だけにする | Accepted | 皿の中身が満ちて進み具合を表す。窓はアプリが動いてから出す | [0036-show-a-filling-dish-while-opening.md](0036-show-a-filling-dish-while-opening.md) |
| 0037 | AXSimulator をこのリポジトリに取り込み、Mac アプリを単体で同じように使えるようにする | Accepted | ax-simulator の画面、土台、MCP を Apps/Mac に写す。見た目も同じにする | [0037-bring-axsimulator-into-the-mac-app.md](0037-bring-axsimulator-into-the-mac-app.md) |
| 0038 | Mac アプリは、PR のアプリを GitHub から直接受け取る | Accepted | GitHub Actions の成果物を使い、サーバーと Cloudflare を通らない。一覧は開いている PR だけ | [0038-hand-over-pr-builds-through-github.md](0038-hand-over-pr-builds-through-github.md) |
| 0039 | PR のアプリは GitHub Actions で 1 回だけビルドし、ブラウザと Mac で同じものを使う | Accepted | Session Manager は成果物を受け取るだけにする。0028 のビルドの部分を置き換える | [0039-build-previews-once-on-github-actions.md](0039-build-previews-once-on-github-actions.md) |
| 0040 | Agent Skills と作業メモを apm で管理し、正本を .apm/ に置く | Accepted | `CLAUDE.md` をやめ、`.apm/instructions/` から Claude Code、Cursor、Codex に届ける | [0040-manage-skills-and-agent-memo-with-apm.md](0040-manage-skills-and-agent-memo-with-apm.md) |

### 状態

- **Accepted**: 採用済み。今も有効
- **Superseded**: 後の ADR で置き換えた。内容は履歴として残す

## 配置

```text
Docs/adr/
  README.md              # この一覧と書き方
  TEMPLATE/NNNN-slug.md  # 新しい ADR の雛形
  NNNN-slug.md           # 1 件 1 ファイル
```

- 番号は、既存の最大番号 + 1 にする（4 桁、ゼロ埋め）。`TEMPLATE/` は数えない。
- slug は短い kebab-case の英語にする。
- 本文は日本語だけで書く。

## 書き方

1. `TEMPLATE/NNNN-slug.md` をコピーして書く。
2. Decision → Context → Consideration → Consequences → References の順に書く。
3. Consideration には、必ず現状維持の案を入れる。
4. 一覧の表に行を足す。状態を変えたときは、その行も直す。

既存の決定を覆すときは、新しい ADR の `supersedes` に旧い番号を書く。旧い ADR の `status` を `Superseded` にし、置き換え先へのリンクを References に足す。内容は消さない。
