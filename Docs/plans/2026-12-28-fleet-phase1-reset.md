# 段階 1: 返却のたびのリセットと事前準備 実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 1 台の Mac で、返却された端末を必ず消去し、準備の済んだ端末だけを貸す。

**Architecture:** 端末の状態を新しい `SlotPool` が持ち、`SessionManager` はそこから借りて返す。sim-agent は、端末の準備（`prepare`）と貸し出しの開始（`start`）を分ける。`SlotPool` は段階 2 でホスト常駐に移すので、セッションやブラウザを知らない形にする。

**Tech Stack:** Swift 5.9、Node 24（`node:test`）、TypeScript。依存の追加は無い。

**Spec:** [設計書](../specs/2026-12-28-fleet-design.md)（5 章、15 章）、[ADR 0023](../adr/0023-erase-and-prewarm-devices.md)

## Global Constraints

- Node は 24。`enum`、parameter property は使えない。型だけの取り込みは `import type` にする。
- `@wis/protocol` には型だけを置く。
- Swift は `/usr/bin/xcrun swift build -c release` で build する。
- 同時に準備する端末は 2 台まで。続けて 3 回失敗したら `BROKEN`。1 回の上限は 180 秒。
- 無操作 60 秒、切断後の猶予 60 秒は変えない。
- `simctl clone` は使わない。
- 開発中の実機確認は `DEVICE_SLOT_OFFSET=10`、`PORT=8790`、`AGENT_PORT=9200` で行う。この Mac では公開中のサービスが動いている。
- コメントと画面の文は日本語。

## Review Focus

1. **準備の途中で Agent が落ちる。** 端末を空きにせず、つなぎ直して準備をやり直す。（Task 2）
2. **時間切れのあとに、古い準備の完了が届く。** 番号が違うので無視し、二重に空きにしない。（Task 2）
3. **準備の途中で参加者が来る。** エラーにせず待機列に入れ、準備ができたら渡す。（Task 3）
4. **終了が 2 回呼ばれる（管理者の終了と無操作が重なる）。** リセットは 1 回だけ。（Task 3）
5. **`erase` が失敗する。** 今は `try?` で握りつぶしている。失敗を伝え、貸さない。（Task 1、Task 2）

## ファイル構成

| 操作 | ファイル | 受け持ち |
|---|---|---|
| 変更 | `Packages/Protocol/src/index.ts` | `prepare`、`prepared`、`prepareFailed`、`SlotInfo` |
| 変更 | `Services/SimulatorAgent/Sources/sim-agent/Session.swift`、`Server.swift` | 準備と開始の分離 |
| 新規 | `Services/SimulatorAgent/Sources/sim-agent/DevicePreparer.swift` | 消去から導入まで |
| 新規 | `Services/SessionManager/src/slots.ts` | `SlotPool`。端末の状態、準備の順番、再試行 |
| 新規 | `Services/SessionManager/test/slots.test.ts` | `SlotPool` のテスト |
| 変更 | `Services/SessionManager/src/sessions.ts`、`main.ts`、`http.ts` | `SlotPool` から借りる。状態の API |
| 新規 | `Services/SessionManager/scripts/reset-check.ts` | 実機でデータが残らないことの確認 |

---

### Task 1: Agent が端末の準備を単独で行う

**Files:** `Packages/Protocol/src/index.ts`、`DevicePreparer.swift`（新規）、`Session.swift`、`Server.swift`

**Interfaces（Produces）:**

```ts
// AgentCommand に足す
| { type: "prepare"; requestId: string; deviceName: string; deviceType?: string; appPath?: string }
// AgentEvent に足す
| { type: "prepared"; requestId: string; udid: string }
| { type: "prepareFailed"; requestId: string; message: string }
```

```swift
enum DevicePreparer {
    /// 停止 → erase → 英語キーボード → boot → bootstatus → install。どこかで失敗したら投げる
    static func prepare(deviceName: String, deviceType: String?, appPath: String?) throws -> String // udid
}
```

- [ ] **Step 1:** 上の型を Protocol に足し、`pnpm -r typecheck` が通ることを確かめる。
- [ ] **Step 2:** `DevicePreparer.prepare` を書く。止まっている端末への `shutdown` は呼ばない（`Device.booted` で分ける）。`erase` の失敗は投げる。
- [ ] **Step 3:** `Server.handle` に `prepare` を足す。始める前に `endSession` で映像と入力を止める。準備は専用の直列キューで行い、成功なら `prepared`、失敗なら `prepareFailed` を、受け取った `requestId` を付けて返す。
- [ ] **Step 4:** `Session.start` から、消去済みの端末に対する二重の導入を無くす。直前の `prepare` と同じ `appPath` なら `install` を飛ばし、違うなら導入する。アプリの起動は `start` で行う。
- [ ] **Step 5:** `Session.stop(reset:)` から消去を外し、`stop` を映像と入力の停止だけにする。Protocol の `stop` の `reset` も消し、`sessions.ts` の呼び出しを直す。
- [ ] **Step 6:** build して `sim-agent --port 9200` を起動し、WebSocket で `prepare`（`deviceName: "WebIOSSim iPhone 17 Pro #11"`）を 2 回送る。2 回とも `prepared` が返り、2 回目は約 20 秒で終わる。存在しない `appPath` では `prepareFailed` が返る。
- [ ] **Step 7:** コミットする。「端末の準備を、貸し出しの開始から分ける」

### Task 2: `SlotPool` が端末の状態を持つ

**Files:** `Services/SessionManager/src/slots.ts`、`test/slots.test.ts`、`Packages/Protocol/src/index.ts`

**Interfaces（Produces）:**

```ts
export type SlotState = "PREPARING" | "AVAILABLE" | "IN_USE" | "RESETTING" | "BROKEN"; // Protocol に置く
export type SlotInfo = { slot: number; state: SlotState; deviceName: string; since: string; message?: string }; // Protocol に置く

export class SlotPool {
  constructor(options: {
    size: number;
    createAgent: (slot: number) => AgentClient;
    deviceName: (slot: number) => string;
    deviceType?: string;
    appPath?: string;
    onAvailable: () => void;
    maxPreparing?: number;      // 既定 2
    maxFailures?: number;       // 既定 3
    prepareTimeoutMs?: number;  // 既定 180_000
  });
  start(): void;                                    // 全部を準備に回す
  acquire(): { slot: number; agent: AgentClient } | undefined; // AVAILABLE → IN_USE。一番若い番号
  release(slot: number): void;                      // IN_USE → RESETTING。IN_USE 以外なら何もしない
  retry(slot: number): boolean;                     // BROKEN → RESETTING。失敗の数を 0 に戻す
  list(): SlotInfo[];
  shutdown(): void;                                 // タイマーを止め、Agent を閉じる
}
```

`prepare` を送る前に `await agent.connect()` する。`RESETTING` は順番待ちと送信まで、`PREPARING` は Agent の返事待ちとする。起動直後の端末は `RESETTING` から始める。`IN_USE` の間は、`agent.handlers` を借りた側が置き換える。`release` で `SlotPool` のものに戻す。

- [ ] **Step 1:** 失敗するテストを書く。`FakeAgent` は `sessions.test.ts` のものと同じ形にし、`reply(event)` で返事を注入する。タイマーは `t.mock.timers` を使う。テスト名と確かめる値:

| テスト名 | 確かめること |
|---|---|
| 起動すると全部を準備し、同時は 2 台まで | `size: 3` で `prepare` は 2 件。1 件 `prepared` にすると 3 件目が出る |
| 準備が済むまで貸さない | `prepared` の前は `acquire()` が `undefined`、後は `slot: 0` |
| 同じ端末を 2 回貸さない | `size: 1` で 2 回目の `acquire()` が `undefined` |
| 返却すると準備をやり直すまで貸さない | `release(0)` の直後は `undefined`。`prepare` が計 2 件 |
| 返却を 2 回呼んでも準備は 1 回 | `release(0)` を 2 回で、`prepare` は計 2 件 |
| 3 回続けて失敗したら BROKEN | `prepareFailed` 3 回で `BROKEN`、`message` に理由。`prepare` は計 3 件 |
| 成功したら失敗の数を戻す | 失敗 2 回、成功、返却、失敗 2 回で、`BROKEN` にならない |
| 時間切れは失敗に数え、Agent を閉じる | 180 秒で `close()` が 1 回、`prepare` が 2 件目 |
| 古い requestId の完了は無視する | 時間切れのあと 1 件目の `prepared` を返しても `AVAILABLE` にならない |
| 準備中に Agent が切れたらやり直す | `onClose()` のあと `prepare` が 2 件目。失敗は 1 回だけ数える |
| 空きの端末の Agent が切れたら貸さない | `AVAILABLE` で `onClose()` すると `acquire()` が `undefined` |
| retry で故障から戻せる | `BROKEN` で `true`、そのほかの状態で `false` |

- [ ] **Step 2:** `node --test test/slots.test.ts` が「slots.ts が無い」で失敗することを確かめる。
- [ ] **Step 3:** `SlotPool` を実装する。`requestId` は `randomBytes(8).toString("hex")`。
- [ ] **Step 4:** テストと `pnpm -r typecheck` が通ることを確かめる。
- [ ] **Step 5:** コミットする。「端末の状態を SlotPool で管理する」

### Task 3: セッションは準備の済んだ端末だけを使う

**Files:** `Services/SessionManager/src/sessions.ts`、`main.ts`、`http.ts`、`test/sessions.test.ts`

**Interfaces:**
- Consumes: Task 2 の `SlotPool`
- Produces: `SessionManager.slots(): SlotInfo[]`、`SessionManager.retrySlot(slot: number): boolean`、`SessionManager.whenAvailable(): Promise<void>`（空きが出たら解決する）。`GET /api/slots`、`POST /api/slots/:slot/retry`（どちらも管理トークンが要る。`BROKEN` でなければ 409）

- [ ] **Step 1:** `sessions.test.ts` の `setup` を直す。`manager` を作ったあと、`prepare` に `prepared` を返してから `create` する。既存のテストの確かめる値は変えない。
- [ ] **Step 2:** 失敗するテストを足す。
  - 「準備中に来た人は待機列に入り、準備が済むと渡る」: `join` が `waiting`。`prepared` のあと `status(ticket)` が `session`
  - 「終了した端末は、準備が済むまで次の人に渡らない」: `terminate` の直後の `join` が `waiting`。`prepared` のあと `session`
  - 「端末が 2 台なら、返却を待たずに別の端末を渡す」: 1 人目の `terminate` 直後の `join` が `session` で、`slot` が 1
  - 「終了が重なっても、準備は 1 回だけ」: `terminate` を 2 回呼び、追加の `prepare` は 1 件
  - 「起動に失敗したセッションの端末も、準備からやり直す」: `error`（`fatal: true`）のあと `prepare` が増える
- [ ] **Step 3:** 足したテストが失敗することを確かめる。
- [ ] **Step 4:** `agents`、`cleaning`、`freeSlot`、`startCleaning`、`releaseSlot`、`agentFor` を消し、`SlotPool` に置き換える。返却は `finish` の 1 か所で行い、`TERMINATED` と `FAILED` のどちらでも通るようにする。`onAvailable` で `pump` を呼ぶ。サーバー停止のときは返却しない。`resultFor` の前の人数は、`AVAILABLE` と `BROKEN` 以外の端末の数と、列の前の人数を足す。
- [ ] **Step 5:** `main.ts` の `autoSession` は `whenAvailable()` を待ってから作る。`http.ts` に 2 つの API を足す。
- [ ] **Step 6:** `node --test test/*.test.ts` と `pnpm -r typecheck` が通ることを確かめる。
- [ ] **Step 7:** コミットする。「準備の済んだ端末だけを貸す」

### Task 4: 実機で確かめ、記録を直す

**Files:** `Services/SessionManager/scripts/reset-check.ts`、`Docs/Overview.md`、`README.md`、設計書の 15 章

- [ ] **Step 1:** `reset-check.ts` を書く。使い方は `node scripts/reset-check.ts <ベース URL> <管理トークン>`。`join` した端末の `/api/slots` の `deviceName` から UDID を引き、`simctl spawn <UDID> defaults write com.example.wis leak secret` と、Safari の保存先への目印のファイルで印を付ける。`DELETE` のあと同じ端末が `AVAILABLE` に戻るのを待ち、どちらの印も無ければ終了コード 0、残れば 1 にする。`WebIOSSim` で始まらない名前の端末には書き込まない。
- [ ] **Step 2:** `DEVICE_SLOT_OFFSET=10 PORT=8790 AGENT_PORT=9200 JOIN=1 MAX_SESSIONS=2` で起動し、`reset-check.ts` が 0 で終わることを確かめる。続けて ブラウザで開き、画面、タップ、文字入力が動くことを確かめる。
- [ ] **Step 3:** 2 台を使用中にし、`probe.ts` で操作しながら、CPU、メモリ、返却から空きに戻るまでの時間を測る。続けて 4 台でも測る。メモリの空きが 40% を切ったら止める。結果を設計書の 15 章に書き、`--devices` の既定を見直す。
- [ ] **Step 4:** `Docs/Overview.md` の端末の状態と流れを実装に合わせ、`README.md` の「消去せず起動したまま渡す」を直す。`BUNDLE_ID` は、消去で消えない標準アプリだけに使えると書く。
- [ ] **Step 5:** 開発用の端末（`#11` 以降）を削除し、公開中のサービスの `/api/health`（ポート 8788）が応答することを確かめる。
- [ ] **Step 6:** コミットする。「リセットを実機で確かめ、記録を実装に合わせる」

公開中のサービスの入れ替えは、この計画に含めない。マージのあとに、人の確認を取って行う。
