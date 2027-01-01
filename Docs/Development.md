# Ajimi を開発する

- 読み手: Ajimi のコードを変える人
- 目的: Mac アプリのビルド、フォルダの構成、テスト、設計資料の場所を示す

## Mac アプリをビルドする

Xcode 27 が要る。次のコマンドで `Apps/Mac/.build/Ajimi.app` ができる。

```bash
make mac
```

## フォルダの構成

| 場所 | 中身 |
|---|---|
| `Services/SimulatorAgent/` | Swift。Simulator の起動、画面（JPEG）、タッチ、キー入力 |
| `Services/SessionManager/` | Node（TypeScript をそのまま実行）。HTTP、セッションの状態、トンネル |
| `Apps/Web/` | React + TypeScript。参加者の画面と主催者の画面 |
| `Apps/Mac/` | SwiftUI の Mac アプリ。PR のビルドを受け取り、手元の Simulator で動かして窓の中に出す |
| `Apps/Sample/` | SwiftUI。push した変更が Web で触れることを見せるサンプルアプリ |
| `Packages/Protocol/` | 3 者が共有するメッセージの型 |

## 確かめる

| コマンド | 確かめること |
|---|---|
| `make test-mac` | Mac アプリのテスト |
| `make test` | サーバーとブラウザの画面の、型とテスト |
| `make check-translations` | Mac アプリに、訳していない英語が残っていないか |
| `make check-docs` | 文書のリンクと参照 |
| `make smoke`、`make smoke-server` | 本物の Simulator で、読み取り、指の操作、画面の配信ができるか |

PR を出すと、GitHub Actions が同じものを流す。本物の Simulator を使うものは、関係する所を変えたときと、毎週月曜に流す。

Mac アプリは、MCP サーバーも同梱している。起動中の Simulator の読み上げ順や監査を、AI エージェントから扱える（[ADR 0037](adr/app/0037-bring-axsimulator-into-the-mac-app.md)）。次で登録する。

```bash
claude mcp add axsimulator -- /Applications/Ajimi.app/Contents/MacOS/axsim-mcp
```

AI エージェント向けのスキルと作業メモは `.apm/` にあり、`make setup` で使えるようになる。ほかの文書は[目次](README.md)にある。
