# ADR（設計判断の記録）

- 読み手: Ajimi で作業する人とエージェント
- 目的: 今の作りにした理由を、後から辿れるようにする

載っているのは、今も有効な決定だけである。今の手順は `.apm/skills/wiki-*` と [server/](../server/README.md) に書く（0002）。確定していない判断は書かない。

## Mac アプリ（app/）

| ID | 決定 | 補足 |
|----|------|------|
| 0032 | [PR のアプリを、Mac アプリで手元の Simulator に開けるようにする](app/0032-open-pr-builds-on-the-local-simulator.md) | `/pr/<番号>/mac` が 1 回限りの鍵を出し、`ajimi://` で開く |
| 0036 | [Mac アプリは、開いている途中を小皿で見せ、窓はアプリが動いてから出す](app/0036-show-a-filling-dish-while-opening.md) | 皿の中身が満ちて進み具合を表す |
| 0037 | [AXSimulator をこのリポジトリに取り込み、Mac アプリを単体で同じように使えるようにする](app/0037-bring-axsimulator-into-the-mac-app.md) | 画面、土台、MCP を `Apps/Mac` に持つ |
| 0038 | [Mac アプリは、PR のアプリを GitHub から直接受け取る](app/0038-hand-over-pr-builds-through-github.md) | GitHub Actions の成果物を使い、サーバーと Cloudflare を通らない。一覧は開いている PR だけ |
| 0042 | [Mac アプリは Developer ID で署名し、GitHub の Releases で配る](app/0042-distribute-the-mac-app-through-github-releases.md) | 版の付け方もここで決める。自動の更新は無い |

## サーバーとブラウザの画面（server/）

| ID | 決定 | 補足 |
|----|------|------|
| 0004 | [Simulator を動かす Agent（Swift）と、セッションを管理する Session Manager（Node）を別のプロセスに分ける](server/0004-split-agent-and-session-manager.md) | Agent は 127.0.0.1 の WebSocket のみ。外向きは Manager が持つ |
| 0006 | [CoreSimulator への橋渡し（Objective-C）は、このリポジトリに取り込んで持つ](server/0006-vendor-the-simulator-bridge.md) | 画面の取得とタッチ・キーの注入。`ax-simulator` からコピー |
| 0007 | [参加者は推測できないセッション ID の URL で入り、主催者の API は管理トークンで守る](server/0007-protect-sessions-with-unguessable-url-and-admin-token.md) | 128bit の ID の URL と、起動ごとの管理トークン |
| 0009 | [英数字は英語キーボードの HID で打ち、日本語はブラウザで確定させてアクセシビリティで書き足す](server/0009-type-ascii-with-hid-and-insert-other-text-via-accessibility.md) | 変換で文字が崩れず、ペーストの許可でも止まらない |
| 0010 | [外への公開は cloudflared のクイックトンネルで行い、つながったかは cloudflared の /ready で判定する](server/0010-publish-with-cloudflare-quick-tunnel.md) | アカウント無しで外から開ける URL が出る |
| 0011 | [参加 URL を開いた人ごとに、iPhone 17 Pro の専用端末を 1 台ずつ割り当てる](server/0011-assign-one-iphone-17-pro-per-session.md) | 端末は `WebIOSSim iPhone 17 Pro #N`。同時の数は `MAX_SESSIONS` |
| 0012 | [URL を固定するときは、Cloudflare の名前付きトンネルをトークンで動かす](server/0012-fix-the-url-with-a-named-cloudflare-tunnel.md) | `TUNNEL_TOKEN` と `PUBLIC_URL`。無ければクイックトンネル |
| 0014 | [同時に使える数を超えた人は待機列に入れ、端末は準備が済んでから次の人に渡す](server/0014-queue-when-devices-are-full.md) | 順番を見せながら待ってもらい、空いたら自動で移す |
| 0016 | [つないでいる人の操作が 1 分止まったら、端末を初期化して次の待ち人に渡す](server/0016-hand-over-after-one-minute-without-input.md) | 操作が 1 分止まると初期化して次の人へ。`IDLE_SECONDS` 既定 60 |
| 0018 | [同時に使う端末は 1 台にする（MAX_SESSIONS の既定を 1 にする）](server/0018-use-one-device-at-a-time.md) | 2 人目以降は待機列で順番に使う |
| 0020 | [映像は H.264 の WebRTC で送り、JPEG の WebSocket はフォールバックとして残す](server/0020-send-video-over-webrtc.md) | Agent は H.264 を渡し、Session Manager が配る。つながらなければ JPEG に戻る |
| 0021 | [アクセス数を、訪問と利用に分けて日別に数える](server/0021-count-visits-and-uses-per-day.md) | join と割り当てを数え、IP は日替わりのハッシュで重複を除く。管理画面に出す |
| 0022 | [稼働中のセッションを、見るだけで観戦できるようにする](server/0022-watch-sessions-read-only.md) | `?watch=1` は入力を捨て、操作時刻・状態・WebRTC に触らない。管理画面にリンクを置く |
| 0023 | [端末は返却のたびに消去し、準備の済んだ端末を渡す](server/0023-erase-and-prewarm-devices.md) | 複製はデータが原本に漏れるので使わない |
| 0024 | [複数の Mac で端末を貸し、使用中の割合と CPU の空きで振り分ける](server/0024-balance-by-load-across-macs.md) | 電池の Mac は最後に使い、メモリや電池が足りない Mac は避ける |
| 0025 | [端末を載せる Mac から受付へつなぎ、Mac ごとの鍵で確かめる](server/0025-hosts-connect-out-to-the-server.md) | `make join`。映像は各 Mac から直接送る。切れて 60 秒で消去する |
| 0027 | [アプリの取得とビルドを受付と別のプロセスで行い、ファイルで切り替える](server/0027-build-the-app-in-a-separate-process.md) | `make app`。空いている端末から 1 台ずつ入れ替え、使用中の端末は返却されてから新しくなる |
| 0028 | [PR ごとのアプリを置いておき、/pr/<番号> からブラウザで試せるようにする](server/0028-pr-previews.md) | `make previews`。`MAX_SESSIONS` 台の端末を使い回す。閉じた PR のアプリは消す |
| 0029 | [PR プレビューの GitHub 連携を GitHub App で行い、Webhook と Check Run を使う](server/0029-integrate-pr-previews-with-github-app.md) | Manifest で自前 App を作成し、Installation Token・Webhook 即時検知・Check Run・Bot コメントで動かす |
| 0030 | [公開した画面の前に Cloudflare Access のログインを置き、受付でもトークンを確かめる](server/0030-require-cloudflare-access-login.md) | `ACCESS_TEAM_DOMAIN` と `ACCESS_AUD` で有効になる。Webhook、`make join`、health だけはログインなし |
| 0034 | [Session Manager を責務ごとに分け、依存の向きを一方向にする](server/0034-separate-session-manager-by-responsibility.md) | 入口 → HTTP → 機能 → 共通の部品。設定は値だけを持ち、部品は入口が組み立てる |
| 0039 | [PR のアプリは GitHub Actions で 1 回だけビルドし、ブラウザと Mac で同じものを使う](server/0039-build-previews-once-on-github-actions.md) | Session Manager は成果物を受け取るだけにする |
| 0043 | [利用時間をログインした人ごとに月単位で数え、上限に達したら終える](server/0043-limit-monthly-usage-per-user.md) | `USAGE_MINUTES_PER_MONTH`。既定は記録だけ |

## リポジトリ（repository/）

| ID | 決定 | 補足 |
|----|------|------|
| 0002 | [判断は Docs/adr/ に、手順は wiki-* スキルに置く](repository/0002-keep-decisions-in-adr-and-procedures-in-skills.md) | 判断と手順の置き場を分ける。記録と PR のスキルを入れる |
| 0003 | [直下のフォルダは大文字で始まるキャメルケースにする](repository/0003-name-folders-in-upper-camel-case.md) | `Docs`、`Tools` など。`.` で始まるフォルダは対象外 |
| 0026 | [サンプルアプリを同じリポジトリに置き、GitHub のブランチから取得する](repository/0026-keep-the-sample-app-in-this-repository.md) | `Apps/Sample/` に置く。リポジトリ、ブランチ、フォルダで指定する。タグは追わない |
| 0035 | [製品とリポジトリの名前を Ajimi に変える](repository/0035-rename-the-product-ajimi.md) | 公開 URL、端末の名前、`@wis/` などの内部の名前は残す |
| 0040 | [Agent Skills と作業メモを apm で管理し、正本を .apm/ に置く](repository/0040-manage-skills-and-agent-memo-with-apm.md) | `.apm/` から Claude Code、Cursor、Codex に届ける |
| 0041 | [Docs には今の姿を説明する文書だけを置き、読み手と領域で分ける](repository/0041-keep-only-current-docs.md) | 終わった計画と置き換えた決定は消し、git の履歴で読む |

## 書き方

手順は `write-adr` スキルにある。[TEMPLATE/NNNN-slug.md](TEMPLATE/NNNN-slug.md) をコピーして書き、この一覧に行を足す。

- 番号は 3 つのフォルダを通した最大番号 + 1 にする（4 桁、ゼロ埋め）。次は 0044。欠番は消した決定で、使い回さない。
- 本文は日本語だけで、Decision → Context → Consideration → Consequences → References の順に書く。Consideration には、現状維持の案を必ず入れる。
- 決定を覆すときは、新しい ADR を書いて旧い ADR を消す。一部だけが変わったときは、その ADR を今の内容に直す（0041）。
