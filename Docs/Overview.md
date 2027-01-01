# 実装の全体像

- 読み手: このリポジトリで実装・運用する人、エージェント
- 目的: 今の実装が、どの部品でどうつながり、セッションがどう進むかを 1 か所で示す。設計の意図は [Architecture.md](Architecture.md)、判断の理由は [ADR](adr/README.md)

## 構成

```mermaid
flowchart LR
  subgraph Browser["ブラウザ（参加者・主催者）"]
    Web["Web クライアント<br/>React + TS<br/>Canvas に描画、タッチ・キーを送信"]
  end

  subgraph Mac["Mac（自宅の Mac mini）"]
    SM["Session Manager<br/>Node<br/>HTTP / WebSocket / セッション状態"]
    Agent["sim-agent<br/>Swift<br/>127.0.0.1 の WebSocket"]
    Bridge["SimBridge（Objective-C）<br/>CoreSimulator の非公開 API"]
    Sim["iOS Simulator<br/>専用端末 WebIOSSim"]
    CF["cloudflared<br/>クイックトンネル"]
  end

  Web -- "HTTPS / WSS（映像は WebRTC に切り替わる。UDP）" --> CF
  CF -- "HTTP / WS" --> SM
  SM -- "WS（JSON、JPEG、H.264）" --> Agent
  Agent --> Bridge
  Bridge -- "IOSurface（画面）<br/>dtuhidd（タッチ・キー）" --> Sim
```

| 部品 | 場所 | 受け持ち | 判断 |
|---|---|---|---|
| Web クライアント | `Apps/Web/` | 画面の表示、操作の送信、主催者の管理画面 | — |
| Session Manager | `Services/SessionManager/` | セッションの作成・状態・終了、URL とトークン、トンネルの起動、静的ファイルの配信 | [0004](adr/0004-split-agent-and-session-manager.md) |
| sim-agent | `Services/SimulatorAgent/` | 端末の起動、アプリの導入、画面を JPEG にして送る、入力の注入 | [0004](adr/0004-split-agent-and-session-manager.md)、[0005](adr/0005-stream-jpeg-over-websocket-first.md) |
| SimBridge | `Services/SimulatorAgent/Sources/SimBridge/` | 画面の取得（IOSurface）、タッチ・キーの注入（dtuhidd）、アクセシビリティ | [0006](adr/0006-vendor-the-simulator-bridge.md) |
| Mac アプリ | `Apps/Mac/` | `hidouzo://` のリンクから PR の `.app` を受け取り、手元の Simulator で動かして、窓の中に画面を出す | [0032](adr/0032-open-pr-builds-on-the-local-simulator.md)、[0033](adr/0033-show-the-simulator-inside-the-mac-app.md) |
| cloudflared | Homebrew で入れる | `TUNNEL=1` のとき、https の公開 URL を作る | [0010](adr/0010-publish-with-cloudflare-quick-tunnel.md) |

ファイルの分け方は次のとおり。

| 部品 | ファイル | 受け持ち |
|---|---|---|
| Session Manager | `main.ts` | 部品の組み立てと起動の順番 |
| | `config.ts` | 環境変数の読み込み。値だけを持つ |
| | `createLocalHost.ts` | 設定から、この Mac の端末を組み立てる |
| | `errors.ts`、`files.ts` | 利用者に返すエラー、途中で落ちても壊れない保存 |
| | `http.ts` | HTTP と WebSocket の受け口。誰が呼べるかを確かめて振り分ける |
| | `routes.ts`、`router.ts` | API の一覧と、URL との照合。「誰でも」「ログイン」「管理者」の別は一覧の `access` に書く |
| | `httpMessages.ts`、`webFiles.ts` | 要求の読み取りと応答、Web クライアントのファイル |
| | `sessions.ts` | セッションの状態とタイマー |
| | `waitingList.ts` | 端末を待つ人の列（ADR 0014） |
| | `viewers.ts`、`viewerMessages.ts` | 見ている人への配信（JPEG と WebRTC）と、届いた入力の検証 |
| | `lease.ts` | 借りた端末と、端末を載せる Mac の型 |
| | `fleet.ts`、`balance.ts` | Mac の一覧と、貸す Mac の選択 |
| | `localHost.ts` | 同じ Mac の端末。sim-agent と WebRTC の送信を束ねる |
| | `deviceLocks.ts` | 同じ Mac の別のプロセスと、端末やポートが重ならないようにする |
| | `fileLock.ts` | 番号を書いたファイルでの排他。端末とアプリの更新で使う |
| | `latestFrame.ts` | 遅い相手に、途中の画面を捨てて最後の 1 枚を届ける |
| | `machine.ts` | CPU、メモリ、電池の状態の読み取り |
| | `buildWorkspace.ts`、`appBuilder.ts` | ブランチの取得とビルド。`make app` と PR プレビューが使う |
| | `updateApp.ts` | `make app`。ビルドして、端末に入れるアプリを切り替える |
| | `appStore.ts` | ビルドしたアプリの置き場と、今どのアプリを入れるか |
| | `previews.ts`、`prService.ts` | PR ごとの自動ビルドと `.app` の保管、Webhook 反映、`/pr/<番号>` からの割り当て |
| | `previewMessages.ts` | PR のコメント、Check Run、画面に出す文言 |
| | `macApps.ts` | Mac アプリに渡す 1 回限りの鍵と zip（ADR 0032） |
| | `access.ts` | Cloudflare Access のログインの確認（ADR 0030） |
| | `github/` | GitHub とのやり取り。`connect.ts` が、GitHub App（`appPullRequests.ts`）と `gh`（`ghPullRequests.ts`）を選ぶ。資格情報、App の作成、REST API、Webhook の署名検証もここ |
| | `hostGateway.ts`、`remoteHost.ts`、`hostRegistry.ts` | 別の Mac からの接続、命令と報告、登録と鍵 |
| | `join.ts`、`hostLink.ts` | `make join` の側。受付につなぎ、命令どおりに端末を貸す |
| | `slots.ts` | 端末の状態。返却された端末の消去と準備、貸し出し |
| | `agent.ts` | sim-agent の起動と接続 |
| | `tunnel.ts` | cloudflared の起動と、つながるまでの待ち |
| sim-agent | `Server.swift` | Session Manager との WebSocket |
| | `DevicePreparer.swift` | 端末の消去、起動、アプリの導入、落ち着くまでの待ち |
| | `Session.swift` | アプリの起動、画面と入力の開始と停止 |
| | `DeviceCatalog.swift` | 専用端末の作成、英語キーボードの設定 |
| | `FrameStream.swift` | 画面の間引きと JPEG |
| | `InputInjector.swift` | タッチ、ボタン、キー、文字入力 |

## 複数の Mac

端末は、受付（`make tunnel`）の Mac だけでなく、`make join` で参加した Mac にも載る（[ADR 0024](adr/0024-balance-by-load-across-macs.md)、[0025](adr/0025-hosts-connect-out-to-the-server.md)）。

```mermaid
flowchart LR
  P["参加者のブラウザ"]
  subgraph S["受付の Mac（make tunnel）"]
    SM["sessions.ts<br/>セッションの状態"] --> FL["fleet.ts / balance.ts<br/>貸す Mac を選ぶ"]
    FL --> LH["localHost.ts<br/>この Mac の端末"]
    FL --> RH["remoteHost.ts<br/>別の Mac の写し"]
  end
  subgraph M["別の Mac（make join）"]
    HL["hostLink.ts"] --> LH2["localHost.ts<br/>この Mac の端末"]
  end
  P -- "操作・取り決め・JPEG" --> SM
  HL -- "wss でつなぎに行く" --> RH
  LH2 -. "映像（WebRTC）は直接" .-> P
  LH -. "映像（WebRTC）" .-> P
```

- セッションは、端末がどの Mac にあるかを知らない。`lease.ts` の `Lease` を借りて使う。
- 受付は、命令に番号を付ける。Mac が「ここまで処理した」と返すまで、その端末を空きとみなさない。古い報告で同じ端末を 2 人に貸さないため。
- 接続が切れたら、新しい割り当てをすぐ止める。60 秒以内に戻ればセッションは続く。

## 文字入力

参加者の日本語は、参加者の端末の IME で確定させてから送る。端末のキーボードは英語だけにしてあり、変換は端末側で起きない（[0009](adr/0009-type-ascii-with-hid-and-insert-other-text-via-accessibility.md)）。

```mermaid
flowchart LR
  IME["参加者の IME で確定"] --> TI["textInput「wifi Test 日本語」"]
  TI --> Split{"1 文字ずつ<br/>HID のキーにあるか"}
  Split -- "ある（英数字・記号）" --> HID["HID のキーで打つ<br/>英語キーボードなので変換されない"]
  Split -- "無い（日本語など）" --> AX["まとめて、編集中の欄の値の末尾に<br/>アクセシビリティで書き足す"]
```

日本語はカーソルの位置ではなく欄の末尾に入る。Spotlight などシステムの画面では入らない。

## セッションの流れ

```mermaid
sequenceDiagram
  autonumber
  actor Host as 主催者
  actor Guest as 参加者
  participant SM as Session Manager
  participant AG as sim-agent
  participant SIM as iOS Simulator

  SM->>AG: prepare（端末ごとに、起動時と返却のたび）
  AG->>SIM: erase、boot、install、落ち着くまで待つ
  AG-->>SM: prepared（ここで貸せるようになる）
  Host->>SM: POST /api/sessions（管理トークン）
  SM->>AG: start（appPath / bundleId）
  SM-->>Host: セッション URL（/s/<ID>）
  AG->>SIM: launch
  AG-->>SM: ready
  Host->>Guest: URL を共有
  Guest->>SM: WebSocket /ws/<ID>
  SM-->>Guest: 状態、画面の大きさ、最新の JPEG
  loop 画面が変わるたび（最大 30fps）
    SIM-->>AG: フレーム（IOSurface）
    AG-->>SM: JPEG（バイナリ）
    SM-->>Guest: JPEG（遅いブラウザには送らず捨てる）
  end
  Guest->>SM: touch / key / button（正規化座標）
  SM->>AG: 入力イベント
  AG->>SIM: dtuhidd へ注入
  Host->>SM: DELETE /api/sessions/<ID>
  SM->>AG: stop、続けて prepare（端末を消去して準備）
```

## セッションの状態

```mermaid
stateDiagram-v2
  [*] --> CREATED
  CREATED --> STARTING: Agent に start を送った
  STARTING --> READY: Agent が ready
  READY --> CONNECTED: 参加者がつないだ
  CONNECTED --> DISCONNECTED: 参加者が 0 人になった
  DISCONNECTED --> CONNECTED: つなぎ直した
  DISCONNECTED --> TERMINATED: 無人のまま IDLE_SECONDS 経過
  READY --> TERMINATED: 終了、または TTL
  CONNECTED --> TERMINATED: 終了、または TTL
  CREATED --> FAILED
  STARTING --> FAILED: 端末や Agent のエラー
  STARTING --> FAILED: 90 秒たっても起動しない
  READY --> TERMINATED: 参加者が 60 秒いない
  READY --> FAILED: Agent との接続が切れた
  CONNECTED --> FAILED: Agent との接続が切れた
  TERMINATED --> [*]
  FAILED --> [*]
```

入力は `CONNECTED` のときだけ Agent へ渡す。終了・失敗したセッションには、ブラウザも WebSocket をつなぎ直さない。

## 端末の状態

端末の状態は、セッションとは別に `slots.ts` が持つ（[ADR 0023](adr/0023-erase-and-prewarm-devices.md)）。貸すのは `AVAILABLE` だけ。

```mermaid
stateDiagram-v2
  [*] --> RESETTING: Session Manager の起動
  RESETTING --> PREPARING: 順番が来た（同時に 1 台）
  PREPARING --> AVAILABLE: 消去・起動・導入が済み、CPU が落ち着いた
  PREPARING --> RESETTING: 失敗、または 300 秒の時間切れ
  PREPARING --> BROKEN: 3 回続けて失敗
  AVAILABLE --> IN_USE: セッションに貸した
  IN_USE --> RESETTING: セッションが終了、または失敗
  AVAILABLE --> RESETTING: Agent との接続が切れた
  BROKEN --> RESETTING: POST /api/hosts/〈Mac〉/slots/〈番号〉/retry
```

## 通信の中身

| 経路 | 形 | 中身 |
|---|---|---|
| ブラウザ → Manager | テキスト（JSON） | `touch`（tap / touchStart / touchMove / touchEnd / swipe）、`keyDown` / `keyUp`、`textInput`、`button`。座標は 0〜1 の正規化座標 |
| Manager → ブラウザ | テキスト（JSON） | `session`（状態）、`screen`（画素の大きさ）、`error` |
| Manager → ブラウザ | バイナリ | 画面の JPEG 1 枚（WebRTC の映像が流れている閲覧者には送らない） |
| ブラウザ ↔ Manager | テキスト（JSON） | WebRTC の取り決め。ブラウザ → Manager は `rtcStart` / `rtcStop` / `answer` / `candidate`、Manager → ブラウザは `offer` / `candidate` / `rtc`（`connected` か `failed`）。映像は H.264 の WebRTC で、10 秒以内に流れなければ JPEG のまま（ADR 0020） |
| Manager ↔ Agent | 上と同じ | Agent 側は `prepare` / `start` / `stop` / `video` / `keyframe` を受け、`prepared` / `prepareFailed` / `status` / `ready` / `screen` / `error` を返す。バイナリは 1 バイト目が種類（0 = JPEG、1 = H.264）。H.264 は `video` で有効にした間だけ出る |

型の正本は `Packages/Protocol/src/index.ts`。Agent 側の実装は `Services/SimulatorAgent/Sources/sim-agent/InputInjector.swift`。

## 守っているもの（セキュリティ）

```mermaid
flowchart TB
  A["管理 API（/api/*）"] -->|"Authorization: Bearer 管理トークン"| B["Session Manager"]
  C["参加者の WebSocket（/ws/ID）"] -->|"推測できない 128bit の ID を URL に含める"| B
  B -->|"127.0.0.1 のみ"| D["sim-agent"]
```

- 管理トークンは起動のたびに作り、起動時に端末へ出す。
- セッション ID は 128bit の乱数。終了したセッションには入れない。
- 別の Mac は、参加用トークンで一度だけ登録し、以後は Mac ごとの鍵でつなぐ。受付には鍵のハッシュだけを置く。トークンは `.data/hosts.json`（本人だけが読める）にあり、ログには出さない。
- Agent は 127.0.0.1 でしか待たないので、外からは Manager 経由でしか届かない。
- 詳しい判断は [ADR 0007](adr/0007-protect-sessions-with-unguessable-url-and-admin-token.md)。
