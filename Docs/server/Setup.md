# 新しい Mac にサーバーを構築する

- 読み手: 自宅の Mac mini などに、このリポジトリを入れて動かす人とエージェント
- 目的: 何も入っていない Mac から、外のネットワークで開けるデモ URL が出るまでを示す

## エージェントに頼むとき

Mac 上の Claude Code のセッションで、次の 1 文を送る。

```text
akidon0000/Ajimi を ghq get して、Docs/server/Setup.md の手順で構築し、make tunnel でデモ URL を出して
```

エージェントは下の「流れ」を上から実行する。パスワードが要る操作（下の「人がやること」）に当たったら、そこで止まって頼んでくる。

## 流れ

```mermaid
flowchart TD
  A["clone<br/>ghq get akidon0000/Ajimi"] --> B["make bootstrap"]
  B --> C{"足りないものは？"}
  C -- "Xcode / Homebrew が無い<br/>ライセンス未同意" --> H["人がやること（パスワードが要る）"]
  H --> B
  C -- "iOS ランタイム、cloudflared、Node、pnpm" --> B2["スクリプトが自分で入れる"]
  B2 --> D["make tunnel"]
  C -- "そろっている" --> D
  D --> E["デモ URL を外の端末で開く"]
```

1. リポジトリを取る。

   ```bash
   ghq get akidon0000/Ajimi   # ghq が無ければ: gh repo clone akidon0000/Ajimi
   cd ~/ghq/github.com/akidon0000/Ajimi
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

   参加 URL を開いた人ごとに、iPhone 17 Pro の専用端末（`WebIOSSim iPhone 17 Pro #1`、`#2` …）が 1 台ずつ付く（[ADR 0011](../adr/server/0011-assign-one-iphone-17-pro-per-session.md)）。同時の数は `MAX_SESSIONS`（既定 1）で変える。初めて使う端末は作って初回起動するので、数分かかる。

4. 確かめる。参加 URL を、スマホなど別のネットワークの端末で開き、タップと文字入力が通ることを見る。画面の「貼り付け」で、PC のクリップボードの文字を端末へ送れる（`Cmd+V` でも入る）。この Mac から開くと、DNS が追いつくまで数分開けないことがある（[ADR 0010](../adr/server/0010-publish-with-cloudflare-quick-tunnel.md)）。

URL の固定、ログイン、PR との連携は [Publish.md](Publish.md)、端末を載せる Mac を増やすのは [AddMac.md](AddMac.md)。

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
- 入ったら `cd ~/ghq/github.com/akidon0000/Ajimi && make tunnel`。止めるときは Ctrl+C（端末は消さずに残す）。

## つまずいたとき

- エージェントが動かすとき、`cloudflared` と Simulator の操作は、Claude Code のサンドボックスの外で実行する。中だと cloudflared が URL を出さずに止まる。
- `make tunnel` が「トンネルを張れなかった」と警告したら、ローカルの URL のまま動いている。`cloudflared tunnel --url http://127.0.0.1:8787` を単体で流し、URL が出るかを見る。
- 文字入力は、Spotlight ではなくアプリの入力欄で試す（[ADR 0009](../adr/server/0009-type-ascii-with-hid-and-insert-other-text-via-accessibility.md)）。
