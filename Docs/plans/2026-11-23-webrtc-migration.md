# 映像の WebRTC 移行 実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 映像を JPEG の WebSocket から H.264 の WebRTC に替え、タップから画面が変わるまでの遅延を減らす。

**Architecture:** sim-agent（Swift）が VideoToolbox で H.264（Annex-B）にして、既存の Agent ↔ Session Manager の WebSocket に載せる。Session Manager（Node）が `node-datachannel` で閲覧者ごとの WebRTC 接続を持ち、RTP にして送る。シグナリングと操作は既存の `/ws/<ID>` を使う。JPEG は並行して流し続け、WebRTC がつながるまで、またはつながらないときの表示に使う。

**Tech Stack:** Swift 5.9（VideoToolbox）、Node 24（`node:test`、`node-datachannel` 0.33.x）、React + TypeScript（`RTCPeerConnection`）、Cloudflare TURN。

**Spec:** [Docs/WebRTC.md](../WebRTC.md)、[ADR 0020](../adr/0020-send-video-over-webrtc.md)

## Global Constraints

- Node は 24。`.ts` を直接実行する。`enum`、parameter property、型だけの `import`（`import type` にしていないもの）は使えない（`erasableSyntaxOnly`）。
- `PATH` に `$HOME/.local/share/mise/installs/node/24.15.0/bin` を先頭で足す（mise が node 22 を入れようとして失敗するため）。
- Swift は `/usr/bin/xcrun swift` で build する。
- `@wis/protocol` は**型だけ**を置く。`node_modules` 越しの `.ts` は Node が型を除去しないので、実行時の値（定数・関数）を置かない。
- 映像は H.264、`profile-level-id=42e01f`（Constrained Baseline 3.1）、長辺 1280px 以下、payload type 96、クロック 90000。
- キーフレームは 2 秒ごと、閲覧者の入室時、Agent が受けた `keyframe` コマンドのとき。
- JPEG の経路は消さない（ADR 0020）。
- WebRTC が 10 秒以内に `connected` にならないときは、ブラウザが JPEG のまま使い続ける。
- 文章は日本語、体言止めを避けた短い文。コード中のコメントも日本語。
- トークンはリポジトリ・ログ・チャットに出さない。`hq/secrets/` の非公開ファイルから環境変数で渡す。

## Review Focus

仕様が暗に求めているが、どのタスクのテストにも素直には現れない入力・条件。起こりやすい順。

1. **2 つのタブ（閲覧者 2 人）が同じセッションを見る。** 片方を閉じても、もう片方の映像は止まらない。全員が抜けたら Agent の H.264 を止める。（Task 5 のテスト）
2. **画面が止まったまま、新しい閲覧者が入る。** 次の更新を待たずに、すぐキーフレームが出て、黒いままにならない。（Task 3 の手動確認、Task 5 のテスト）
3. **回転やサイズ変更。** 画面の大きさが変わったとき、エンコーダーを作り直し、直後はキーフレームから始める。（Task 3 の手動確認）
4. **`RTCPeerConnection` が無い、または offer を拒否するブラウザ。** JPEG のまま普通に使える。（Task 6）
5. **ブラウザの WebSocket が切れて再接続する。** 古い接続の peer を閉じ、リークさせない。再接続後に `rtcStart` からやり直せる。（Task 5 のテスト）

---

## ファイル構成

| 操作 | ファイル | 受け持ち |
|---|---|---|
| 変更 | `Packages/Protocol/src/index.ts` | `ClientSignal`、`RtcIceServer`、`ServerEvent`・`AgentCommand` の追加（型だけ） |
| 新規 | `Services/SessionManager/src/frames.ts` | Agent のバイナリ（JPEG と H.264）の組み立てと解析 |
| 新規 | `Services/SessionManager/src/peer.ts` | 閲覧者 1 人分の WebRTC（`node-datachannel` を包む） |
| 新規 | `Services/SessionManager/src/ice.ts` | ICE サーバー（STUN と Cloudflare TURN）の取得と変換 |
| 変更 | `Services/SessionManager/src/agent.ts` | バイナリを `AgentFrame` として渡す |
| 変更 | `Services/SessionManager/src/sessions.ts` | peer の管理、シグナリングの振り分け、映像の配信 |
| 変更 | `Services/SessionManager/src/main.ts`、`config.ts` | 部品の組み立て、TURN の設定 |
| 新規 | `Services/SessionManager/test/*.test.ts` | `node:test` のテスト |
| 新規 | `Services/SimulatorAgent/Sources/sim-agent/H264Encoder.swift` | VideoToolbox の符号化 |
| 変更 | `Services/SimulatorAgent/Sources/sim-agent/FrameStream.swift`、`Session.swift`、`Server.swift` | H.264 の出力、`video`・`keyframe` コマンド、タグ付きバイナリ |
| 新規 | `Apps/Web/src/rtc/latencyMeter.ts` | タップから最初の表示更新までの時間を測る |
| 新規 | `Apps/Web/src/rtc/useWebRtcVideo.ts` | ブラウザ側の WebRTC |
| 変更 | `Apps/Web/src/rtc/useSimulatorSocket.ts`、`pages/SessionPage.tsx`、`styles.css` | 映像の表示、計測の表示 |
| 変更（Task 1） | `Apps/Web/src/components/ScreenCanvas.tsx` | タップと描画の時刻を計測に渡す |
| 変更 | `Tools/run-tunnel.sh` | TURN のトークンを渡す |

---

### Task 1: ブラウザに遅延の計測を足し、JPEG のベースラインを取る

成功の基準（Docs/WebRTC.md の 6）を、移行の前に測れるようにする。同じ計測を JPEG と WebRTC の両方で使う。

**Files:**
- Create: `Apps/Web/src/rtc/latencyMeter.ts`
- Modify: `Apps/Web/src/components/ScreenCanvas.tsx`（描画時と touchStart 時に呼ぶ）
- Modify: `Apps/Web/src/pages/SessionPage.tsx`（`?stats=1` のときだけ表示）
- Modify: `Apps/Web/src/styles.css`

**Interfaces:**
- Produces: `latencyMeter.markTap(): void`、`latencyMeter.markFrame(): void`、`latencyMeter.snapshot(): { count: number; lastMs: number | null; medianMs: number | null; fps: number }`、`latencyMeter.subscribe(cb: () => void): () => void`

- [ ] **Step 1: 計測のモジュールを書く**

`Apps/Web/src/rtc/latencyMeter.ts`:

```ts
// タップから、次に画面が更新されるまでの時間を測る。JPEG の描画と、WebRTC の映像のフレームの両方から呼ぶ。
// 画面が変わらないタップ（何も起きない所）は、次の更新まで残る。測るときは、押すと画面が変わるところを押す。

type Snapshot = { count: number; lastMs: number | null; medianMs: number | null; fps: number };

const samples: number[] = [];
const frameTimes: number[] = [];
const listeners = new Set<() => void>();
let pendingTapAt: number | null = null;

function notify() {
  for (const listener of listeners) listener();
}

/** タッチを送った時刻を覚える。指を置いた瞬間（touchStart）に呼ぶ。 */
export function markTap(): void {
  if (pendingTapAt === null) pendingTapAt = performance.now();
}

/** 画面が 1 枚更新されたときに呼ぶ。タップの後の最初の更新なら、遅延として記録する。 */
export function markFrame(): void {
  const now = performance.now();
  frameTimes.push(now);
  while (frameTimes.length > 0 && now - frameTimes[0]! > 1000) frameTimes.shift();
  if (pendingTapAt !== null) {
    samples.push(now - pendingTapAt);
    if (samples.length > 50) samples.shift();
    pendingTapAt = null;
  }
  notify();
}

export function snapshot(): Snapshot {
  const sorted = [...samples].sort((a, b) => a - b);
  const median = sorted.length ? sorted[Math.floor(sorted.length / 2)]! : null;
  return { count: samples.length, lastMs: samples.at(-1) ?? null, medianMs: median, fps: frameTimes.length };
}

export function subscribe(listener: () => void): () => void {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

export const latencyMeter = { markTap, markFrame, snapshot, subscribe };
```

- [ ] **Step 2: `ScreenCanvas` から呼ぶ**

`ScreenCanvas.tsx` の先頭に `import { latencyMeter } from "../rtc/latencyMeter";` を足す。`drain` の `canvas.getContext("2d")?.drawImage(bitmap, 0, 0);` の直後に `latencyMeter.markFrame();` を足す。`onPointerDown` の `send({ type: "touch", action: "touchStart", ... })` の直前に `latencyMeter.markTap();` を足す。

- [ ] **Step 3: 画面の隅に表示する（`?stats=1` のときだけ）**

`SessionPage.tsx` に、次を足す。

```tsx
import { useSyncExternalStore } from "react";
import { latencyMeter } from "../rtc/latencyMeter";

function StatsOverlay() {
  const stats = useSyncExternalStore(latencyMeter.subscribe, () => JSON.stringify(latencyMeter.snapshot()));
  const s = JSON.parse(stats) as ReturnType<typeof latencyMeter.snapshot>;
  return (
    <div className="stats" aria-live="off">
      <div>タップ→表示 {s.lastMs === null ? "–" : `${Math.round(s.lastMs)} ms`}（中央値 {s.medianMs === null ? "–" : `${Math.round(s.medianMs)} ms`}、{s.count} 回）</div>
      <div>表示 {s.fps} fps</div>
    </div>
  );
}
```

`SessionPage` の戻り値の `<div className="stage" ...>` の直下に、`{new URLSearchParams(window.location.search).has("stats") && <StatsOverlay />}` を足す。`styles.css` の末尾に足す。

```css
.stats { position: fixed; left: 8px; bottom: 8px; z-index: 20; font: 12px/1.5 ui-monospace, monospace; background: rgba(0, 0, 0, 0.7); color: #fff; padding: 6px 10px; border-radius: 6px; pointer-events: none; }
```

- [ ] **Step 4: 型を確かめる**

Run: `export PATH=$HOME/.local/share/mise/installs/node/24.15.0/bin:$PATH && pnpm -r typecheck`
Expected: エラー無し。

- [ ] **Step 5: ビルドして、手元で動くことを確かめる**

Run: `make web && make run`（別のターミナル）。出た URL に `?stats=1` を付けて開き、画面の変わるところ（ホームのアイコン）をタップする。
Expected: 左下に「タップ→表示 … ms」と「表示 … fps」が出る。

- [ ] **Step 6: ベースラインを取る（人の作業）**

次の 2 条件で、画面が変わる所を 10 回タップし、中央値と fps を記録する。値は `Docs/WebRTC.md` の 6 に追記する（Task 8 でまとめて書く。いまは手元にメモする）。
1. Mac と同じ LAN のブラウザ。
2. スマホの回線（Wi-Fi を切る）で、固定 URL（`make tunnel`）に `?stats=1` を付けて開く。

- [ ] **Step 7: Commit**

```bash
git add Apps/Web/src/rtc/latencyMeter.ts Apps/Web/src/components/ScreenCanvas.tsx Apps/Web/src/pages/SessionPage.tsx Apps/Web/src/styles.css
git commit -m "feat: タップから表示までの遅延を、?stats=1 で測れるようにする"
```

---

### Task 2: プロトコルの型と、Agent のバイナリの組み立て・解析

**Files:**
- Modify: `Packages/Protocol/src/index.ts`
- Create: `Services/SessionManager/src/frames.ts`
- Create: `Services/SessionManager/test/frames.test.ts`
- Modify: `Services/SessionManager/package.json`（`test` スクリプト）、`tsconfig.json`（`test` を含める）

**Interfaces:**
- Produces（型、`@wis/protocol`）:
  - `ClientSignal = { type: "rtcStart" } | { type: "rtcStop" } | { type: "answer"; sdp: string } | { type: "candidate"; candidate: string; mid: string }`
  - `RtcIceServer = { urls: string[]; username?: string; credential?: string }`
  - `ServerEvent` に `{ type: "offer"; sdp: string; iceServers: RtcIceServer[] }`、`{ type: "candidate"; candidate: string; mid: string }`、`{ type: "rtc"; state: "connected" | "failed" }` を足す。
  - `AgentCommand` に `{ type: "video"; enabled: boolean }`、`{ type: "keyframe" }` を足す。
- Produces（`frames.ts`）:
  - `type AgentFrame = { kind: "jpeg"; jpeg: Buffer } | { kind: "h264"; data: Buffer; keyframe: boolean; timestampMs: number }`
  - `parseAgentFrame(buffer: Buffer): AgentFrame`
  - `encodeH264Frame(frame: { data: Buffer; keyframe: boolean; timestampMs: number }): Buffer`（テストと偽の Agent 用）
  - `encodeJpegFrame(jpeg: Buffer): Buffer`
  - 形式: 1 バイト目 = 種類（0 = JPEG、1 = H.264）。H.264 は、2 バイト目 = キーフレームなら 1、3〜10 バイト目 = 撮影時刻（ミリ秒、UInt64 のビッグエンディアン）、11 バイト目以降 = Annex-B。JPEG は 2 バイト目以降が JPEG。

- [ ] **Step 1: 型を足す**

`Packages/Protocol/src/index.ts` の `AgentCommand` の定義の `| { type: "ping" };` を、次に置き換える。

```ts
  | { type: "ping" }
  /** H.264 を出すか。WebRTC の閲覧者がいる間だけ true（ADR 0020） */
  | { type: "video"; enabled: boolean }
  /** 次のフレームをキーフレームにする。画面が止まっていても、今の画面を 1 枚出す */
  | { type: "keyframe" };
```

`ServerEvent` を、次に置き換える。

```ts
/** WebRTC で使う ICE サーバー（ブラウザの RTCIceServer と同じ形） */
export type RtcIceServer = { urls: string[]; username?: string; credential?: string };

/** Session Manager → ブラウザ（テキスト）。画面の JPEG はバイナリで流れる。 */
export type ServerEvent =
  | { type: "session"; state: SessionState; message?: string }
  | { type: "screen"; width: number; height: number }
  | { type: "error"; message: string }
  | { type: "offer"; sdp: string; iceServers: RtcIceServer[] }
  | { type: "candidate"; candidate: string; mid: string }
  /** WebRTC の映像が流れ始めた、または失敗した（JPEG に戻る） */
  | { type: "rtc"; state: "connected" | "failed" };

/** ブラウザ → Session Manager。WebRTC の取り決め。操作の InputEvent とは別に扱う。 */
export type ClientSignal =
  | { type: "rtcStart" }
  | { type: "rtcStop" }
  | { type: "answer"; sdp: string }
  | { type: "candidate"; candidate: string; mid: string };
```

元の `/** Session Manager → ブラウザ（テキスト）。… */ export type ServerEvent = …;` の 3 行は消す。

- [ ] **Step 2: テストの仕組みを足す**

`Services/SessionManager/package.json` の `scripts` に `"test": "node --test test/*.test.ts"` を足す。`tsconfig.json` の `"include": ["src"]` を `"include": ["src", "test"]` に変える。

- [ ] **Step 3: 失敗するテストを書く**

`Services/SessionManager/test/frames.test.ts`:

```ts
import assert from "node:assert/strict";
import { test } from "node:test";
import { encodeH264Frame, encodeJpegFrame, parseAgentFrame } from "../src/frames.ts";

test("JPEG は、先頭の 1 バイトを外して返す", () => {
  const frame = parseAgentFrame(encodeJpegFrame(Buffer.from([0xff, 0xd8, 0x01])));
  assert.equal(frame.kind, "jpeg");
  assert.deepEqual(frame.kind === "jpeg" ? [...frame.jpeg] : [], [0xff, 0xd8, 0x01]);
});

test("H.264 は、キーフレームの印と時刻と Annex-B を取り出す", () => {
  const data = Buffer.from([0, 0, 0, 1, 0x67, 0x42]);
  const frame = parseAgentFrame(encodeH264Frame({ data, keyframe: true, timestampMs: 1_730_000_000_123 }));
  assert.equal(frame.kind, "h264");
  if (frame.kind !== "h264") return;
  assert.equal(frame.keyframe, true);
  assert.equal(frame.timestampMs, 1_730_000_000_123);
  assert.deepEqual([...frame.data], [...data]);
});

test("キーフレームでない H.264 は keyframe が false", () => {
  const frame = parseAgentFrame(encodeH264Frame({ data: Buffer.from([1]), keyframe: false, timestampMs: 5 }));
  assert.equal(frame.kind === "h264" && frame.keyframe, false);
});

test("短すぎる、知らない種類のバイナリは例外にする", () => {
  assert.throws(() => parseAgentFrame(Buffer.alloc(0)));
  assert.throws(() => parseAgentFrame(Buffer.from([1, 1, 0])));
  assert.throws(() => parseAgentFrame(Buffer.from([9, 1, 2])));
});
```

- [ ] **Step 4: 失敗を確かめる**

Run: `export PATH=$HOME/.local/share/mise/installs/node/24.15.0/bin:$PATH && cd Services/SessionManager && pnpm test`
Expected: FAIL（`frames.ts` が無い）。

- [ ] **Step 5: 実装する**

`Services/SessionManager/src/frames.ts`:

```ts
// Agent → Session Manager のバイナリのメッセージ。1 バイト目が種類。
//   0: JPEG       … [0][JPEG]
//   1: H.264      … [1][キーフレームなら 1][撮影時刻 ms の UInt64（ビッグエンディアン）][Annex-B]
// Agent 側の実装は Services/SimulatorAgent/Sources/sim-agent/Server.swift。

export type AgentFrame =
  | { kind: "jpeg"; jpeg: Buffer }
  | { kind: "h264"; data: Buffer; keyframe: boolean; timestampMs: number };

const jpegKind = 0;
const h264Kind = 1;
const h264HeaderBytes = 10;

export function parseAgentFrame(buffer: Buffer): AgentFrame {
  if (buffer.length < 1) throw new Error("空のバイナリ");
  const kind = buffer[0];
  if (kind === jpegKind) return { kind: "jpeg", jpeg: buffer.subarray(1) };
  if (kind === h264Kind) {
    if (buffer.length <= h264HeaderBytes) throw new Error("H.264 のヘッダーが短い");
    return {
      kind: "h264",
      keyframe: buffer[1] === 1,
      timestampMs: Number(buffer.readBigUInt64BE(2)),
      data: buffer.subarray(h264HeaderBytes),
    };
  }
  throw new Error(`知らないバイナリの種類: ${kind}`);
}

export function encodeJpegFrame(jpeg: Buffer): Buffer {
  return Buffer.concat([Buffer.from([jpegKind]), jpeg]);
}

export function encodeH264Frame(frame: { data: Buffer; keyframe: boolean; timestampMs: number }): Buffer {
  const header = Buffer.alloc(h264HeaderBytes);
  header[0] = h264Kind;
  header[1] = frame.keyframe ? 1 : 0;
  header.writeBigUInt64BE(BigInt(frame.timestampMs), 2);
  return Buffer.concat([header, frame.data]);
}
```

- [ ] **Step 6: テストが通ることを確かめる**

Run: `export PATH=$HOME/.local/share/mise/installs/node/24.15.0/bin:$PATH && cd Services/SessionManager && pnpm test && pnpm typecheck`
Expected: 4 件 PASS、型エラー無し。

- [ ] **Step 7: Commit**

```bash
git add Packages/Protocol/src/index.ts Services/SessionManager/src/frames.ts Services/SessionManager/test/frames.test.ts Services/SessionManager/package.json Services/SessionManager/tsconfig.json
git commit -m "feat: WebRTC のシグナリングの型と、Agent のバイナリ形式（JPEG と H.264）を足す"
```

---

### Task 3: sim-agent が H.264 を出し、Session Manager が受け取る

**Files:**
- Create: `Services/SimulatorAgent/Sources/sim-agent/H264Encoder.swift`
- Modify: `Services/SimulatorAgent/Sources/sim-agent/FrameStream.swift`、`Session.swift`、`Server.swift`
- Modify: `Services/SessionManager/src/agent.ts`、`src/sessions.ts`（JPEG の受け取りだけ合わせる）
- Create: `Services/SessionManager/scripts/agent-video.ts`（動作確認用）

**Interfaces:**
- Consumes: Task 2 の `parseAgentFrame`、`AgentFrame`。
- Produces（Swift）: `struct H264Frame { let data: Data; let isKeyframe: Bool; let timestampMs: UInt64 }`、`H264Encoder.encode(surface:)`、`requestKeyframe()`、`invalidate()`。`FrameStream.setVideo(_:)`、`FrameStream.requestKeyframe()`。`Session.setVideo(_:)`、`Session.requestKeyframe()`。コマンド `{"type":"video","enabled":Bool}`、`{"type":"keyframe"}`。バイナリは Task 2 の形式。
- Produces（Node）: `AgentHandlers.onFrame: (frame: AgentFrame) => void`。

- [ ] **Step 1: エンコーダーを書く**

`Services/SimulatorAgent/Sources/sim-agent/H264Encoder.swift`:

```swift
import CoreMedia
import CoreVideo
import Foundation
import IOSurface
import VideoToolbox

/// 符号化した 1 フレーム。`data` は Annex-B（開始コード 00 00 00 01 区切り）。キーフレームには SPS と PPS が付く。
struct H264Frame {
    let data: Data
    let isKeyframe: Bool
    /// 撮影した時刻（1970 年からのミリ秒）。Session Manager が RTP の時刻にする。
    let timestampMs: UInt64
}

/// 端末の画面（IOSurface）を VideoToolbox で H.264 にする（ADR 0020）。
/// 低遅延の設定（B フレームなし、Constrained Baseline、リアルタイム）。画面の大きさが変わったら作り直す。
final class H264Encoder {
    private let maxLongSide: Int
    private let bitrate: Int
    private let keyframeInterval: TimeInterval
    private let onFrame: (H264Frame) -> Void
    private let lock = NSLock()
    private var session: VTCompressionSession?
    private var transfer: VTPixelTransferSession?
    private var sourceSize = CGSize.zero
    private var forceKeyframe = true
    private var lastKeyframeAt = Date.distantPast

    init(maxLongSide: Int, bitrate: Int = 3_000_000, keyframeInterval: TimeInterval = 2, onFrame: @escaping (H264Frame) -> Void) {
        self.maxLongSide = maxLongSide
        self.bitrate = bitrate
        self.keyframeInterval = keyframeInterval
        self.onFrame = onFrame
    }

    /// 次に符号化するフレームを、キーフレームにする。
    func requestKeyframe() {
        lock.lock()
        forceKeyframe = true
        lock.unlock()
    }

    func invalidate() {
        lock.lock()
        defer { lock.unlock() }
        teardown()
    }

    func encode(surface: IOSurfaceRef) {
        var unmanaged: Unmanaged<CVPixelBuffer>?
        guard CVPixelBufferCreateWithIOSurface(nil, surface, nil, &unmanaged) == kCVReturnSuccess,
              let source = unmanaged?.takeRetainedValue() else { return }
        let size = CGSize(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))

        lock.lock()
        defer { lock.unlock() }
        if session == nil || size != sourceSize { rebuild(for: size) }
        guard let session, let transfer, let pool = VTCompressionSessionGetPixelBufferPool(session) else { return }
        var destination: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &destination) == kCVReturnSuccess, let destination else { return }
        guard VTPixelTransferSessionTransferImage(transfer, from: source, to: destination) == noErr else { return }

        let now = Date()
        let needsKeyframe = forceKeyframe || now.timeIntervalSince(lastKeyframeAt) >= keyframeInterval
        var properties: CFDictionary?
        if needsKeyframe {
            properties = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
            forceKeyframe = false
            lastKeyframeAt = now
        }
        let timestampMs = UInt64(now.timeIntervalSince1970 * 1000)
        let presentation = CMTime(value: CMTimeValue(timestampMs), timescale: 1000)
        let deliver = onFrame
        VTCompressionSessionEncodeFrame(
            session, imageBuffer: destination, presentationTimeStamp: presentation, duration: .invalid,
            frameProperties: properties, infoFlagsOut: nil
        ) { status, _, sampleBuffer in
            guard status == noErr, let sampleBuffer, let frame = Self.annexB(sampleBuffer, timestampMs: timestampMs) else { return }
            deliver(frame)
        }
    }

    // MARK: - 作り直し

    private func rebuild(for size: CGSize) {
        teardown()
        sourceSize = size
        let long = max(size.width, size.height)
        let scale = long > CGFloat(maxLongSide) ? CGFloat(maxLongSide) / long : 1
        let width = Int(size.width * scale) & ~1
        let height = Int(size.height * scale) & ~1
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
        ]
        let specification: [CFString: Any] = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true]
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
            encoderSpecification: specification as CFDictionary, imageBufferAttributes: attributes as CFDictionary,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &created
        )
        guard status == noErr, let created else {
            FileHandle.standardError.write(Data("sim-agent: H.264 のエンコーダーを作れない（\(status)）\n".utf8))
            return
        }
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_ConstrainedBaseline_AutoLevel)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: 30 as CFNumber)
        VTCompressionSessionPrepareToEncodeFrames(created)
        var transferSession: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transferSession)
        session = created
        transfer = transferSession
        forceKeyframe = true
        FileHandle.standardError.write(Data("sim-agent: H.264 \(width)x\(height)\n".utf8))
    }

    private func teardown() {
        if let session {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(session)
        }
        if let transfer { VTPixelTransferSessionInvalidate(transfer) }
        session = nil
        transfer = nil
        sourceSize = .zero
    }

    // MARK: - AVCC → Annex-B

    static func annexB(_ sample: CMSampleBuffer, timestampMs: UInt64) -> H264Frame? {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let isKeyframe = !((attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
        let startCode = Data([0, 0, 0, 1])
        var output = Data()

        if isKeyframe, let format = CMSampleBufferGetFormatDescription(sample) {
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil
            )
            for index in 0..<count {
                var pointer: UnsafePointer<UInt8>?
                var size = 0
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
                )
                if let pointer {
                    output.append(startCode)
                    output.append(pointer, count: size)
                }
            }
        }

        guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
        var length = 0
        var base: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &base) == kCMBlockBufferNoErr,
              let base else { return nil }
        base.withMemoryRebound(to: UInt8.self, capacity: length) { bytes in
            var offset = 0
            // 各 NAL の前の 4 バイトは長さ。開始コードに置き換える。
            while offset + 4 <= length {
                let size = Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
                offset += 4
                guard size > 0, offset + size <= length else { break }
                output.append(startCode)
                output.append(bytes + offset, count: size)
                offset += size
            }
        }
        return output.isEmpty ? nil : H264Frame(data: output, isKeyframe: isKeyframe, timestampMs: timestampMs)
    }
}
```

- [ ] **Step 2: `FrameStream` に H.264 の出口を足す**

`FrameStream.swift` を次のとおり変える。

`init` の引数に `onVideo: @escaping (H264Frame) -> Void` を足し（`onFrame` の次）、プロパティを足す。

```swift
    private let onVideo: (H264Frame) -> Void
    private var encoder: H264Encoder?
    private var videoEnabled = false
    private var lastVideoAt = Date.distantPast
```

`init` の本体に `self.onVideo = onVideo` を足す。`start()` の `framebuffer.frameHandler` を、次に置き換える。

```swift
        framebuffer.frameHandler = { [weak self] in
            self?.queue.async {
                self?.encodeVideo()
                self?.pump()
            }
        }
```

`stop()` の `framebuffer.stop()` の次に `queue.sync { encoder?.invalidate(); encoder = nil }` を足す。クラスの中（`pump` の前）に、次を足す。

```swift
    /// WebRTC の閲覧者がいる間だけ H.264 を出す（ADR 0020）。入るときは、すぐキーフレームを 1 枚出す。
    func setVideo(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            videoEnabled = enabled
            if enabled {
                if encoder == nil { encoder = H264Encoder(maxLongSide: options.maxLongSide, onFrame: onVideo) }
                encoder?.requestKeyframe()
                encodeVideo(force: true)
            } else {
                encoder?.invalidate()
                encoder = nil
            }
        }
    }

    /// 次のフレームをキーフレームにして、止まっている画面でも、今の画面を 1 枚出す。
    func requestKeyframe() {
        queue.async { [weak self] in
            guard let self, videoEnabled else { return }
            encoder?.requestKeyframe()
            encodeVideo(force: true)
        }
    }

    private func encodeVideo(force: Bool = false) {
        guard running, videoEnabled, let encoder, let surface = framebuffer.surface else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastVideoAt) < 0.9 / Double(options.fps) { return }
        lastVideoAt = now
        encoder.encode(surface: surface)
    }
```

- [ ] **Step 3: `Session` に中継を足す**

`Session.swift` の `enum Outgoing` に `case video(H264Frame)` を足す。プロパティに `private var wantsVideo = false` を足す。`FrameStream(...)` の呼び出しに `onVideo: { [weak self] frame in self?.send(.video(frame)) }` を足し、`frames.start()` の直前に `frames.setVideo(wantsVideo)` を足す。`handleInput` の前に、次を足す。

```swift
    func setVideo(_ enabled: Bool) {
        lock.lock()
        wantsVideo = enabled
        let frames = self.frames
        lock.unlock()
        frames?.setVideo(enabled)
    }

    func requestKeyframe() {
        lock.lock()
        let frames = self.frames
        lock.unlock()
        frames?.requestKeyframe()
    }
```

- [ ] **Step 4: `Server` にコマンドとタグ付きバイナリを足す**

`Server.swift` の `handle` の `case "ping":` の前に、次を足す。

```swift
        case "video":
            session?.setVideo(message["enabled"] as? Bool ?? false)
        case "keyframe":
            session?.requestKeyframe()
```

`send` の `switch outgoing` の `case .frame(let bytes):` を、次の 2 つに置き換える。

```swift
        case .frame(let bytes):
            data = Data([0]) + bytes
            opcode = .binary
        case .video(let frame):
            var header = Data([1, frame.isKeyframe ? 1 : 0])
            var milliseconds = frame.timestampMs.bigEndian
            withUnsafeBytes(of: &milliseconds) { header.append(contentsOf: $0) }
            data = header + frame.data
            opcode = .binary
```

クラス冒頭のコメント「バイナリのメッセージは画面の JPEG 1 枚」を「バイナリのメッセージは、1 バイト目が種類（0 = JPEG、1 = H.264）」に直す。

- [ ] **Step 5: Swift をビルドする**

Run: `cd Services/SimulatorAgent && /usr/bin/xcrun swift build -c release 2>&1 | tail -20`
Expected: `Build complete!`。`VTSessionSetProperty` の引数名などでコンパイルエラーが出たら、エラーの指す行だけ直す（API の綴りの差）。

- [ ] **Step 6: Session Manager の受け取りを合わせる**

`agent.ts` の先頭に `import { parseAgentFrame, type AgentFrame } from "./frames.ts";` を足し、`AgentHandlers` の `onFrame: (jpeg: Buffer) => void;` を `onFrame: (frame: AgentFrame) => void;` にする。`socket.on("message", …)` の `if (isBinary) { this.handlers.onFrame(data as Buffer); }` を次に置き換える。

```ts
        if (isBinary) {
          try {
            this.handlers.onFrame(parseAgentFrame(data as Buffer));
          } catch (error) {
            console.warn(`[agent ${this.port}] 読めないバイナリを捨てた: ${error instanceof Error ? error.message : error}`);
          }
        }
```

`sessions.ts` の `create` の `onFrame: (jpeg) => this.onFrame(session, jpeg),` を次に置き換える。

```ts
      onFrame: (frame) => {
        if (frame.kind === "jpeg") this.onFrame(session, frame.jpeg);
        else this.onVideo(session, frame);
      },
```

`onFrame` メソッドの次に、受け取るだけのメソッドを足す（Task 5 で中身を入れる）。

```ts
  /** H.264 のフレーム。peer への配信は Task 5 で足す。 */
  private onVideo(_session: Session, _frame: Extract<AgentFrame, { kind: "h264" }>): void {}
```

`sessions.ts` の import に `import type { AgentFrame } from "./frames.ts";` を足す。

- [ ] **Step 7: JPEG が壊れていないことを確かめる**

Run: `make agent && make run`（別のターミナル）。出たデモ URL をブラウザで開く。
Expected: 画面が出て、タップできる（今までどおり）。`node Services/SessionManager/scripts/probe.ts <URL> --seconds 5` が「受信 N 枚」を出す。

- [ ] **Step 8: H.264 の確認用スクリプトを書く**

`Services/SessionManager/scripts/agent-video.ts`:

```ts
// 動作確認用: sim-agent に直接つないで H.264 を有効にし、フレームの数・キーフレームの間隔・NAL の種類を出す。
// 使い方: node scripts/agent-video.ts [ポート 9100] [--seconds 8] [--keyframe-at 3] [--out out.h264]
// 先に sim-agent を動かしておく（make run で出る端末が使われている間は、別のポート、または止めてから）。
import { writeFileSync } from "node:fs";
import WebSocket from "ws";
import { parseAgentFrame } from "../src/frames.ts";

const args = process.argv.slice(2);
const flag = (name: string) => (args.includes(name) ? args[args.indexOf(name) + 1] : undefined);
const port = Number(args.find((a) => /^\d+$/.test(a)) ?? 9100);
const seconds = Number(flag("--seconds") ?? 8);
const keyframeAt = flag("--keyframe-at") ? Number(flag("--keyframe-at")) : undefined;
const out = flag("--out");

const ws = new WebSocket(`ws://127.0.0.1:${port}`);
const keyTimes: number[] = [];
const chunks: Buffer[] = [];
let frames = 0;
let bytes = 0;
let firstNals = "";
const startedAt = Date.now();

const nalTypes = (data: Buffer) => {
  const types: number[] = [];
  for (let i = 0; i + 4 < data.length; i++) {
    if (data[i] === 0 && data[i + 1] === 0 && data[i + 2] === 0 && data[i + 3] === 1) types.push(data[i + 4]! & 0x1f);
  }
  return types;
};

ws.on("open", () => {
  ws.send(JSON.stringify({ type: "start", deviceName: "WebIOSSim iPhone 17 Pro #1", deviceType: "iPhone 17 Pro" }));
  ws.send(JSON.stringify({ type: "video", enabled: true }));
  if (keyframeAt !== undefined) setTimeout(() => ws.send(JSON.stringify({ type: "keyframe" })), keyframeAt * 1000);
  setTimeout(() => {
    const gaps = keyTimes.slice(1).map((t, i) => ((t - keyTimes[i]!) / 1000).toFixed(1));
    console.log(`H.264 ${frames} 枚 / ${seconds} 秒、${Math.round(bytes / 1024)} KB、キーフレーム ${keyTimes.length} 回（間隔 ${gaps.join(", ")} 秒）`);
    console.log(`最初のフレームの NAL の種類: ${firstNals}（7 = SPS、8 = PPS、5 = IDR、1 = 非 IDR）`);
    if (out) writeFileSync(out, Buffer.concat(chunks));
    ws.close();
    process.exit(frames > 0 ? 0 : 1);
  }, seconds * 1000);
});
ws.on("message", (data, isBinary) => {
  if (!isBinary) return console.log("event", data.toString());
  const frame = parseAgentFrame(data as Buffer);
  if (frame.kind !== "h264") return;
  frames += 1;
  bytes += frame.data.length;
  chunks.push(frame.data);
  if (frames === 1) firstNals = nalTypes(frame.data).join(",");
  if (frame.keyframe) keyTimes.push(Date.now() - startedAt);
});
ws.on("error", (error) => {
  console.error("つながらない", error.message);
  process.exit(1);
});
```

- [ ] **Step 9: 実機で H.264 の出力を確かめる**

別のセッションが同じ端末を使っていない状態で、sim-agent を直接動かして確かめる。

Run: `Services/SimulatorAgent/.build/release/sim-agent --port 9100`（別のターミナル）、続けて `node Services/SessionManager/scripts/agent-video.ts 9100 --seconds 8 --keyframe-at 3 --out /tmp/out.h264`
Expected:
- 「H.264 N 枚」が 0 でない。画面を操作していない間は少なく、スクロール中は増える。
- 最初のフレームの NAL に `7,8,5` が入る（SPS、PPS、IDR）。
- `--keyframe-at 3` の約 3 秒後に、画面が止まっていてもキーフレームが 1 回増える。
- 画面を動かし続けたとき、キーフレームの間隔が約 2 秒になる。

- [ ] **Step 10: Commit**

```bash
git add Services/SimulatorAgent/Sources/sim-agent Services/SessionManager/src/agent.ts Services/SessionManager/src/sessions.ts Services/SessionManager/scripts/agent-video.ts
git commit -m "feat: sim-agent が H.264 を出せるようにし、バイナリに種類のタグを付ける"
```

---

### Task 4: 閲覧者 1 人分の WebRTC（`ViewerPeer`）

**Files:**
- Modify: `Services/SessionManager/package.json`（`node-datachannel` を足す）
- Create: `Services/SessionManager/src/peer.ts`
- Create: `Services/SessionManager/test/peer.test.ts`

**Interfaces:**
- Consumes: `@wis/protocol` の `ClientSignal`、`RtcIceServer`、`ServerEvent`。
- Produces:
  - `type VideoFrame = { data: Buffer; keyframe: boolean; timestampMs: number }`
  - `type PeerEvents = { onSignal(event: ServerEvent): void; onOpen(): void; onState(state: "connected" | "failed" | "closed"): void }`
  - `interface ViewerPeerLike { start(): void; handleSignal(signal: ClientSignal): void; sendFrame(frame: VideoFrame): void; isConnected(): boolean; close(): void }`
  - `type PeerFactory = (events: PeerEvents, iceServers: RtcIceServer[]) => ViewerPeerLike`
  - `createViewerPeer: PeerFactory`（`node-datachannel` を使う実物）

- [ ] **Step 1: 依存を足す**

Run: `export PATH=$HOME/.local/share/mise/installs/node/24.15.0/bin:$PATH && pnpm --filter @wis/session-manager add node-datachannel@0.33.6`
Expected: `package.json` に `node-datachannel` が入る。arm64 用の `@node-datachannel/darwin-arm64` が入る。

- [ ] **Step 2: 失敗するテストを書く**

ブラウザの代わりに、同じプロセスの `node-datachannel` の受け手を使い、RTP が届くことを確かめる。

`Services/SessionManager/test/peer.test.ts`:

```ts
import assert from "node:assert/strict";
import { after, test } from "node:test";
import { cleanup, PeerConnection, RtcpReceivingSession } from "node-datachannel";
import type { ServerEvent } from "@wis/protocol";
import { createViewerPeer } from "../src/peer.ts";

/** 受け手（ブラウザの代わり）。offer を受けて answer を返し、届いた RTP の数を数える。 */
function createReceiver(sendSignal: (signal: { type: "answer"; sdp: string } | { type: "candidate"; candidate: string; mid: string }) => void) {
  const pc = new PeerConnection("receiver", { iceServers: [], bindAddress: "127.0.0.1" });
  let packets = 0;
  pc.onLocalDescription((sdp, type) => {
    if (type === "answer") sendSignal({ type: "answer", sdp });
  });
  pc.onLocalCandidate((candidate, mid) => sendSignal({ type: "candidate", candidate, mid }));
  pc.onTrack((track) => {
    track.setMediaHandler(new RtcpReceivingSession());
    track.onMessage(() => {
      packets += 1;
    });
  });
  return { pc, packets: () => packets };
}

// libdatachannel のスレッドが残ると、テストのプロセスが終わらない
after(() => cleanup());

const idr = (size: number) => Buffer.concat([Buffer.from([0, 0, 0, 1, 0x65]), Buffer.alloc(size, 7)]);

test("offer を出し、answer を受けると connected になり、RTP が届く", async () => {
  const states: string[] = [];
  let opened = false;
  const receiver = createReceiver((signal) => peer.handleSignal(signal));
  const peer = createViewerPeer(
    {
      onSignal: (event: ServerEvent) => {
        if (event.type === "offer") receiver.pc.setRemoteDescription(event.sdp, "offer");
        if (event.type === "candidate") receiver.pc.addRemoteCandidate(event.candidate, event.mid);
      },
      onOpen: () => {
        opened = true;
      },
      onState: (state) => states.push(state),
    },
    [],
    { bindAddress: "127.0.0.1" },
  );
  peer.start();
  await waitFor(() => opened, 5000);
  assert.equal(peer.isConnected(), true);
  assert.ok(states.includes("connected"));

  peer.sendFrame({ data: idr(3000), keyframe: true, timestampMs: 1000 });
  await waitFor(() => receiver.packets() > 0, 3000);
  assert.ok(receiver.packets() >= 2, "3000 バイトの NAL は複数の RTP パケットに分かれる");

  peer.close();
  receiver.pc.close();
});

test("最初のフレームがキーフレームでないときは、キーフレームが来るまで送らない", async () => {
  let opened = false;
  const receiver = createReceiver((signal) => peer.handleSignal(signal));
  const peer = createViewerPeer(
    {
      onSignal: (event: ServerEvent) => {
        if (event.type === "offer") receiver.pc.setRemoteDescription(event.sdp, "offer");
        if (event.type === "candidate") receiver.pc.addRemoteCandidate(event.candidate, event.mid);
      },
      onOpen: () => {
        opened = true;
      },
      onState: () => {},
    },
    [],
    { bindAddress: "127.0.0.1" },
  );
  peer.start();
  await waitFor(() => opened, 5000);

  peer.sendFrame({ data: Buffer.concat([Buffer.from([0, 0, 0, 1, 0x41]), Buffer.alloc(50, 1)]), keyframe: false, timestampMs: 1000 });
  await sleep(300);
  assert.equal(receiver.packets(), 0, "キーフレームの前の差分は捨てる");

  peer.sendFrame({ data: idr(50), keyframe: true, timestampMs: 1033 });
  await waitFor(() => receiver.packets() > 0, 3000);
  peer.close();
  receiver.pc.close();
});

test("close のあとは sendFrame を呼んでも例外にならない", () => {
  const peer = createViewerPeer({ onSignal: () => {}, onOpen: () => {}, onState: () => {} }, [], { bindAddress: "127.0.0.1" });
  peer.start();
  peer.close();
  assert.doesNotThrow(() => peer.sendFrame({ data: idr(10), keyframe: true, timestampMs: 1 }));
  assert.equal(peer.isConnected(), false);
});

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));
async function waitFor(condition: () => boolean, timeoutMs: number): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  while (!condition()) {
    if (Date.now() > deadline) throw new Error("待ちが時間切れ");
    await sleep(20);
  }
}
```

- [ ] **Step 3: 失敗を確かめる**

Run: `export PATH=$HOME/.local/share/mise/installs/node/24.15.0/bin:$PATH && cd Services/SessionManager && pnpm test`
Expected: FAIL（`peer.ts` が無い）。

- [ ] **Step 4: 実装する**

`Services/SessionManager/src/peer.ts`:

```ts
import {
  H264RtpPacketizer,
  PeerConnection,
  RtcpNackResponder,
  RtcpSrReporter,
  RtpPacketizationConfig,
  Video,
  type IceServer,
  type Track,
} from "node-datachannel";
import type { ClientSignal, RtcIceServer, ServerEvent } from "@wis/protocol";

/** H.264 の 1 フレーム（Annex-B）。timestampMs は撮影した時刻。 */
export type VideoFrame = { data: Buffer; keyframe: boolean; timestampMs: number };

export type PeerEvents = {
  /** ブラウザへ送る取り決め（offer、candidate） */
  onSignal(event: ServerEvent): void;
  /** 映像のトラックが開いた。ここでキーフレームを要求する */
  onOpen(): void;
  onState(state: "connected" | "failed" | "closed"): void;
};

/** 閲覧者 1 人分の WebRTC。テストでは偽物に差し替える。 */
export interface ViewerPeerLike {
  start(): void;
  handleSignal(signal: ClientSignal): void;
  sendFrame(frame: VideoFrame): void;
  isConnected(): boolean;
  close(): void;
}

export type PeerFactory = (events: PeerEvents, iceServers: RtcIceServer[], options?: { bindAddress?: string }) => ViewerPeerLike;

const payloadType = 96;
const clockRate = 90_000;
const ssrc = 42;

/** ブラウザに渡す RtcIceServer を、node-datachannel の形に直す（"turn:host:port?transport=udp" など）。 */
export function toNativeIceServers(servers: RtcIceServer[]): (string | IceServer)[] {
  const result: (string | IceServer)[] = [];
  for (const server of servers) {
    for (const url of server.urls) {
      const match = url.match(/^(stun|turn|turns):([^:?]+)(?::(\d+))?(?:\?transport=(udp|tcp))?$/);
      if (!match) continue;
      const [, scheme, hostname, port, transport] = match;
      if (scheme === "stun") {
        result.push(`stun:${hostname}:${port ?? 3478}`);
      } else if (server.username && server.credential) {
        const relayType = scheme === "turns" ? "TurnTls" : transport === "tcp" ? "TurnTcp" : "TurnUdp";
        result.push({ hostname: hostname!, port: Number(port ?? (scheme === "turns" ? 5349 : 3478)), username: server.username, password: server.credential, relayType });
      }
    }
  }
  return result;
}

export const createViewerPeer: PeerFactory = (events, iceServers, options = {}) => {
  const pc = new PeerConnection("viewer", { iceServers: toNativeIceServers(iceServers), bindAddress: options.bindAddress });
  const video = new Video("video", "SendOnly");
  video.addH264Codec(payloadType);
  video.addSSRC(ssrc, "video-send");
  const track: Track = pc.addTrack(video);
  const rtp = new RtpPacketizationConfig(ssrc, "video-send", payloadType, clockRate);
  const packetizer = new H264RtpPacketizer("StartSequence", rtp);
  packetizer.addToChain(new RtcpSrReporter(rtp));
  packetizer.addToChain(new RtcpNackResponder());
  track.setMediaHandler(packetizer);

  let closed = false;
  let connected = false;
  /** 入ってきた直後は、キーフレームから始める（途中の差分だけでは復号できない） */
  let waitingForKeyframe = true;

  pc.onLocalDescription((sdp, type) => {
    if (type === "offer") events.onSignal({ type: "offer", sdp, iceServers });
  });
  pc.onLocalCandidate((candidate, mid) => events.onSignal({ type: "candidate", candidate, mid }));
  pc.onStateChange((state) => {
    if (closed) return;
    if (state === "connected") {
      connected = true;
      events.onState("connected");
    } else if (state === "failed" || state === "disconnected" || state === "closed") {
      connected = false;
      events.onState(state === "closed" ? "closed" : "failed");
    }
  });
  track.onOpen(() => {
    if (!closed) events.onOpen();
  });

  return {
    start() {
      pc.setLocalDescription();
    },
    handleSignal(signal) {
      if (closed) return;
      if (signal.type === "answer") pc.setRemoteDescription(signal.sdp, "answer");
      else if (signal.type === "candidate") pc.addRemoteCandidate(signal.candidate, signal.mid);
    },
    sendFrame(frame) {
      if (closed || !connected || !track.isOpen()) return;
      if (waitingForKeyframe) {
        if (!frame.keyframe) return;
        waitingForKeyframe = false;
      }
      // RTP の時刻は 90kHz。撮影した時刻から作る（32 ビットで一周する）
      rtp.timestamp = Math.floor(frame.timestampMs * (clockRate / 1000)) % 2 ** 32;
      track.sendMessageBinary(frame.data);
    },
    isConnected() {
      return connected && !closed;
    },
    close() {
      if (closed) return;
      closed = true;
      connected = false;
      try {
        track.close();
        pc.close();
      } catch {
        // すでに閉じている
      }
    },
  };
};
```

- [ ] **Step 5: テストが通ることを確かめる**

Run: `export PATH=$HOME/.local/share/mise/installs/node/24.15.0/bin:$PATH && cd Services/SessionManager && pnpm test && pnpm typecheck`
Expected: すべて PASS、型エラー無し。`IceServer` の `relayType` の型が合わないと言われたら、`node_modules/node-datachannel/dist/types/lib/types.d.ts` の `IceServer` の定義に合わせて直す。

- [ ] **Step 6: `toNativeIceServers` のテストを足す**

`Services/SessionManager/test/peer.test.ts` の末尾に足す。

```ts
import { toNativeIceServers } from "../src/peer.ts";

test("STUN は文字列、TURN はユーザー名つきの形に直す", () => {
  const result = toNativeIceServers([
    { urls: ["stun:stun.cloudflare.com:3478"] },
    { urls: ["turn:turn.cloudflare.com:3478?transport=udp", "turns:turn.cloudflare.com:5349?transport=tcp"], username: "u", credential: "p" },
    { urls: ["turn:no-credential.example.com:3478"] },
  ]);
  assert.deepEqual(result, [
    "stun:stun.cloudflare.com:3478",
    { hostname: "turn.cloudflare.com", port: 3478, username: "u", password: "p", relayType: "TurnUdp" },
    { hostname: "turn.cloudflare.com", port: 5349, username: "u", password: "p", relayType: "TurnTls" },
  ]);
});
```

`import` は、ファイル先頭の既存の import の並びに移す。

Run: `pnpm test`
Expected: PASS。

- [ ] **Step 7: Commit**

```bash
git add Services/SessionManager/package.json pnpm-lock.yaml Services/SessionManager/src/peer.ts Services/SessionManager/test/peer.test.ts
git commit -m "feat: 閲覧者 1 人分の WebRTC（H.264 の送信）を足す"
```

---

### Task 5: Session Manager に、シグナリングと映像の配信をつなぐ

**Files:**
- Modify: `Services/SessionManager/src/sessions.ts`、`main.ts`、`config.ts`
- Create: `Services/SessionManager/src/ice.ts`（このタスクでは STUN だけ。TURN は Task 7）
- Create: `Services/SessionManager/test/sessions.test.ts`

**Interfaces:**
- Consumes: Task 2 の `AgentFrame`、`ClientSignal`。Task 4 の `PeerFactory`、`ViewerPeerLike`、`createViewerPeer`。
- Produces:
  - `ice.ts`: `type IceServersProvider = () => Promise<RtcIceServer[]>`、`stunOnly: IceServersProvider`
  - `SessionManager` のコンストラクターの `options` に `createPeer?: PeerFactory`、`iceServers?: IceServersProvider` を足す。
  - 動き: ブラウザの `rtcStart` で peer を作って offer を返す。`answer` / `candidate` は peer へ。`rtcStop` と WebSocket の close で peer を閉じる。peer が 1 つでもあれば Agent に `video: true`、無くなれば `video: false`。peer が開いたら Agent に `keyframe`。H.264 は全 peer へ。`connected` の peer の閲覧者には JPEG を送らない。

- [ ] **Step 1: ICE の取得（STUN だけ）を書く**

`Services/SessionManager/src/ice.ts`:

```ts
import type { RtcIceServer } from "@wis/protocol";

/** ICE サーバーの一覧を返す。TURN を使うときは、短命の資格情報をここで発行する（Task 7）。 */
export type IceServersProvider = () => Promise<RtcIceServer[]>;

/** Cloudflare の STUN だけ。直接つながれる相手には、これで足りる。 */
export const stunOnly: IceServersProvider = async () => [{ urls: ["stun:stun.cloudflare.com:3478"] }];
```

- [ ] **Step 2: 失敗するテストを書く**

`Services/SessionManager/test/sessions.test.ts`:

```ts
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import { test, type TestContext } from "node:test";
import type WebSocket from "ws";
import type { AgentCommand, AgentEvent, ClientSignal, InputEvent } from "@wis/protocol";
import type { AgentClient, AgentHandlers } from "../src/agent.ts";
import type { PeerEvents, VideoFrame, ViewerPeerLike } from "../src/peer.ts";
import { SessionManager } from "../src/sessions.ts";

class FakeAgent {
  handlers: AgentHandlers = { onEvent() {}, onFrame() {}, onClose() {} };
  sent: (AgentCommand | InputEvent)[] = [];
  async connect() {}
  send(command: AgentCommand | InputEvent) {
    this.sent.push(command);
  }
  close() {}
  commands(type: string) {
    return this.sent.filter((c) => c.type === type);
  }
}

class FakePeer implements ViewerPeerLike {
  started = false;
  closed = false;
  connected = false;
  signals: ClientSignal[] = [];
  frames: VideoFrame[] = [];
  readonly events: PeerEvents;
  constructor(events: PeerEvents) {
    this.events = events;
  }
  start() {
    this.started = true;
    this.events.onSignal({ type: "offer", sdp: "fake-offer", iceServers: [] });
  }
  handleSignal(signal: ClientSignal) {
    this.signals.push(signal);
  }
  sendFrame(frame: VideoFrame) {
    this.frames.push(frame);
  }
  isConnected() {
    return this.connected;
  }
  close() {
    this.closed = true;
  }
}

class FakeViewer extends EventEmitter {
  sent: unknown[] = [];
  bufferedAmount = 0;
  send(data: unknown) {
    this.sent.push(data);
  }
  close() {
    this.emit("close");
  }
  json() {
    return this.sent.filter((d) => typeof d === "string").map((d) => JSON.parse(d as string) as { type: string });
  }
  jpegs() {
    return this.sent.filter((d) => Buffer.isBuffer(d));
  }
  say(message: unknown) {
    this.emit("message", Buffer.from(JSON.stringify(message)), false);
  }
}

async function setup(t: TestContext) {
  const agent = new FakeAgent();
  const peers: FakePeer[] = [];
  const manager = new SessionManager(() => agent as unknown as AgentClient, () => "http://test", {
    idleSeconds: 60,
    maxSessions: 1,
    createPeer: (events) => {
      const peer = new FakePeer(events);
      peers.push(peer);
      return peer;
    },
    iceServers: async () => [],
  });
  const info = await manager.create({});
  const session = manager.get(info.id)!;
  // 閲覧者がいなくなったときの終了タイマー（60 秒）が、テストの終わりを遅らせないようにする
  t.after(() => manager.shutdown());
  agent.handlers.onEvent({ type: "ready", udid: "u" } satisfies AgentEvent);
  const viewer = () => {
    const v = new FakeViewer();
    manager.attach(session, v as unknown as WebSocket);
    return v;
  };
  return { agent, peers, manager, session, viewer };
}

const tick = () => new Promise((resolve) => setImmediate(resolve));
const jpegFrame = (b: number) => ({ kind: "jpeg" as const, jpeg: Buffer.from([b]) });
const h264Frame = (keyframe: boolean) => ({ kind: "h264" as const, data: Buffer.from([0, 0, 0, 1, 0x65]), keyframe, timestampMs: 1 });

test("rtcStart で peer を作って offer を返し、Agent の H.264 を有効にする", async (t) => {
  const { agent, peers, viewer } = await setup(t);
  const v = viewer();
  v.say({ type: "rtcStart" });
  await tick();
  assert.equal(peers.length, 1);
  assert.ok(peers[0]!.started);
  assert.ok(v.json().some((e) => e.type === "offer"));
  assert.deepEqual(agent.commands("video").at(-1), { type: "video", enabled: true });
});

test("answer と candidate は peer に渡し、Agent には渡さない", async (t) => {
  const { agent, peers, viewer } = await setup(t);
  const v = viewer();
  v.say({ type: "rtcStart" });
  await tick();
  v.say({ type: "answer", sdp: "a" });
  v.say({ type: "candidate", candidate: "c", mid: "0" });
  assert.deepEqual(peers[0]!.signals.map((s) => s.type), ["answer", "candidate"]);
  assert.equal(agent.commands("answer").length + agent.commands("candidate").length + agent.commands("rtcStart").length, 0);
});

test("peer のトラックが開いたら、Agent にキーフレームを要求する", async (t) => {
  const { agent, peers, viewer } = await setup(t);
  const v = viewer();
  v.say({ type: "rtcStart" });
  await tick();
  peers[0]!.events.onOpen();
  assert.equal(agent.commands("keyframe").length, 1);
});

test("H.264 は全部の peer へ流す。2 人目が抜けても、1 人目は続く（Review Focus 1）", async (t) => {
  const { agent, peers, viewer } = await setup(t);
  const a = viewer();
  const b = viewer();
  a.say({ type: "rtcStart" });
  b.say({ type: "rtcStart" });
  await tick();
  assert.equal(peers.length, 2);
  agent.handlers.onFrame(h264Frame(true));
  assert.equal(peers[0]!.frames.length, 1);
  assert.equal(peers[1]!.frames.length, 1);

  b.close();
  assert.equal(peers[1]!.closed, true);
  assert.equal(peers[0]!.closed, false);
  agent.handlers.onFrame(h264Frame(false));
  assert.equal(peers[0]!.frames.length, 2);
  assert.deepEqual(agent.commands("video").at(-1), { type: "video", enabled: true }, "1 人残っている間は止めない");

  a.close();
  assert.deepEqual(agent.commands("video").at(-1), { type: "video", enabled: false }, "全員抜けたら止める");
});

test("WebSocket が切れたら peer を閉じ、つなぎ直して rtcStart からやり直せる（Review Focus 5）", async (t) => {
  const { peers, viewer } = await setup(t);
  const first = viewer();
  first.say({ type: "rtcStart" });
  await tick();
  first.close();
  assert.equal(peers[0]!.closed, true);

  const second = viewer();
  second.say({ type: "rtcStart" });
  await tick();
  assert.equal(peers.length, 2);
  assert.equal(peers[1]!.closed, false);
});

test("peer が connected の閲覧者には JPEG を送らず、そうでない閲覧者には送る", async (t) => {
  const { agent, peers, viewer } = await setup(t);
  const rtc = viewer();
  const plain = viewer();
  rtc.say({ type: "rtcStart" });
  await tick();
  agent.handlers.onFrame(jpegFrame(1));
  assert.equal(rtc.jpegs().length, 1, "つながるまでは JPEG も送る");

  peers[0]!.connected = true;
  peers[0]!.events.onState("connected");
  assert.ok(rtc.json().some((e) => e.type === "rtc"));
  agent.handlers.onFrame(jpegFrame(2));
  assert.equal(rtc.jpegs().length, 1, "connected のあとは JPEG を送らない");
  assert.equal(plain.jpegs().length, 2);
});

test("rtcStop で peer を閉じ、JPEG に戻る。peer が失敗したときも同じ", async (t) => {
  const { agent, peers, viewer } = await setup(t);
  const v = viewer();
  v.say({ type: "rtcStart" });
  await tick();
  peers[0]!.connected = true;
  peers[0]!.events.onState("connected");
  v.say({ type: "rtcStop" });
  assert.equal(peers[0]!.closed, true);
  agent.handlers.onFrame(jpegFrame(3));
  assert.equal(v.jpegs().length, 1);

  v.say({ type: "rtcStart" });
  await tick();
  peers[1]!.events.onState("failed");
  assert.equal(peers[1]!.closed, true);
  assert.ok(v.json().some((e) => e.type === "rtc" && (e as { state?: string }).state === "failed"));
});

test("操作の入力は今までどおり Agent に渡す", async (t) => {
  const { agent, viewer } = await setup(t);
  const v = viewer();
  v.say({ type: "touch", action: "tap", x: 0.5, y: 0.5 });
  assert.deepEqual(agent.commands("touch").at(-1), { type: "touch", action: "tap", x: 0.5, y: 0.5 });
});
```

- [ ] **Step 3: 失敗を確かめる**

Run: `export PATH=$HOME/.local/share/mise/installs/node/24.15.0/bin:$PATH && cd Services/SessionManager && pnpm test`
Expected: `sessions.test.ts` が FAIL（`createPeer`、`iceServers` がまだ無い）。

- [ ] **Step 4: `sessions.ts` を変える**

先頭の import に足す。

```ts
import type { ClientSignal } from "@wis/protocol";
import type { IceServersProvider } from "./ice.ts";
import { stunOnly } from "./ice.ts";
import { createViewerPeer, type PeerFactory, type ViewerPeerLike } from "./peer.ts";
```

`type Session` に足す。

```ts
  /** WebRTC の閲覧者ごとの接続（閲覧者の WebSocket が鍵） */
  peers: Map<WebSocket, ViewerPeerLike>;
```

`create` の `const session: Session = {` の `viewers: new Set(),` の次に `peers: new Map(),` を足す。

`SessionManager` に足す。

```ts
  private readonly createPeer: PeerFactory;
  private readonly iceServers: IceServersProvider;
```

`constructor` の `options` の型に `createPeer?: PeerFactory; iceServers?: IceServersProvider;` を足し、本体に次を足す。

```ts
    this.createPeer = options.createPeer ?? createViewerPeer;
    this.iceServers = options.iceServers ?? stunOnly;
```

`attach` の `viewer.on("message", …)` から `viewer.on("close", …)` までを、次に置き換える。

```ts
    const signalTypes = new Set(["rtcStart", "rtcStop", "answer", "candidate"]);
    viewer.on("message", (data, isBinary) => {
      if (isBinary) return;
      let message: { type?: string };
      try {
        message = JSON.parse(data.toString()) as { type?: string };
      } catch {
        return; // 壊れたメッセージは捨てる
      }
      // WebRTC の取り決めは、入力とは別に扱う（Agent には渡さない）
      if (message.type && signalTypes.has(message.type)) {
        void this.onSignal(session, viewer, message as ClientSignal);
        return;
      }
      if (session.state !== "CONNECTED") return;
      session.lastActivity = Date.now();
      session.agent.send(message as InputEvent);
    });
    viewer.on("close", () => {
      this.stopPeer(session, viewer);
      session.viewers.delete(viewer);
      if (session.viewers.size > 0 || session.state !== "CONNECTED") return;
      this.setState(session, "DISCONNECTED");
      // タブを閉じた人の端末は、すぐ空けて待っている人に回す（再読み込みの猶予だけ残す）
      session.idleTimer = setTimeout(() => void this.terminate(session.id, leaveReason), leaveGraceMs);
    });
```

`onFrame` と `onVideo` を、次に置き換える（Task 3 の空の `onVideo` は消す）。

```ts
  private onFrame(session: Session, jpeg: Buffer): void {
    if (this.finished(session)) return;
    session.lastFrame = jpeg;
    for (const viewer of session.viewers) {
      // WebRTC で映像が流れている閲覧者には、JPEG を送らない
      if (session.peers.get(viewer)?.isConnected()) continue;
      if (viewer.bufferedAmount < maxBufferedBytes) viewer.send(jpeg, { binary: true });
    }
  }

  /** H.264 のフレームを、全部の peer へ流す。 */
  private onVideo(session: Session, frame: Extract<AgentFrame, { kind: "h264" }>): void {
    if (this.finished(session)) return;
    for (const peer of session.peers.values()) peer.sendFrame(frame);
  }

  // MARK: WebRTC

  private async onSignal(session: Session, viewer: WebSocket, signal: ClientSignal): Promise<void> {
    if (this.finished(session)) return;
    if (signal.type === "rtcStart") {
      this.stopPeer(session, viewer);
      let servers;
      try {
        servers = await this.iceServers();
      } catch (error) {
        console.warn(`[webrtc] ICE サーバーを取れなかった: ${error instanceof Error ? error.message : error}`);
        send(viewer, { type: "rtc", state: "failed" });
        return;
      }
      if (this.finished(session) || !session.viewers.has(viewer)) return;
      const peer = this.createPeer(
        {
          onSignal: (event) => send(viewer, event),
          onOpen: () => session.agent.send({ type: "keyframe" }),
          onState: (state) => {
            if (state === "connected") {
              send(viewer, { type: "rtc", state: "connected" });
              if (session.lastFrame) viewer.send(session.lastFrame, { binary: true }); // 切り替えの直前の 1 枚
            } else if (state === "failed") {
              this.stopPeer(session, viewer);
              send(viewer, { type: "rtc", state: "failed" });
            }
          },
        },
        servers,
      );
      session.peers.set(viewer, peer);
      this.updateVideo(session);
      peer.start();
    } else if (signal.type === "rtcStop") {
      this.stopPeer(session, viewer);
    } else {
      session.peers.get(viewer)?.handleSignal(signal);
    }
  }

  private stopPeer(session: Session, viewer: WebSocket): void {
    const peer = session.peers.get(viewer);
    if (!peer) return;
    session.peers.delete(viewer);
    peer.close();
    this.updateVideo(session);
  }

  /** peer が 1 つでもあれば Agent の H.264 を有効にし、無ければ止める。 */
  private updateVideo(session: Session): void {
    session.agent.send({ type: "video", enabled: session.peers.size > 0 });
  }
```

`finish` の `for (const viewer of session.viewers) viewer.close(1000, state.toLowerCase());` の直前に、次を足す。

```ts
    for (const peer of session.peers.values()) peer.close();
    session.peers.clear();
```

`send` ヘルパー（ファイル冒頭の `const send = …`）の型はそのまま使える（`ServerEvent` に `offer` / `candidate` / `rtc` を足してあるため）。

- [ ] **Step 5: `main.ts` と `config.ts` は、この時点では変えない**

`SessionManager` の `createPeer` と `iceServers` は省略でき、既定が実物になる。

- [ ] **Step 6: テストと型を確かめる**

Run: `export PATH=$HOME/.local/share/mise/installs/node/24.15.0/bin:$PATH && cd Services/SessionManager && pnpm test && pnpm typecheck`
Expected: すべて PASS、型エラー無し。

- [ ] **Step 7: ブラウザなしで、実機から peer まで通ることを確かめる**

次の Task 6 のブラウザができる前に、Session Manager のログで確かめる手間は省き、Task 6 の確認にまとめる。

- [ ] **Step 8: Commit**

```bash
git add Services/SessionManager/src Services/SessionManager/test/sessions.test.ts
git commit -m "feat: WebRTC のシグナリングと H.264 の配信を Session Manager につなぐ"
```

---

### Task 6: ブラウザで WebRTC の映像を表示し、つながらなければ JPEG のままにする

**Files:**
- Create: `Apps/Web/src/rtc/useWebRtcVideo.ts`
- Modify: `Apps/Web/src/rtc/useSimulatorSocket.ts`、`Apps/Web/src/pages/SessionPage.tsx`、`Apps/Web/src/styles.css`

**Interfaces:**
- Consumes: Task 2 の `ClientSignal`、`ServerEvent`（`offer`、`candidate`、`rtc`）。Task 1 の `latencyMeter`。
- Produces: `useSimulatorSocket(sessionId, onFrame)` の戻り値に `video: MediaStream | null` と `sendSignal(signal: ClientSignal): void` を足す。`<video>` を JPEG の Canvas の上に重ねる。

- [ ] **Step 1: ブラウザ側の WebRTC を書く**

`Apps/Web/src/rtc/useWebRtcVideo.ts`:

```ts
import { useCallback, useEffect, useRef, useState } from "react";
import type { ClientSignal, RtcIceServer, ServerEvent } from "@wis/protocol";

/** つながらないとき、JPEG のままで使い続けるまでの時間（ミリ秒） */
const connectTimeoutMs = 10_000;

/**
 * WebRTC の映像を受ける。Session Manager から offer が来たら answer を返す。
 * 10 秒以内に映像が流れない、または途中で失敗したら、何も出さず JPEG のままにする（ADR 0020）。
 */
export function useWebRtcVideo(sendSignal: (signal: ClientSignal) => void) {
  const [stream, setStream] = useState<MediaStream | null>(null);
  const pcRef = useRef<RTCPeerConnection | null>(null);
  const timerRef = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const sendRef = useRef(sendSignal);
  sendRef.current = sendSignal;

  const stop = useCallback((tellServer: boolean) => {
    clearTimeout(timerRef.current);
    pcRef.current?.close();
    pcRef.current = null;
    setStream(null);
    if (tellServer) sendRef.current({ type: "rtcStop" });
  }, []);

  /** WebSocket がつながったときに呼ぶ。WebRTC が使えないブラウザでは何もしない（JPEG のまま）。 */
  const start = useCallback(() => {
    if (typeof RTCPeerConnection === "undefined") return;
    stop(false);
    sendRef.current({ type: "rtcStart" });
    timerRef.current = setTimeout(() => stop(true), connectTimeoutMs);
  }, [stop]);

  /** WebSocket のメッセージのうち WebRTC のものを処理する。処理したら true。 */
  const handle = useCallback(
    async (event: ServerEvent): Promise<boolean> => {
      if (event.type === "offer") {
        const pc = new RTCPeerConnection({ iceServers: event.iceServers as RtcIceServer[] });
        pcRef.current = pc;
        pc.onicecandidate = (e) => {
          if (e.candidate) sendRef.current({ type: "candidate", candidate: e.candidate.candidate, mid: e.candidate.sdpMid ?? "0" });
        };
        pc.ontrack = (e) => {
          // 再生の遅れを最小にする（対応しているブラウザだけ。Chrome は jitterBufferTarget）
          const receiver = e.receiver as RTCRtpReceiver & { jitterBufferTarget?: number | null; playoutDelayHint?: number };
          try {
            receiver.jitterBufferTarget = 0;
            receiver.playoutDelayHint = 0;
          } catch {
            // 未対応のブラウザは、そのまま
          }
          setStream(e.streams[0] ?? new MediaStream([e.track]));
        };
        pc.onconnectionstatechange = () => {
          if (pc.connectionState === "failed" || pc.connectionState === "disconnected") stop(true);
        };
        await pc.setRemoteDescription({ type: "offer", sdp: event.sdp });
        const answer = await pc.createAnswer();
        await pc.setLocalDescription(answer);
        sendRef.current({ type: "answer", sdp: answer.sdp ?? "" });
        return true;
      }
      if (event.type === "candidate") {
        await pcRef.current?.addIceCandidate({ candidate: event.candidate, sdpMid: event.mid });
        return true;
      }
      if (event.type === "rtc") {
        // connected: 映像が流れ始めた。タイマーは止める。failed: JPEG に戻る
        clearTimeout(timerRef.current);
        if (event.state === "failed") stop(false);
        return true;
      }
      return false;
    },
    [stop],
  );

  useEffect(() => () => stop(false), [stop]);

  return { stream, start, handle, stop };
}
```

- [ ] **Step 2: `useSimulatorSocket` に組み込む**

`useSimulatorSocket.ts` の import に足す。

```ts
import type { ClientSignal } from "@wis/protocol";
import { useWebRtcVideo } from "./useWebRtcVideo";
```

`Connection` の型に足す。

```ts
  /** WebRTC の映像。null の間は JPEG（Canvas）を見せる */
  video: MediaStream | null;
```

`socketRef` の宣言の直後に足す。

```ts
  const rawSend = useCallback((signal: ClientSignal) => {
    const socket = socketRef.current;
    if (socket?.readyState === WebSocket.OPEN) socket.send(JSON.stringify(signal));
  }, []);
  const rtc = useWebRtcVideo(rawSend);
  const rtcRef = useRef(rtc);
  rtcRef.current = rtc;
```

`socket.onopen` の `attempt = 0;` の次に `rtcRef.current.start();` を足す。`socket.onmessage` の `const data = JSON.parse(event.data) as ServerEvent;` の次に、次を足す。

```ts
        if (data.type === "offer" || data.type === "candidate" || data.type === "rtc") {
          void rtcRef.current.handle(data);
          return;
        }
```

`socket.onclose` の `if (closed) return;` の次に `rtcRef.current.stop(false);` を足す。`return { state, message, screen, send };` を `return { state, message, screen, send, video: rtc.stream };` にする。

- [ ] **Step 3: `<video>` を Canvas の上に重ねる**

`SessionPage.tsx` の `useSimulatorSocket` の戻り値から `video` も取り出し、`.device` の中の `ScreenCanvas` の直後に足す。

```tsx
        {video && !finished && <LiveVideo stream={video} />}
```

同じファイルの末尾に足す。

```tsx
import { latencyMeter } from "../rtc/latencyMeter";

/** WebRTC の映像。入力は下の Canvas が受けるので、ここは見せるだけ（pointer-events: none）。 */
function LiveVideo({ stream }: { stream: MediaStream }) {
  const ref = useRef<HTMLVideoElement>(null);
  useEffect(() => {
    const element = ref.current;
    if (!element) return;
    element.srcObject = stream;
    void element.play().catch(() => {});
    // フレームごとに計測する（対応しているブラウザだけ）
    const withCallback = element as HTMLVideoElement & { requestVideoFrameCallback?: (cb: () => void) => number };
    let cancelled = false;
    const loop = () => {
      if (cancelled) return;
      latencyMeter.markFrame();
      withCallback.requestVideoFrameCallback?.(loop);
    };
    withCallback.requestVideoFrameCallback?.(loop);
    return () => {
      cancelled = true;
    };
  }, [stream]);
  return <video ref={ref} className="live" muted playsInline autoPlay />;
}
```

`useSimulatorSocket` の呼び出しを `const { state, message, screen, send, video } = useSimulatorSocket(...)` に直す。

`styles.css` に足す。

```css
.device { position: relative; }
.device .live { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: contain; pointer-events: none; background: #000; }
```

JPEG の Canvas は下に残り、入力を受け続ける。映像が出ている間、Canvas は同じ大きさで裏にあるだけでよい。

- [ ] **Step 4: 型を確かめる**

Run: `export PATH=$HOME/.local/share/mise/installs/node/24.15.0/bin:$PATH && pnpm -r typecheck`
Expected: エラー無し。`RTCRtpReceiver` の拡張などで型が合わないときは、エラーの行だけ型の断言で直す。

- [ ] **Step 5: 実機とブラウザで確かめる**

Run: `make web && make agent && make run`。出た URL を Chrome で `?stats=1` 付きで開く。
Expected（上から順に）:
1. 数秒以内に画面が出る。JPEG から WebRTC の映像に切り替わっても、画面は黒くならない。
2. Session Manager のログに `[session …] CONNECTED`、sim-agent のログに `H.264 …x…` が出る。
3. ホームのアイコンをタップすると、左下の「タップ→表示」が出る。
4. 画面を止めたまま、別のタブで同じ URL を開いても、すぐ画面が出る（Review Focus 2）。
5. シミュレーターを横向きにしても、画面が復旧する（Review Focus 3）。見えない、または黒いなら、`encoder` の作り直しの不具合として Task 3 に戻る。
6. `chrome://webrtc-internals` で、`framesDecoded` が増え、`jitterBufferTarget` が 0 になっている。

- [ ] **Step 6: フォールバックを確かめる**

`Services/SessionManager/src/peer.ts` の `createViewerPeer` の `pc.setLocalDescription()` を一時的にコメントアウトして起動し、10 秒後も JPEG のまま普通に操作できることを確かめる（確かめたら戻す）。`RTCPeerConnection` が無いブラウザ（Chrome の DevTools のコンソールで `window.RTCPeerConnection = undefined` を、ページ読み込み前に差すのは難しいので、`start` の先頭の `typeof RTCPeerConnection === "undefined"` の判定を `true ||` で一時的に強制して確かめる）でも同じ（Review Focus 4）。

- [ ] **Step 7: Commit**

```bash
git add Apps/Web/src
git commit -m "feat: ブラウザで WebRTC の映像を表示し、つながらなければ JPEG のままにする"
```

---

### Task 7: Cloudflare TURN を使えるようにする

直接つながらない相手（会社の回線など）のための中継。資格情報の発行は Cloudflare の API。この Task は、人が Cloudflare で TURN のキーを作ってから始める。

**Files:**
- Modify: `Services/SessionManager/src/ice.ts`、`config.ts`、`main.ts`
- Create: `Services/SessionManager/test/ice.test.ts`
- Modify: `Tools/run-tunnel.sh`、`README.md`（環境変数の表）、`Docs/Setup.md`

**Interfaces:**
- Consumes: Task 5 の `IceServersProvider`。
- Produces: `cloudflareTurn(options: { keyId: string; apiToken: string; ttlSeconds?: number; fetch?: typeof fetch }): IceServersProvider`。環境変数 `CLOUDFLARE_TURN_KEY_ID`、`CLOUDFLARE_TURN_API_TOKEN`。

- [ ] **Step 1: TURN のキーを作る（人の作業）**

Cloudflare のダッシュボードで、Realtime → TURN Server からキーを作り、Key ID と API Token を `hq/secrets/web-ios-simulator/` の非公開ファイル（権限 600）に保存する。チャットには貼らない。

```bash
# 例（値は自分で入れる。この行をチャットに貼らない）
install -m 600 /dev/null ~/ghq/github.com/akidon0000/hq/secrets/web-ios-simulator/turn-key-id
install -m 600 /dev/null ~/ghq/github.com/akidon0000/hq/secrets/web-ios-simulator/turn-api-token
```

- [ ] **Step 2: 発行の API を手で確かめる**

Run:
```bash
curl -sS -X POST "https://rtc.live.cloudflare.com/v1/turn/keys/$(cat ~/ghq/github.com/akidon0000/hq/secrets/web-ios-simulator/turn-key-id)/credentials/generate-ice-servers" \
  -H "Authorization: Bearer $(cat ~/ghq/github.com/akidon0000/hq/secrets/web-ios-simulator/turn-api-token)" \
  -H "Content-Type: application/json" -d '{"ttl": 3600}' | sed -E 's/("(username|credential)":")[^"]+/\1***/g'
```
Expected: `iceServers` の配列が返る（資格情報は伏せて出す）。形が違うときは、次の Step の `parse` の部分を、実際の形に合わせて直す。

- [ ] **Step 3: 失敗するテストを書く**

`Services/SessionManager/test/ice.test.ts`:

```ts
import assert from "node:assert/strict";
import { test } from "node:test";
import { cloudflareTurn } from "../src/ice.ts";

test("Cloudflare の API を叩いて、iceServers をそのまま返す", async () => {
  const calls: { url: string; init: RequestInit }[] = [];
  const provider = cloudflareTurn({
    keyId: "KEY",
    apiToken: "TOKEN",
    ttlSeconds: 600,
    fetch: (async (url: string, init: RequestInit) => {
      calls.push({ url, init });
      return new Response(JSON.stringify({ iceServers: [{ urls: ["stun:s"] }, { urls: ["turn:t:3478?transport=udp"], username: "u", credential: "p" }] }), { status: 201 });
    }) as unknown as typeof fetch,
  });
  const servers = await provider();
  assert.equal(servers.length, 2);
  assert.equal(calls[0]!.url, "https://rtc.live.cloudflare.com/v1/turn/keys/KEY/credentials/generate-ice-servers");
  assert.equal((calls[0]!.init.headers as Record<string, string>).Authorization, "Bearer TOKEN");
  assert.deepEqual(JSON.parse(calls[0]!.init.body as string), { ttl: 600 });
});

test("API が失敗したら、STUN だけで続ける（映像を止めない）", async () => {
  const provider = cloudflareTurn({ keyId: "K", apiToken: "T", fetch: (async () => new Response("no", { status: 500 })) as unknown as typeof fetch });
  const servers = await provider();
  assert.deepEqual(servers, [{ urls: ["stun:stun.cloudflare.com:3478"] }]);
});
```

- [ ] **Step 4: 失敗を確かめる**

Run: `export PATH=$HOME/.local/share/mise/installs/node/24.15.0/bin:$PATH && cd Services/SessionManager && pnpm test`
Expected: `ice.test.ts` が FAIL（`cloudflareTurn` が無い）。

- [ ] **Step 5: 実装する**

`ice.ts` の末尾に足す。

```ts
/** Cloudflare の TURN。呼ぶたびに、短命の資格情報を発行する。失敗したら STUN だけで続ける。 */
export function cloudflareTurn(options: { keyId: string; apiToken: string; ttlSeconds?: number; fetch?: typeof fetch }): IceServersProvider {
  const doFetch = options.fetch ?? fetch;
  return async () => {
    try {
      const response = await doFetch(`https://rtc.live.cloudflare.com/v1/turn/keys/${options.keyId}/credentials/generate-ice-servers`, {
        method: "POST",
        headers: { Authorization: `Bearer ${options.apiToken}`, "Content-Type": "application/json" },
        body: JSON.stringify({ ttl: options.ttlSeconds ?? 3600 }),
      });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const body = (await response.json()) as { iceServers?: RtcIceServer[] };
      if (!body.iceServers?.length) throw new Error("iceServers が空");
      return body.iceServers;
    } catch (error) {
      console.warn(`[webrtc] TURN の資格情報を発行できなかった。STUN だけで続ける: ${error instanceof Error ? error.message : error}`);
      return stunOnly();
    }
  };
}
```

- [ ] **Step 6: 設定と組み立て**

`config.ts` の `config` に足す。

```ts
  /** Cloudflare の TURN（ADR 0020）。両方あれば使う。無ければ STUN だけ。 */
  turnKeyId: env.CLOUDFLARE_TURN_KEY_ID,
  turnApiToken: env.CLOUDFLARE_TURN_API_TOKEN,
```

`main.ts` の import に `import { cloudflareTurn, stunOnly } from "./ice.ts";` を足し、`new SessionManager(...)` の `options` に次を足す。

```ts
  iceServers: config.turnKeyId && config.turnApiToken ? cloudflareTurn({ keyId: config.turnKeyId, apiToken: config.turnApiToken }) : stunOnly,
```

`Tools/run-tunnel.sh` の `export PORT=8788` の前に足す。

```bash
SECRETS_DIR="$(dirname "$TOKEN_FILE")"
if [[ -r "$SECRETS_DIR/turn-key-id" && -r "$SECRETS_DIR/turn-api-token" ]]; then
  export CLOUDFLARE_TURN_KEY_ID="$(cat "$SECRETS_DIR/turn-key-id")"
  export CLOUDFLARE_TURN_API_TOKEN="$(cat "$SECRETS_DIR/turn-api-token")"
fi
```

`README.md` の環境変数の表に、`CLOUDFLARE_TURN_KEY_ID` と `CLOUDFLARE_TURN_API_TOKEN`（Cloudflare の TURN。無ければ STUN だけ）の 2 行を足す。表の列の形は、既存の行に合わせる。

- [ ] **Step 7: テストと型を確かめる**

Run: `export PATH=$HOME/.local/share/mise/installs/node/24.15.0/bin:$PATH && cd Services/SessionManager && pnpm test && pnpm typecheck`
Expected: すべて PASS。

- [ ] **Step 8: 実際に中継を通す（人の作業を含む）**

`Tools/run-tunnel.sh` で動かし、スマホの回線（Wi-Fi を切る）から固定 URL を `?stats=1` 付きで開く。`chrome://webrtc-internals`（またはスマホなら、Session Manager のログ）で、選ばれた候補の種類を確かめる。
Expected: 映像が出る。直接（`host` / `srflx`）か中継（`relay`）かが分かる。分からなければ、`peer.ts` の `pc.getSelectedCandidatePair()` を `onState("connected")` のときにログに出す 1 行を足す。

- [ ] **Step 9: Commit**

```bash
git add Services/SessionManager/src Services/SessionManager/test/ice.test.ts Tools/run-tunnel.sh README.md
git commit -m "feat: Cloudflare の TURN の資格情報を発行して、WebRTC の中継に使えるようにする"
```

---

### Task 8: 再計測と、記録の更新

**Files:**
- Modify: `Docs/WebRTC.md`、`Docs/Overview.md`、`Docs/adr/0020-send-video-over-webrtc.md`、`Docs/adr/README.md`

- [ ] **Step 1: 再計測する（人の作業を含む）**

Task 1 の Step 6 と同じ 2 条件（LAN と、スマホ回線）で、WebRTC のとき（`?stats=1`）の中央値と fps を取る。比べるために、同じ画面・同じ場所を 10 回タップする。比較用に JPEG に戻したいときは、`Apps/Web/src/rtc/useSimulatorSocket.ts` の `rtcRef.current.start();` を一時的にコメントアウトする。

- [ ] **Step 2: 設計書を実測に合わせる**

`Docs/WebRTC.md` を、次のとおり直す。
- 5 の「ICE の再起動を 1 回試し」は実装しない（切れたら JPEG に戻り、次の `rtcStart` でやり直す）。済み（計画の作成時に直した）。
- 6 の「数値の目標は測ったあとに書く」の下に、JPEG と WebRTC の実測（中央値、fps、帯域）を条件ごとの表で足し、目標を書く。
- 7 の「実装の順番」を、実際の順（計測 → 型 → Agent → peer → 配線 → ブラウザ → TURN → 再計測）に直す。
- 「テスト」の記述を、「`node:test` で `frames`、`peer`（同じプロセスの受け手）、`sessions`（偽の Agent と peer）、`ice` を確かめる。実際の映像と遅延は実機で測る」に直す。

- [ ] **Step 3: 実装の全体像を直す**

`Docs/Overview.md` に、映像の経路（H.264 → RTP）、バイナリの 1 バイト目のタグ、`rtcStart` / `answer` / `candidate` / `rtcStop` と `offer` / `candidate` / `rtc` のメッセージ、`video` / `keyframe` コマンドを足す。構成図の「WS（JSON と JPEG）」を「WS（JSON、JPEG、H.264）」にし、ブラウザと Session Manager の間に WebRTC の線を足す。

- [ ] **Step 4: ADR に結果を書く**

`Docs/adr/0020-send-video-over-webrtc.md` の Consequences に、実測の結果（遅延が縮んだか、TURN 経由の割合、`node-datachannel` が動いたこと）を足し、「未確認」の項目を消す。遅延が縮まなかった場合は、その事実を書き、次の手（入力を DataChannel に移す、符号化の設定、JPEG に戻す）を別の ADR に分ける。

- [ ] **Step 5: Commit**

```bash
git add Docs
git commit -m "docs: WebRTC 移行の実測と実装に合わせて、設計書と全体像を直す"
```

---

## Self-Review

**1. 仕様の網羅**

| 仕様 | タスク |
|---|---|
| 1 変えるもの（映像だけ、操作は WebSocket のまま、JPEG を残す） | 3、5、6 |
| 2 映像の経路（VideoToolbox、ヘッダー、閲覧者ごとの RTP、`video` 要素、`jitterBufferTarget`、入室時のキーフレーム） | 3、4、5、6 |
| 3 シグナリング（`/ws/<ID>` に offer / answer / candidate） | 2、5、6 |
| 4 ICE と TURN（Cloudflare、短命の資格情報、トークンは非公開ファイル、経路のログ） | 7 |
| 5 失敗時（10 秒で JPEG、切れたら JPEG、H.264 が出ないとき JPEG） | 5（`failed`）、6（10 秒のタイマー）。H.264 が出ないとき: JPEG は並行して流れ続けるので、peer が `connected` にならなければ映像は JPEG のまま（追加の実装は要らない）。**ICE の再起動 1 回は入れていない**（YAGNI。切れたら JPEG に戻り、次の `rtcStart` でやり直せる。仕様の 5 を Task 8 で「再起動はせず JPEG に戻る」に直す） |
| 6 成功の基準（ベースライン、2 条件、2 指標） | 1、8 |
| 8 リスク（ライブラリ、符号化の遅延、キーフレーム、止まった画面） | ライブラリは検証済み。キーフレームと止まった画面は 3、5、6 |

**2. プレースホルダー:** Task 3 の Step 6 の空の `onVideo` は、Task 5 の Step 4 で置き換える（置き換え先が書いてある）。それ以外に TBD は無い。

**3. 型と名前の一貫:** `AgentFrame`（Task 2）→ `agent.ts`・`sessions.ts`（3、5）。`ViewerPeerLike` / `PeerFactory` / `PeerEvents`（4）→ `sessions.ts` のテスト（5）。`ClientSignal`（2）→ peer・sessions・ブラウザ。`IceServersProvider`（5）→ `cloudflareTurn`（7）。`latencyMeter`（1）→ `LiveVideo`（6）。`setVideo` / `requestKeyframe`（Swift、3）と `video` / `keyframe` コマンド（2、5）は同じ綴り。

**4. Review Focus:** 1（Task 5 のテスト）、2（Task 3 の Step 9、Task 6 の Step 5-4）、3（Task 6 の Step 5-5）、4（Task 6 の Step 6）、5（Task 5 のテスト）。
