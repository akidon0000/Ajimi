# Web-based iOS Simulator 基本設計書（Version 0.1）

- 読み手: このプロジェクトを実装する人、エージェント
- 目的: 何を作るか、どう分けるか、最初に何を確かめるかを示す
- ステータス: Draft
- 対象アプリ: 任意の iOS アプリ（Simulator 向けにビルドしたもの）
- 初期実行環境: 自宅 Mac mini
- 将来目標: 最大 100 台規模の同時利用

## 1. プロジェクト概要

### 1.1 背景・目的

デモや商談などで、相手に iOS アプリを実際に操作してもらうと、製品理解が進む。ただし、アプリのインストールや開発環境の構築が障壁になる。

Mac 上で iOS Simulator を動かし、その画面と操作を Web ブラウザ経由で提供する。相手は専用アプリを入れず、共有された URL を開くだけで iOS アプリを操作できる。

### 1.2 プロダクトビジョン

URL を開くだけで、誰でも iOS アプリを実際の端末のように操作できる。

### 1.3 最終的なユーザー体験

1. 主催者がデモセッションを作成する。
2. システムが iOS Simulator を起動する。
3. 参加者に専用 URL を共有する。
4. 参加者がブラウザで URL を開く。
5. iOS アプリの画面がリアルタイムで表示される。
6. 参加者がタップ・スワイプ・文字入力を行う。
7. 操作が iOS Simulator にリアルタイムで反映される。
8. デモ終了後、セッションを終了する。

## 2. スコープ

### 2.1 初期開発の対象

- Mac mini 上での iOS Simulator 実行
- 対象 iOS アプリの Simulator 向けビルドの読み込み
- Simulator のプログラムによる制御
- Simulator 画面のリアルタイム取得
- WebRTC による映像配信
- Web ブラウザからのタッチ、スワイプ、キーボード入力
- Cloudflare 経由の外部アクセス
- デモセッションの作成・終了
- URL によるデモ環境の共有

### 2.2 初期開発の対象外（将来の拡張）

- 100 台規模の同時接続
- 複数 Mac mini の管理
- 高度な負荷分散
- 録画防止、スクリーンショット防止
- 高度なセキュリティ対策
- 商用レベルの監視・運用基盤
- Android アプリへの対応

## 3. システムアーキテクチャ

### 3.1 全体構成

```text
                  Internet
                     |
          +----------------------+
          |     Cloudflare       |
          |  - Web Hosting       |
          |  - Tunnel            |
          |  - Signaling         |
          +----------------------+
                     |
             HTTPS / WebSocket
                     |
          +----------------------+
          |   Mac mini Host      |
          |  +----------------+  |
          |  | Session Manager|  |
          |  +----------------+  |
          |  | Simulator Agent|  |
          |  +----------------+  |
          |  | CoreSimulator  |  |
          |  +----------------+  |
          |  | iOS App        |  |
          |  +----------------+  |
          +----------------------+
                     |
               WebRTC Media
                     |
          +----------------------+
          |   Web Browser        |
          |  - Video Rendering   |
          |  - Touch / Swipe     |
          |  - Keyboard Input    |
          +----------------------+
```

WebRTC のメディア経路は、初期段階では P2P を基本にする。NAT 越えが必要なら STUN/TURN を使う。多人数配信では SFU の導入を検討する。

### 3.2 コンポーネント

| 名前 | 役割 | 想定技術 |
|---|---|---|
| Web Client | 参加者が使うブラウザ画面。接続、映像表示、タップ・スワイプ・キーボード入力、接続状態表示、終了表示 | React、TypeScript、WebRTC、HTML Canvas |
| Session Manager | セッションのライフサイクル管理。作成、ID 発行、接続 URL 発行、Agent との紐付け、状態管理、終了、タイムアウト | 初期は Agent と同一プロセスまたは同一ホストでよい。将来は独立サービスに分ける |
| Simulator Agent | iOS Simulator を制御するネイティブエージェント | Swift、CoreSimulator、simctl、必要に応じて idb / FBSimulatorControl |
| iOS Simulator | 対象 iOS アプリの実行環境 | Xcode、CoreSimulator、Simulator Runtime、Simulator 向けビルド（.app） |
| RTC Communication | 映像と操作イベントのリアルタイム通信 | WebRTC（Video Track、DataChannel、ICE、STUN/TURN） |
| Cloudflare | インターネット経由のアクセス基盤 | Tunnel、Workers、Durable Objects、Realtime SFU（将来）、TURN |

Simulator Agent の主な機能は次のとおり。Web ブラウザや Cloudflare の実装に依存しない設計にする。

1. Simulator の起動・停止
2. デバイス状態の取得
3. 対象アプリのインストールと起動
4. Simulator 画面の取得
5. タッチ、スワイプ、キーボード入力の注入
6. 映像配信処理
7. セッション状態の通知

Simulator.app の GUI への依存はできる限り減らし、プログラムから起動・操作できる構成を目指す。画面取得と入力注入の方式は、技術検証で確定する。

Cloudflare の初期構成は、Web アプリの公開、HTTPS、WebSocket によるシグナリング、セッション管理。WebRTC のメディア通信は Tunnel と独立して設計する。

## 4. 通信設計

### 4.1 映像配信フロー

iOS Simulator → Screen Capture → Video Encoder → WebRTC Video Track → Internet → Browser → Video Rendering

- リアルタイム、低遅延
- 解像度変更への対応、フレームレート調整
- 切断時の再接続
- 初期目標は 30fps、解像度は iPhone 相当。数値は PoC で測って確定する
- コーデックは H.264 などを検証する

### 4.2 操作イベント通信

ブラウザで取ったタッチイベントを DataChannel で送り、Simulator Agent が受けて注入する。

```json
{
  "type": "touch",
  "action": "tap",
  "x": 0.5,
  "y": 0.4,
  "timestamp": 1730000000000
}
```

座標は画面サイズに依存しない 0.0〜1.0 の正規化座標にする。

| イベント | 説明 |
|---|---|
| tap | タップ |
| touchStart | タッチ開始 |
| touchMove | タッチ移動 |
| touchEnd | タッチ終了 |
| swipe | スワイプ |
| keyDown | キー押下 |
| keyUp | キー解放 |
| textInput | 文字入力 |

iOS への入力注入の方法は、CoreSimulator 関連 API などを調べて確定する。

### 4.3 シグナリング

初期構成では Cloudflare 経由の WebSocket を使う。やり取りするのは、セッション ID、SDP Offer / Answer、ICE Candidate、接続状態、セッション終了通知。シグナリングと、映像・操作の通信は独立させる。

## 5. セッション管理

### 5.1 状態

```text
CREATED → STARTING → READY → CONNECTED → DISCONNECTED → TERMINATED
```

異常終了では FAILED に遷移できるようにする。

### 5.2 ライフサイクル

1. 主催者がセッションを作成する。
2. Session Manager がセッション ID を発行する。
3. Simulator Agent が Simulator を起動する。
4. 対象アプリをインストールして起動する。
5. セッションを READY にする。
6. 接続 URL を主催者に返す。
7. 参加者がアクセスする。
8. WebRTC 接続を確立する。
9. 参加者が操作する。
10. セッションを終了する。
11. Simulator を停止、または初期状態に戻す。

## 6. 非機能要件

- パフォーマンス: 30fps を初期目標にする。タッチの応答遅延を最小にする。映像品質と帯域のバランスを調整できる。切断から復旧できる。
- 拡張性: 初期は 1 台の Mac mini で 1 セッション。セッション管理、Simulator 管理、映像配信、Web クライアントを分離する。Simulator Agent はホスト単位で管理できる設計にする。
- セキュリティ: プロトタイプ段階では最低限にする。セッションごとの接続 URL、推測困難なセッション ID、HTTPS、終了後のアクセス無効化。

## 7. ロードマップ

| Phase | 目的 | 主なタスク | 完了条件 |
|---|---|---|---|
| 0 技術調査 | Simulator をプログラムから制御する方法を確立する | CoreSimulator、SimulatorKit、simctl、idb、FBSimulatorControl、Baguette、sim-remote の調査。対象アプリの Simulator 向けビルド確認 | 技術選定資料と PoC 実装方針 |
| 1 Simulator Agent PoC | Mac mini 上で対象アプリをプログラムから制御する | 起動・停止、アプリ起動、画面キャプチャ、タップ、スワイプ、キーボード入力 | GUI 操作に依存せず、基本操作を実行できる |
| 2 WebRTC PoC | ブラウザと Simulator をリアルタイム接続する | WebRTC 接続、映像配信、DataChannel、タッチ送信、入力反映 | 別 PC のブラウザから対象アプリを操作できる |
| 3 Cloudflare 統合 | 外部ネットワークから使えるようにする | Tunnel、Web アプリ公開、WebSocket シグナリング、セッション管理、URL 発行 | 自宅以外のネットワークから URL を開いて操作できる |
| 4 デモ利用向け改善 | 主催者が簡単に使えるようにする | 作成画面、URL 共有、待機画面、接続状態表示、終了、Simulator 初期化、エラー処理 | 特別な技術知識なしでデモを始められる |
| 5 スケール対応（将来） | 100 台規模の同時利用に対応する | 複数 Mac mini 管理、Simulator プール、割り当て、負荷分散、SFU、自動スケーリング、監視・ログ | — |

## 8. 初期ディレクトリ構成案

最初の実装（PoC）のあとの構成。実際の中身は [Development.md](Development.md) を見る。フォルダ名は [ADR 0003](adr/0003-name-folders-in-upper-camel-case.md) に従い、大文字で始める。

```text
ajimi/
├── Apps/
│   └── Web/                 # React + TypeScript
├── Services/
│   ├── SimulatorAgent/      # Swift Package
│   └── SessionManager/
├── Packages/
│   └── Protocol/            # イベントのスキーマ
├── Infrastructure/
│   └── Cloudflare/
└── Docs/
```

## 9. 技術的リスク・未決事項

| 項目 | リスク | 対応方針 |
|---|---|---|
| Simulator 画面取得 | API の制約、実装難度 | 既存 OSS を調べる |
| タッチ操作の注入 | Private API への依存 | idb などで検証する |
| macOS 互換性 | Xcode 更新で壊れる | バージョンを固定する |
| WebRTC 接続 | NAT、Firewall | ICE/STUN/TURN |
| 映像遅延 | エンコード、通信負荷 | 実測して最適化する |
| Simulator 起動 | 起動時間、リソース | 起動時間を測る |
| 同時接続 | 将来のリソース不足 | Agent と Session を分離する |

最優先で確かめること:

1. CoreSimulator から、GUI に依存せず画面を取得できるか
2. プログラムからタッチイベントを注入できるか
3. Simulator の画面を低遅延で WebRTC 配信できるか
4. Mac mini 上で安定して連続動作できるか

## 10. 最初のマイルストーン

Mac mini 上の iOS Simulator（対象アプリ入り）を、別 PC の Web ブラウザからリアルタイムに操作できる状態にする。

- [ ] 対象アプリの Simulator 向けビルドが起動する
- [ ] Simulator の画面がブラウザに表示される
- [ ] ブラウザからタップできる
- [ ] ブラウザからスワイプできる
- [ ] ブラウザから文字入力できる
- [ ] 操作結果がリアルタイムに画面へ反映される
- [ ] 別ネットワークから接続できる

## 11. 設計方針

iOS Simulator そのものは作らず、Apple の CoreSimulator を実行基盤にする。独自に作るのは、Simulator を遠隔制御する Simulator Agent と、WebRTC による映像・操作の通信。

初期は 1 台の Mac mini で動くシンプルな構成にし、その後、複数ホスト・複数 Simulator を管理できる構成へ広げる。最優先は、ブラウザから実際に iOS アプリを操作できる PoC を完成させること。
