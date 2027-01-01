---
title: "PR ごとのアプリを置いておき、/pr/<番号> からブラウザで試せるようにする"
status: Accepted
proposed: 2026-12-30
accepted: 2026-12-30
supersedes:
---

# PR ごとのアプリを置いておき、/pr/<番号> からブラウザで試せるようにする

## Decision（決定事項）

`PR_REPO` を指定して Session Manager を起動したとき、開いている PR ごとのアプリを GitHub Actions から受け取って（ADR 0039）ディスクに保管し、`/pr/<番号>` から既存のセッション基盤（WebRTC・タッチ・文字入力・端末の自動リセット）で開けるようにする。

- 端末（Simulator）は PR ごとに増やさず、`MAX_SESSIONS` 台の空き端末を使い回す。PR が増えても増えるのはディスク上の `.app` だけ（既定上限 100 件）。
- 同じリポジトリ内のブランチだけを対象とし、フォークからの PR は出さない。
- PR がマージまたはクローズされたら、保管していた `.app` と動いていたセッションを終了・削除する。`PR_COMMENT=1` のときは PR に 1 件のコメントを書き換えてリンク・エラー・削除済みを知らせる。
- 見られる人は、Cloudflare Access のログインで絞る（ADR 0030）。

## Context（経緯・背景情報）

これまでの `make app`（ADR 0027）は 1 つのブランチだけを追う仕組みだった。複数の PR が並行して開いているときに、確認するたびにブランチを切り替えて Xcode でビルドしたり、TestFlight のアップロードと処理完了を待ったりすると手間が大きい。また TestFlight は URL で特定のビルド番号を指定できないため、PR ごとにリンクを貼ってすぐ切り替える体験が作れなかった。

先に `Spikes/Motion` で PR ごとの自動ビルドと 100 件上限の試作を行い、サンプルアプリの PR 2 件で 0.6〜1.4 秒で開けることとマージ後の削除を確認できた。これを、センサー差し込みなしの形で本番の Session Manager と Web クライアントへ組み込む。

## Consideration（比較・検討内容）

### 現状維持（`make app` で 1 ブランチだけ扱う）

- 長所: 実装を増やさずに済む。
- 短所: PR が 2 件以上あると、毎回手動でブランチを指定してビルドし直す必要があり、PR にリンクを貼って確認する使い方ができない。

### 試作サーバー（`Spikes/Motion/server.ts`）をそのまま使う

- 長所: すでに動いている。
- 短所: WebRTC 映像、日本語・ハングル入力、複数スロット（`MAX_SESSIONS`）、終了後の端末消去、管理画面といった本番の機能が無く、保守先が二重になる。

### 本番の Session Manager に PR プレビューを組み込む（採用）

- 長所: 既存の WebRTC・文字入力・端末管理・リセットの仕組みをそのまま使える。`PR_REPO` を付けない従来の `make run` / `make tunnel` / `make app` には影響しない。
- 短所: 終了後に端末を消去するため、`MAX_SESSIONS=1` のまま別 PR へ切り替えると消去が終わるまで約 80 秒待つ。`MAX_SESSIONS=2` 以上にすると待ち時間を無くせる。

## Consequences（結果）

- `Packages/Protocol` に PR プレビューの API 型、`Services/SessionManager` に `previews.ts` / `github.ts` / `prService.ts`、`Apps/Web` に `PrListPage` / `PrPage` を追加する。
- `SessionManager.join` は `appPath` を受け取れるようになり、同じブラウザが別 PR へ切り替えたときは前のセッションを即座に終了してスロットを返す。

## References（参照）

- [ADR 0039](0039-build-previews-once-on-github-actions.md): アプリのビルドは、GitHub Actions に移した
- [ADR 0023](0023-erase-and-prewarm-devices.md)
- [ADR 0027](0027-build-the-app-in-a-separate-process.md)
- 先に作った試作の PR の部分は、製品に入れたので 2027-01-01 に `Spikes/Motion` から消した。傾きとカメラの試作は残している。
