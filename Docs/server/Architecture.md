# サーバーの構成

- 読み手: ブラウザで Simulator を操作するサーバーを直す人、エージェント
- 目的: どの部品がどうつながり、セッションがどう進むかを 1 か所で示す。判断の理由は [ADR](../adr/README.md)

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
| Session Manager | `Services/SessionManager/` | セッションの作成・状態・終了、URL とトークン、トンネルの起動、静的ファイルの配信 | [0004](../adr/server/0004-split-agent-and-session-manager.md) |
| sim-agent | `Services/SimulatorAgent/` | 端末の起動、アプリの導入、画面を JPEG にして送る、入力の注入 | [0004](../adr/server/0004-split-agent-and-session-manager.md)、[0020](../adr/server/0020-send-video-over-webrtc.md) |
| SimBridge | `Services/SimulatorAgent/Sources/SimBridge/` | 画面の取得（IOSurface）、タッチ・キーの注入（dtuhidd）、アクセシビリティ | [0006](../adr/server/0006-vendor-the-simulator-bridge.md) |
| Mac アプリ | `Apps/Mac/` | `ajimi://` のリンクか GitHub から PR の `.app` を受け取り、手元の Simulator で動かして、窓の中に画面を出す | [0032](../adr/app/0032-open-pr-builds-on-the-local-simulator.md)、[0037](../adr/app/0037-bring-axsimulator-into-the-mac-app.md)、[0038](../adr/app/0038-hand-over-pr-builds-through-github.md)、[0036](../adr/app/0036-show-a-filling-dish-while-opening.md) |
| cloudflared | Homebrew で入れる | `TUNNEL=1` のとき、https の公開 URL を作る | [0010](../adr/server/0010-publish-with-cloudflare-quick-tunnel.md) |

ファイルの分け方は次のとおり。

| 部品 | ファイル | 受け持ち |
|---|---|---|
| Session Manager（入口） | `main.ts` | 受付の組み立てと起動の順番 |
| | `join.ts` | `make join`。別の Mac の端末を受付に貸す |
| | `updateApp.ts` | `make app`。ビルドして、端末に入れるアプリを切り替える |
| | `config.ts`、`createLocalHost.ts` | 環境変数の読み込み（値だけ）と、そこからのこの Mac の端末の組み立て |
| `http/` | `http.ts` | HTTP と WebSocket の受け口。誰が呼べるかを確かめて振り分ける |
| | `routes.ts`、`router.ts` | API の一覧と、URL との照合。「誰でも」「ログイン」「管理者」の別は一覧の `access` に書く |
| | `httpMessages.ts`、`webFiles.ts`、`manifestPage.ts` | 要求の読み取りと応答、Web クライアントのファイル、GitHub App を作ったあとのページ |
| | `access.ts` | Cloudflare Access のログインの確認（ADR 0030） |
| | `tunnel.ts` | cloudflared の起動と、つながるまでの待ち |
| `sessions/` | `sessions.ts` | セッションの状態とタイマー |
| | `waitingList.ts` | 端末を待つ人の列（ADR 0014） |
| | `viewers.ts`、`viewerMessages.ts` | 見ている人への配信（JPEG と WebRTC）と、届いた入力の検証 |
| | `ice.ts`、`stats.ts`、`usage.ts` | STUN と TURN の取得（ADR 0020）、訪問と利用の集計（ADR 0021）、人ごとの利用時間と上限（ADR 0043） |
| `hosts/` | `lease.ts` | 借りた端末と、端末を載せる Mac の型 |
| | `fleet.ts`、`balance.ts` | Mac の一覧と、貸す Mac の選択 |
| | `localHost.ts`、`slots.ts` | 同じ Mac の端末。状態、消去と準備、貸し出し |
| | `agent.ts`、`frames.ts`、`peer.ts` | sim-agent の起動と接続、届いた画面の解析、WebRTC の送信 |
| | `hostGateway.ts`、`remoteHost.ts`、`hostRegistry.ts` | 別の Mac からの接続、命令と報告、登録と鍵 |
| | `hostLink.ts`、`hostProtocol.ts` | 貸す側の Mac から受付への接続と、両者の取り決め |
| | `deviceLocks.ts`、`machine.ts` | 別のプロセスと端末やポートが重ならないための排他、CPU・メモリ・電池の状態 |
| `previews/` | `previews.ts`、`receiveBuild.ts`、`prService.ts` | GitHub Actions がビルドした PR の `.app` の受け取りと保管、Webhook 反映、`/pr/<番号>` からの割り当て |
| | `previewMessages.ts` | PR のコメント、Check Run、画面に出す文言 |
| | `macApps.ts` | Mac アプリに渡す 1 回限りの鍵と zip（ADR 0032） |
| `apps/` | `buildWorkspace.ts`、`appBuilder.ts` | ブランチの取得とビルド。`make app` が使う |
| | `appStore.ts` | ビルドしたアプリの置き場と、今どのアプリを入れるか |
| `github/` | `connect.ts` など | GitHub とのやり取り。GitHub App（`appPullRequests.ts`）と `gh`（`ghPullRequests.ts`）を選ぶ。資格情報、App の作成、REST API、Webhook の署名検証 |
| `shared/` | `errors.ts`、`files.ts` | 利用者に返すエラー、途中で落ちても壊れない保存 |
| | `fileLock.ts`、`latestFrame.ts` | 番号を書いたファイルでの排他、遅い相手に最後の 1 枚だけを届ける送信 |
| sim-agent | `Server.swift` | Session Manager との WebSocket |
| | `DevicePreparer.swift` | 端末の消去、起動、アプリの導入、落ち着くまでの待ち |
| | `Session.swift` | アプリの起動、画面と入力の開始と停止 |
| | `DeviceCatalog.swift` | 専用端末の作成、英語キーボードの設定 |
| | `FrameStream.swift` | 画面の間引きと JPEG |
| | `InputInjector.swift` | タッチ、ボタン、キー、文字入力 |

Session Manager のフォルダの間は、次の向きにだけ依存する（[ADR 0034](../adr/server/0034-separate-session-manager-by-responsibility.md)）。`test/architecture.test.ts` が確かめる。`shared/` はどこからでも使い、入口はどれでも使う。

```mermaid
flowchart LR
  IN["入口"] --> HTTP["http/"]
  HTTP --> PV["previews/"]
  HTTP --> SE["sessions/"]
  HTTP --> GH["github/"]
  HTTP --> HO["hosts/"]
  PV --> SE
  PV --> GH
  PV --> AP["apps/"]
  SE --> HO
```

## 複数の Mac

端末は、受付（`make tunnel`）の Mac だけでなく、`make join` で参加した Mac にも載る（[ADR 0024](../adr/server/0024-balance-by-load-across-macs.md)、[0025](../adr/server/0025-hosts-connect-out-to-the-server.md)）。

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

参加者の日本語は、参加者の端末の IME で確定させてから送る。端末のキーボードは英語だけにしてあり、変換は端末側で起きない（[0009](../adr/server/0009-type-ascii-with-hid-and-insert-other-text-via-accessibility.md)）。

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

端末の状態は、セッションとは別に `slots.ts` が持つ（[ADR 0023](../adr/server/0023-erase-and-prewarm-devices.md)）。貸すのは `AVAILABLE` だけ。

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
- 詳しい判断は [ADR 0007](../adr/server/0007-protect-sessions-with-unguessable-url-and-admin-token.md)。

## 遅延を測る

セッションの URL に `?stats=1` を付けると、左下に「タップ→表示」の時間と fps が出る。`&rtc=0` を足すと WebRTC を使わず JPEG のままになる。同じ場所を 10 回タップし、中央値を比べる。ブラウザのタブが隠れていると描画が間引かれるので、表示したまま測る。

| 条件 | JPEG | WebRTC |
|---|---|---|
| 同じ Mac のブラウザ | 中央値 28 ms、25 fps | 中央値 33 ms、24 fps |
| 同じ LAN の別の端末、スマホ回線 | 未計測 | 未計測 |
