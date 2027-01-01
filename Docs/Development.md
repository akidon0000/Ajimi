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

変更したら `make test` で型とテストを確かめる。Mac アプリのテストは `make test-mac`。

## 資料

- [Overview.md](Overview.md)：構成図と通信の流れ
- [Architecture.md](Architecture.md)：最初に書いた基本設計
- [adr/](adr/README.md)：設計判断の記録
- [Server.md](Server.md)：ブラウザで試すためのサーバー

AI エージェント向けのスキルは `.apm/skills/` にあり、`make setup` で使えるようになる。
