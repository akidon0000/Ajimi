# Ajimi

<img src="Docs/images/app-icon.png" width="128" alt="Ajimi のアイコン。笑顔の木のスプーン">

Ajimi は、iOS アプリの PR をマージの前に試せる Mac アプリです。一覧から PR を選ぶと、そのアプリが Mac の中の iPhone（Simulator）で動きます。自分でビルドする必要はありません。名前は「味見」から取りました。

<img src="Docs/images/readme/window.png" alt="Ajimi の画面。左に iPhone と PR の一覧、中央に PR のアプリが動く iPhone、右にカメラや文字サイズの設定">

## できること

### PR を選ぶだけで動く

一覧の PR を押すと、ビルドを受け取って iPhone で開きます。

<img src="Docs/images/readme/open-pr.gif" width="680" alt="一覧で別の PR を選ぶと、小皿に味見のスプーンが出て、オレンジ色になったアプリに切り替わる">

### いくつもの端末で見くらべる

最大8台の iPhone や iPad を並べられます。端末ごとにダークモードや文字サイズを変えることも、同じ操作や設定をまとめて送ることもできます。

<img src="Docs/images/readme/multiple.png" alt="iPhone 3台と iPad 1台に同じアプリを並べた画面。2台はダークモード、うち1台は文字を大きくしている">

### アクセシビリティを確かめる

VoiceOver が読む順番と言葉、直したほうがよい所を、画面に重ねて表示します。

| 読み上げ順 | 見つかった問題 |
|---|---|
| <img src="Docs/images/readme/voiceover.png" alt="画面の部品に 1 から 6 の番号が付き、右に読み上げる言葉が並ぶ"> | <img src="Docs/images/readme/issues.png" alt="押せる範囲が小さいボタンへの警告と、直し方が右に出ている"> |

### ほかにできること

- 位置情報とカメラの映像を切り替えられます。
- スクリーンショットと録画をデスクトップに保存できます。

## 用意するもの

- macOS 15 以降の Mac（Apple シリコン）
- Xcode（App Store から無料で入手できます。十数 GB の空きが要ります）
- 試したいリポジトリを読める GitHub アカウント

Xcode や iOS の Simulator が無いときは、Ajimi が最初に開いたときに入れ方を案内します。

## 入れる

ダウンロードできる版は準備中です。今すぐ使うには、[ソースからビルド](Docs/Development.md)してください。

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

PR のアプリは、そのリポジトリの GitHub Actions がビルドします。リポジトリごとに一度だけ、次の設定をしてください。サーバーや秘密の値の登録は要りません。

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

非公開のリポジトリでは、push のたびに GitHub Actions の利用時間を消費します。

## 困ったとき

**「ビルドがまだありません」と出る**

GitHub Actions のビルドが終わるまで待ってください。終わっても変わらないときは、[リポジトリの設定](#自分のリポジトリで使う)ができているかを開発者に確かめてください。

**前は開けた PR が開けない**

ビルドは14日で消えます。GitHub の PR の画面から GitHub Actions を開き、ビルドし直してください。

**Xcode を更新したら動かなくなった**

Ajimi は Apple が公開していない仕組みを使っているため、Xcode の更新で動かなくなることがあります。[Issue](https://github.com/akidon0000/Ajimi/issues) で知らせてください。

## そのほか

- スマートフォンなどのブラウザから試すこともできます。サーバーとして動かし続ける Mac が別に要ります（[サーバーの動かし方](Docs/server/README.md)）。
- セキュリティの問題を見つけたときは、Issue に書かず、[非公開で知らせてください](.github/SECURITY.md)。
- Ajimi のコードを変えたい人は、[開発の手引き](Docs/Development.md)を読んでください。

## 仕組み

```mermaid
flowchart LR
  PR["PR に push"] --> Actions["GitHub Actions<br/>Simulator 用にビルド"]
  Actions --> Artifact["GitHub に保存<br/>（14日で消える）"]
  Artifact -- "ダウンロード" --> Ajimi
  subgraph Mac["自分の Mac"]
    Ajimi["Ajimi"] -- "アプリを入れて開く<br/>タップ、キー、設定" --> Sim["iOS Simulator"]
    Sim -- "画面" --> Ajimi
  end
```

1. **ビルド:** PR に push すると、GitHub Actions が Simulator 用のアプリをビルドし、`ajimi-app` という名前の成果物として GitHub に置きます。
2. **一覧:** Ajimi は GitHub から、開いている PR と成果物を読みます。最後のコミットのビルドがまだ無いときは、前のコミットのビルドを使い、一覧にそう表示します。
3. **起動:** PR を選ぶと、成果物をダウンロードし、チェックした Simulator に入れて開きます。
4. **表示と操作:** Ajimi は Simulator の画面を自分の窓に映し、クリックやキー入力を Simulator に送ります。この部分に、Apple が公開していない仕組みを使っています。

Mac アプリだけで使うときは、あいだにサーバーは入りません。ビルドは GitHub から直接受け取り、アプリは自分の Mac の中で動きます。入力した GitHub のトークンは、Mac のキーチェーンに保存します。

さらに詳しくは、[文書の目次](Docs/README.md)にあります。

## ライセンス

[Apache License 2.0](LICENSE)。Copyright 2026 akidon0000
