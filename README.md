# Ajimi

<img src="Docs/images/app-icon.png" width="128" alt="Ajimi のアイコン。笑顔の木のスプーン">

Ajimi は、iOS アプリの PR をマージの前に試すための道具です。PR のアプリを、手元でビルドせずに Mac の Simulator やブラウザで動かせます。名前は「味見」から取りました。

アプリは GitHub Actions が PR ごとにビルドします。受け取り方は2つあり、どちらも同じビルドを使います。

| 試す場所 | 向いている人 | 要るもの |
|---|---|---|
| Mac アプリ | 開発者、Xcode を入れているデザイナー | 自分の Mac と Xcode |
| ブラウザ | アプリを入れずに試したい人、スマートフォンで見たい人 | サーバーとして動かし続ける Mac |

## Mac アプリでできること

- GitHub で開いている PR を一覧から選び、そのアプリを Simulator で開く。
- Simulator を最大8台まで並べ、操作と設定を同期する。
- VoiceOver の読み上げ順を表示し、アクセシビリティの問題を調べる。
- ダークモード、文字サイズ、位置情報、カメラの映像を切り替える。
- アプリが保存したデータを見る。

## Mac アプリで試す

macOS 15 以降の Apple シリコンの Mac と Xcode 27 が要ります。ビルド済みのアプリはまだ配布していないため、このリポジトリから作ります。

1. 次のコマンドで `Apps/Mac/.build/Ajimi.app` を作り、「アプリケーション」フォルダへ移して開きます。

   ```bash
   make mac
   ```

2. 試したいアプリのリポジトリに、[Tools/ajimi-workflow.yml](Tools/ajimi-workflow.yml) を `.github/workflows/ajimi.yml` という名前で置きます。Xcode のプロジェクトがリポジトリの直下に無いときは、ファイルの中の `PROJECT_DIR` を直します。
3. Ajimi の左下にある「開いている PR」の「+」から、リポジトリを追加します。
4. 一覧の PR を押すと、左でチェックした端末にアプリが入って開きます。

公開のリポジトリでも、ビルドを受け取るには GitHub へのログインが要ります。`gh auth login` を済ませた Mac では、そのログインを使います。`gh` を使わないときは、設定の「PR」でトークンを入れてください。

ビルドは14日で消えます。消えたあとは、GitHub Actions でビルドし直すとまた開けます。

## ブラウザで試す

サーバーを動かす Mac には、Xcode 27、Node 24、pnpm 10 が要ります。外へ公開するときは `cloudflared` も使います。足りないものは `make bootstrap` が確かめ、入れられるものを入れます。

```bash
make bootstrap  # 最初に一度だけ
make run        # この Mac の中だけで試す
make tunnel     # 外から開ける URL を出す
make previews PR_REPO=owner/name  # PR ごとの URL を用意する
```

`make previews` を使うときは、Mac アプリと同じワークフローのファイルを対象のリポジトリに置いておきます。

表示された URL を開くと、ブラウザから Simulator を操作できます。初期設定では、URL を知っている人は誰でも開けます。見る人を限るときは、[ログインの設定](Docs/Setup.md#ログインした人だけに見せるcloudflare-access)をしてください。

アプリの指定や環境変数は [Docs/Server.md](Docs/Server.md)、新しい Mac への構築、URL の固定、PR のコメントに出すボタンの設定は [Docs/Setup.md](Docs/Setup.md) にあります。

## 制限

Ajimi は Simulator を操作するために、Apple が公開していない仕組みを使っています。Xcode を更新すると動かなくなることがあります。

フォークからの PR は、ブラウザでは開けません。Mac アプリでは、開く前に毎回確認します。

## 開発する

| 場所 | 中身 |
|---|---|
| `Services/SimulatorAgent/` | Swift。Simulator の起動、画面（JPEG）、タッチ、キー入力 |
| `Services/SessionManager/` | Node（TypeScript をそのまま実行）。HTTP、セッションの状態、トンネル |
| `Apps/Web/` | React + TypeScript。参加者の画面と主催者の画面 |
| `Apps/Mac/` | SwiftUI の Mac アプリ。PR のビルドを受け取り、手元の Simulator で動かして窓の中に出す |
| `Apps/Sample/` | SwiftUI。push した変更が Web で触れることを見せるサンプルアプリ |
| `Packages/Protocol/` | 3 者が共有するメッセージの型 |

変更したら `make test` で型とテストを確かめます。Mac アプリのテストは `make test-mac` です。

- [Docs/Overview.md](Docs/Overview.md)：構成図と通信の流れ
- [Docs/Architecture.md](Docs/Architecture.md)：最初に書いた基本設計
- [Docs/adr/](Docs/adr/README.md)：設計判断の記録

AI エージェント向けのスキルは `.apm/skills/` にあり、`make setup` で使えるようになります。

## 同じ名前のライブラリ

iOS アプリに組み込むフィードバック用のライブラリ [nakajijapan/Ajimi](https://github.com/nakajijapan/Ajimi) とは、別のものです。

## ライセンス

[Apache License 2.0](LICENSE)。Copyright 2026 akidon0000
