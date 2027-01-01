---
description: ajimi の作業メモ。毎回調べ直していた手順と、記録の置き場
---

# ajimi の作業メモ

- 読み手: このリポジトリで作業するエージェント
- 目的: 毎回調べ直していた手順を残す

## 記録の置き場

- 決めたことは `Docs/adr/`、手順は wiki-* スキル（`wiki-git`、`wiki-repo`）にある。変更のあとは `auto-create-documentation` で記録先を決める。
- スキルの正本は `.apm/skills/<名前>/`、このメモの正本は `.apm/instructions/ajimi.instructions.md`。直すときはそこを編集し、`make apm`（初回は `make setup`）で `.claude/` や `AGENTS.md` などへ展開し直す。展開先は git に入れず、手でも直さない。
- 意思決定は、した時点で `Docs/adr/` に ADR として書く。文書の目次は `Docs/README.md`。説明資料は `Docs/` に書き、構成や流れが変わったら同じ変更で直す（`wiki-repo` の「ADR に残す変更」「説明資料を Docs/ に残す変更」）。

## 新しい Mac に構築するとき

「構築して」「この Mac で動かして」と頼まれたら、`Docs/server/Setup.md` の流れに従う（`make bootstrap` → `make tunnel`）。パスワードが要る操作は人に頼む。

## 毎回つまずくこと

- Swift は `/usr/bin/xcrun swift` で build する。PATH 上の `swift`（swiftly）は Xcode 27 の SDK と合わず `-target-arch-variant` で落ちる。
- Node は 24（`.mise.toml`）。`.ts` をそのまま実行しているので、enum・parameter property・`import` の型だけの取り込み（`import type` にする）は使えない（`erasableSyntaxOnly`）。
- `mise` が node 22 を入れようとして失敗するときは、`~/.local/share/mise/installs/node/24.15.0/bin` を PATH の先頭に置く。
- `cloudflared` は Claude Code のサンドボックスの中だと「Requesting new quick Tunnel」で止まる。サンドボックスの外で動かす（Simulator を触る `make run` も同じ）。
- トンネルの URL は、この Mac の DNS では数分引けないことがある（外からは届く）。手元で叩くときは `dig +short @1.1.1.1 <ホスト>` で IP を引き、`curl --resolve <ホスト>:443:<IP>` を使う（ADR 0010）。
- このシェルの `grep` は `rtk grep` に置き換わっていて、パイプに挟むと出力がたまって止まって見える。ログを追うときは `/usr/bin/grep` を使う。
- 文字入力を確かめるときは、Spotlight ではなくアプリの入力欄（Safari のアドレス欄など）を使う。Spotlight には日本語が入らない（ADR 0009）。
