---
title: "PR プレビューの GitHub 連携を GitHub App で行い、Webhook と Check Run を使う"
status: Accepted
proposed: 2026-12-30
accepted: 2026-12-30
supersedes:
---

# PR プレビューの GitHub 連携を GitHub App で行い、Webhook と Check Run を使う

## Decision（決定事項）

**PR プレビュー（ADR 0028）の GitHub 連携は GitHub App で行う。初回は管理画面の GitHub App Manifest フロー（または環境変数・ファイル）でアプリの秘密鍵と Webhook Secret を登録し、Installation Access Token で PR 一覧の取得・リポジトリの `git fetch`・Bot 名義の PR コメント・Check Run の更新を行う。変更の検知は `/api/github/webhook`（HMAC-SHA256 署名検証）で行い、取りこぼしを防ぐ定期同期も併用する。GitHub App が未設定のときだけ、手元での試用向けに `gh` CLI へのフォールバックを残す。**

個人の `gh` ログインや Personal Access Token を常駐 Mac に置く案と比べ、リポジトリ単位の最小権限（`contents: read`、`pull_requests: write`、`checks: write`）に絞れ、Bot 名義のコメントと PR 画面の Check Run を出せる GitHub App を採用する。

## Context（経緯・背景情報）

ADR 0028 では、ホスト Mac にログイン済みの `gh` CLI と 30 秒ごとのポーリングで PR 一覧の取得とコメント投稿を行っていた。この方式には、他の iOS 開発チームもセルフホストできる製品にするうえで 4 つの課題があった。

1. ホスト Mac に個人の GitHub アカウント（広い権限）をログインさせたままにする必要があり、コメントも個人名義で投稿される。
2. ポーリング間隔（既定 30 秒）の待ち時間が発生し、PR を開いた直後や push 直後にビルドが始まらない。
3. GitHub App でないと Check Run API（`POST /repos/{owner}/{repo}/check-runs`）を使えず、PR のマージ欄に「ビルド中」「ブラウザで試す」「ビルド失敗」の状態を出せない。
4. セルフホストする利用者が GitHub の設定画面で権限や Webhook URL を 1 つずつ手入力すると設定ミスが起きやすい。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: 現状維持（個人の `gh` CLI とポーリング） | ホスト Mac の `gh auth login` と `git` の認証をそのまま使い、定期ポーリングだけで検知する。追加の設定は不要だが、個人アカウントに依存し、Bot 名義の投稿・Check Run・即時検知ができない。 | 不採用（GitHub App 未設定時のローカル試用フォールバックとしてのみ残す） |
| 案2: Fine-grained PAT と手動 Webhook | リポジトリ用の Personal Access Token と Webhook を手で設定する。非公開リポジトリの取得と即時検知はできるが、個人のアカウントに紐づき、Check Run API が使えず、初期設定の手順も多い。 | 不採用 |
| 案3: GitHub App（Manifest 自動作成・Webhook・Check Run・Bot コメント） | 管理画面から GitHub App Manifest を POST して数クリックで自前の GitHub App を作成し、秘密鍵と Webhook Secret を `0600` のファイルに保存する。短命の Installation Access Token で API と `git fetch` を行い、Webhook で即時ビルドし、Check Run と Bot コメントの両方を更新する。 | 採用 |

## Consequences（結果）

- セルフホストする利用者は、管理画面からボタン 1 つで権限・Webhook URL 設定済みの自前 GitHub App を作成し、対象リポジトリにインストールするだけで使い始められる。ヘッドレス運用向けに環境変数（`GITHUB_APP_ID`、`GITHUB_APP_PRIVATE_KEY` / `GITHUB_APP_PRIVATE_KEY_FILE`、`GITHUB_WEBHOOK_SECRET`）での指定も受け付ける。
- 非公開リポジトリの `git fetch` は、URL や `.git/config` やコマンド引数にトークンを残さないよう、子プロセスの環境変数（`GIT_CONFIG_COUNT` / `GIT_CONFIG_KEY_0` / `GIT_CONFIG_VALUE_0` の HTTP `extraheader`）で短命の Installation Access Token を渡す。
- `/api/github/webhook` は GitHub からの直接 POST を受けるため、Cloudflare Access などのブラウザ認証を前段に置く構成でもこのパスだけは Bypass とし、`X-Hub-Signature-256` の `timingSafeEqual` 検証で保護する。
- Webhook が一時的な回線断やトンネル再接続で届かなかった場合でも、起動時と定期の `sync()` が状態を一致させる。フォークからの PR をビルドしない制約（ADR 0028）は Webhook 経路でも維持する。
- PR のコミットごとに Check Run（`iOS Simulator Preview`）が作られ、順番待ち・ビルド中・完了（`/pr/<番号>` への直リンク）・失敗ログが表示される。GitHub 画面の「Re-run」操作（`check_run` の `rerequested` イベント）からの再ビルドにも対応する。
- 2026-12-31 に本物の GitHub App（`Hidouzo`）で、Webhook の受け取り、Check Run、Bot のコメントが動くことを PR #24 で確かめた。App をつなぐ前にビルド済みだった PR には、次の push か Re-run までチェックもコメントも付かない。

## References（参照）

- 関連 ADR: [ADR 0027](0027-build-the-app-in-a-separate-process.md)、[ADR 0028](0028-pr-previews.md)
- 外部仕様: [Registering a GitHub App from a manifest](https://docs.github.com/en/apps/creating-github-apps/registering-a-github-app/registering-a-github-app-from-a-manifest)
