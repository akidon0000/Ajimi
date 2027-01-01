<div align="center">

<img src="Docs/images/app-icon.png" width="128" alt="Ajimi のアイコン。笑顔の木のスプーン">

# Ajimi-味見

**iOS アプリの PR を、マージの前に味見する**

[![最新版](https://img.shields.io/github/v/release/akidon0000/Ajimi?label=release&color=f9652b)](https://github.com/akidon0000/Ajimi/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/akidon0000/Ajimi/check.yml?branch=main&label=CI)](https://github.com/akidon0000/Ajimi/actions/workflows/check.yml?query=branch%3Amain)
[![macOS 15 以降](https://img.shields.io/badge/macOS-15%2B-lightgrey?logo=apple)](#mac-アプリに要るもの)
[![Xcode 27](https://img.shields.io/badge/Xcode-27-147EFB?logo=xcode&logoColor=white)](#mac-アプリに要るもの)
[![ライセンス](https://img.shields.io/github/license/akidon0000/Ajimi?color=blue)](LICENSE)

[ダウンロード](https://github.com/akidon0000/Ajimi/releases/latest) ・ [使い方](#はじめて使うとき) ・ [自分のリポジトリで使う](#自分のリポジトリで使う) ・ [仕組み](#仕組み) ・ [開発に参加する](Docs/Development.md)

<img src="Docs/images/readme/pr-to-browser.gif" width="820" alt="PR のコメントの「ブラウザで味見」を押すと、ブラウザの中で PR のアプリが動き、ログインして絵を描ける">

</div>

GitHub App を入れると、PR を出すたびにアプリがビルドされ、PR のコメントに「味見」のボタンが付きます。押すだけで、その PR のアプリを触れます。名前は「味見」から取りました。

- **ブラウザで味見:** アプリも Xcode も要りません。デザイナーや PM にも、そのまま見てもらえます。
- **Mac アプリで味見:** Mac を持つ開発者は、自分の Mac の中の iPhone（Simulator）で動かせます。

push すると新しいビルドに入れ替わり、マージするか閉じると、ボタンは「ごちそうさまでした」の札に変わります。

## 2つの使い方

PR のコメントにボタンを付けるには、動かし続ける Mac が1台要ります。Mac を用意せず、Mac アプリだけで使うこともできます。

| | PR のコメントから | Mac アプリだけ |
|---|---|---|
| 試し方 | コメントのボタンを押す | Mac アプリの一覧から PR を選ぶ |
| 試す人に要るもの | ブラウザ（Mac アプリで開くなら Mac と Xcode） | Mac と Xcode、GitHub アカウント |
| 用意するもの | ビルドの設定、サーバーにする Mac、GitHub App | ビルドの設定だけ |

用意のしかたは「[自分のリポジトリで使う](#自分のリポジトリで使う)」にあります。

## Mac アプリでできること

<img src="Docs/images/readme/window.png" alt="Ajimi の画面。左に iPhone と PR の一覧、中央に PR のアプリが動く iPhone、右にカメラや文字サイズの設定">

### PR を選ぶだけで動く

一覧の PR を押すと、ビルドを受け取って iPhone で開きます。

<img src="Docs/images/readme/open-pr.gif" width="680" alt="一覧で別の PR を選ぶと、小皿に味見のスプーンが出て、オレンジ色になったアプリに切り替わる">

### いくつもの端末で見くらべる

最大8台の iPhone や iPad を並べられます。ダークモードや文字サイズは、端末ごとに変えられます。

<img src="Docs/images/readme/multiple.png" alt="iPhone 3台と iPad 1台に同じアプリを並べた画面。2台はダークモード、うち1台は文字を大きくしている">

**操作を同期:** 1台を触ると、ほかの端末も同じように動きます。タップ、スワイプ、ボタン、文字入力、音量が対象です。画面の大きさが違っても、同じ位置を触ります。

<img src="Docs/images/readme/sync-input.gif" width="680" alt="「操作を同期」を入れて左の iPhone でログインし、笑顔の絵を描くと、右の iPhone にも同時に同じ絵が描かれる">

**設定を同期:** 入れると、選んでいる端末の設定にほかの端末が揃います。そのあとの変更も、全部に反映されます。ダークモード、文字サイズ、アクセシビリティ、位置情報、カメラ、音量が対象です。

<img src="Docs/images/readme/sync-settings.gif" width="820" alt="左の iPhone だけをダークモードにしてから「設定を同期」を入れると、右もダークモードになる。続けて文字サイズを上げると、両方の文字が大きくなる">

### アクセシビリティを確かめる

VoiceOver が読む順番と言葉、直したほうがよい所を、画面に重ねて表示します。

| 読み上げ順 | 見つかった問題 |
|---|---|
| <img src="Docs/images/readme/voiceover.png" alt="画面の部品に 1 から 6 の番号が付き、右に読み上げる言葉が並ぶ"> | <img src="Docs/images/readme/issues.png" alt="押せる範囲が小さいボタンへの警告と、直し方が右に出ている"> |

### ほかにできること

- 画面の上に、アプリの版、PR、ブランチ、コミットを表示します。押すと詳しい情報が出ます。右クリックか「端末」メニューで隠せます。
- 位置情報とカメラの映像を切り替えられます。
- スクリーンショットと録画をデスクトップに保存できます。

## Mac アプリに要るもの

- macOS 15 以降の Mac（Apple シリコン）
- Xcode（App Store から無料で入手できます。十数 GB の空きが要ります）
- 試したいリポジトリを読める GitHub アカウント

Xcode や iOS の Simulator が無いときは、Ajimi が最初に開いたときに入れ方を案内します。

## Mac アプリを入れる

1. [最新版のページ](https://github.com/akidon0000/Ajimi/releases/latest)から、`Ajimi-<版>.zip` をダウンロードします。
2. 開くと出てくる `Ajimi.app` を「アプリケーション」に移します。
3. Ajimi を開きます。インターネットから入れたアプリかを聞かれたら、「開く」を押します。

新しい版は自動では入りません。同じ手順で入れ替えてください。自分でビルドするときは[開発の手引き](Docs/Development.md)を見てください。

## はじめて使うとき

1. Ajimi を開きます。
2. GitHub にログインします。Ajimi の設定（⌘,）の「PR」で「トークンを作る…」を押し、できたトークンを貼り付けて保存します。`gh` コマンドでログイン済みの Mac では、この手順は要りません。
3. 左下の「開いている PR」の「+」を押し、リポジトリの名前（`owner/name`）か URL を入れて追加します。

PR のアプリは自分の Mac の中で動きます。信頼できるリポジトリだけを追加してください。

## PR を試す

| 1. iPhone にチェックを付ける | 2. PR を押す | 3. 触って試す |
|---|---|---|
| <img src="Docs/images/readme/step-device.png" alt="左の一覧で iPhone 17 Pro にチェックが付いている"> | <img src="Docs/images/readme/step-pr.png" alt="左下の「開いている PR」で、PR を1つ選んでいる"> | <img src="Docs/images/readme/step-touch.png" alt="アプリの中に、ドラッグで笑顔の絵を描いた"> |
| 左の一覧から選びます。8台まで選べます。 | 左下の「開いている PR」から選びます。チェックした iPhone すべてで開きます。 | クリックでタップ、ドラッグでスワイプになります。文字は Mac のキーボードで打てます。 |

マージされた PR と閉じられた PR は、一覧から自動で消えます。

よく使うキーは次のとおりです。

| キー | 動き |
|---|---|
| ⇧⌘R | 最新のビルドで開き直す |
| ⇧⌘H | ホーム画面に戻る |
| ⌘S | スクリーンショットを保存する |
| ⌥⌘R | 録画を始める、止める |
| ⌘+、⌘− | 文字サイズを変える |

## 自分のリポジトリで使う

PR のアプリは、そのリポジトリの GitHub Actions がビルドします。リポジトリごとに一度だけ、次の設定をしてください。Mac アプリだけで使うなら、4 までで終わりです。サーバーや秘密の値の登録は要りません。

**1. ワークフローを置く**

対象のリポジトリの直下で、次を実行します。

```bash
mkdir -p .github/workflows
curl -fsSL https://raw.githubusercontent.com/akidon0000/Ajimi/main/Tools/ajimi-workflow.yml -o .github/workflows/ajimi.yml
```

**2. プロジェクトに合わせて直す**

`.xcodeproj` か `.xcworkspace` がリポジトリの直下にあり、スキームがそれと同じ名前なら、直すところはありません。違うときは、`ajimi.yml` の次の2行を書き換えます。

```yaml
env:
  PROJECT_DIR: App      # .xcodeproj か .xcworkspace があるフォルダ
  SCHEME: "MyApp"       # ビルドするスキーム
```

| こんなとき | すること |
|---|---|
| スキームが見つからない | Xcode の Product > Scheme > Manage Schemes で「Shared」にチェックを付け、できたファイルをコミットする |
| CocoaPods や XcodeGen を使っている | `Build` の前に、`pod install` や `xcodegen` を実行する手順を足す |
| git に入れていない設定ファイルが要る | `Build` の前に、そのファイルを作る手順を足す |

**3. PR を出す**

この変更を PR にすると、その PR からビルドが始まります。GitHub の PR の画面で `Ajimi` のチェックが成功すれば完了です。すでに開いている PR は、この変更をマージしたあと、もう一度 push するとビルドされます。

**4. Ajimi に追加する**

Ajimi の左下の「開いている PR」の「+」から、リポジトリを追加します。試す人がそれぞれの Mac で行います。

**5. PR のコメントにボタンを付ける（GitHub App）**

<img src="Docs/images/readme/pr-comment.png" width="700" alt="ajimi-preview のコメント。「ブラウザで味見」「Mac アプリで味見」のボタン、ビルドしたコミット、期限、「ビルドし直す」のボタン">

ブラウザで動かすための Simulator を載せる、動かし続ける Mac が1台要ります。

1. その Mac に[サーバーを入れます](Docs/server/Setup.md)。
2. [外から開ける固定の URL を付け、見てよい人だけがログインできるようにします](Docs/server/Publish.md)。Cloudflare のアカウントとドメインが要ります。
3. `make previews PR_REPO=owner/name` で起動し、管理画面の「GitHub App を自動作成する」を押して、対象のリポジトリにインストールします。

次に PR を出したときから、ビルドが終わるとコメントが付きます。フォークからの PR には付きません。

非公開のリポジトリでは、push のたびに GitHub Actions の利用時間を消費します。

## 困ったとき

**「ビルドがまだありません」と出る**

GitHub Actions のビルドが終わるまで待ってください。終わっても変わらないときは、[リポジトリの設定](#自分のリポジトリで使う)ができているかを開発者に確かめてください。

**前は開けた PR が開けない**

ビルドは14日で消えます。GitHub の PR の画面から GitHub Actions を開き、ビルドし直してください。

**Xcode を更新したら動かなくなった**

Ajimi は Apple が公開していない仕組みを使っているため、Xcode の更新で動かなくなることがあります。[Issue](https://github.com/akidon0000/Ajimi/issues) で知らせてください。

## そのほか

- サーバーの使い方と設定は、[サーバーの動かし方](Docs/server/README.md)にあります。
- セキュリティの問題を見つけたときは、Issue に書かず、[非公開で知らせてください](.github/SECURITY.md)。
- Ajimi のコードを変えたい人は、[開発の手引き](Docs/Development.md)を読んでください。

## 仕組み

```mermaid
flowchart LR
  PR["PR に push"] --> Actions["GitHub Actions<br/>Simulator 用にビルド"]
  Actions --> Artifact["GitHub に保存<br/>（14日で消える）"]
  Artifact -- "ダウンロード" --> Ajimi
  Artifact -- "ダウンロード" --> Server
  subgraph Mac["自分の Mac"]
    Ajimi["Ajimi"] -- "アプリを入れて開く<br/>タップ、キー、設定" --> Sim["iOS Simulator"]
    Sim -- "画面" --> Ajimi
  end
  subgraph Host["サーバーにする Mac（コメントから試すとき）"]
    Server["サーバー"] <-- "画面と操作" --> Sim2["iOS Simulator"]
  end
  Server -- "GitHub App で<br/>コメントを付ける" --> Comment["PR のコメント"]
  Server <-- "画面と操作" --> Browser["ブラウザ"]
```

1. **ビルド:** PR に push すると、GitHub Actions が Simulator 用のアプリをビルドし、`ajimi-app` という名前の成果物として GitHub に置きます。
2. **一覧:** Ajimi は GitHub から、開いている PR と成果物を読みます。最後のコミットのビルドがまだ無いときは、前のコミットのビルドを使い、一覧にそう表示します。
3. **起動:** PR を選ぶと、成果物をダウンロードし、チェックした Simulator に入れて開きます。
4. **表示と操作:** Ajimi は Simulator の画面を自分の窓に映し、クリックやキー入力を Simulator に送ります。この部分に、Apple が公開していない仕組みを使っています。

PR のコメントから試すときは、サーバーが同じ成果物を受け取り、自分の Simulator で動かして、画面をブラウザに送ります。使い終わった端末は、次の人に渡す前に消去します。

Mac アプリだけで使うときは、あいだにサーバーは入りません。ビルドは GitHub から直接受け取り、アプリは自分の Mac の中で動きます。入力した GitHub のトークンは、Mac のキーチェーンに保存します。

さらに詳しくは、[文書の目次](Docs/README.md)にあります。

## ライセンス

[Apache License 2.0](LICENSE)。Copyright 2026 akidon0000
