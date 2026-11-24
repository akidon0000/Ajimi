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
  failSignals = false;
  readonly events: PeerEvents;
  constructor(events: PeerEvents) {
    this.events = events;
  }
  start() {
    this.started = true;
    this.events.onSignal({ type: "offer", sdp: "fake-offer", iceServers: [] });
  }
  handleSignal(signal: ClientSignal) {
    if (this.failSignals) throw new Error("Remote description has no ICE user fragment");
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
  const watcher = () => {
    const v = new FakeViewer();
    manager.attach(session, v as unknown as WebSocket, true);
    return v;
  };
  return { agent, peers, manager, session, viewer, watcher };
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

test("deviceSlotOffset を指定すると、端末の名前の番号がずれる（稼働中のサービスと端末が衝突しない）", async (t) => {
  const agent = new FakeAgent();
  const manager = new SessionManager(() => agent as unknown as AgentClient, () => "http://test", {
    idleSeconds: 60,
    maxSessions: 1,
    deviceSlotOffset: 8,
  });
  t.after(() => manager.shutdown());
  await manager.create({});
  const start = agent.sent.find((c) => c.type === "start") as { deviceName?: string } | undefined;
  assert.equal(start?.deviceName, "WebIOSSim iPhone 17 Pro #9");
});

test("C1: 不正な answer / candidate で peer が例外を投げても、プロセスは落ちず、peer を止めて JPEG に戻す", async (t) => {
  const { peers, viewer } = await setup(t);
  const v = viewer();
  v.say({ type: "rtcStart" });
  await tick();
  peers[0]!.failSignals = true;
  v.say({ type: "answer", sdp: "x" });
  await tick();
  assert.equal(peers[0]!.closed, true);
  assert.ok(v.json().some((e) => e.type === "rtc" && (e as { state?: string }).state === "failed"));
});

test("C1: sdp や candidate が文字列でない answer / candidate は、peer に渡さずに捨てる", async (t) => {
  const { peers, viewer } = await setup(t);
  const v = viewer();
  v.say({ type: "rtcStart" });
  await tick();
  v.say({ type: "answer" });
  v.say({ type: "answer", sdp: 42 });
  v.say({ type: "candidate", candidate: "c" });
  v.say({ type: "candidate", mid: "0" });
  await tick();
  assert.deepEqual(peers[0]!.signals, []);
  assert.equal(peers[0]!.closed, false);
});

test("I3: rtcStop で JPEG に戻るとき、WebRTC の間に更新された最新の画面を送り直す", async (t) => {
  const { agent, peers, viewer } = await setup(t);
  const v = viewer();
  v.say({ type: "rtcStart" });
  await tick();
  peers[0]!.connected = true;
  peers[0]!.events.onState("connected");
  agent.handlers.onFrame(jpegFrame(7)); // WebRTC の間は送らないが、最新として覚える
  assert.equal(v.jpegs().length, 0);
  v.say({ type: "rtcStop" });
  assert.deepEqual(v.jpegs().map((b) => [...(b as Buffer)]), [[7]]);
});

test("I3: peer が failed になって JPEG に戻るときも、最新の画面を送り直す", async (t) => {
  const { agent, peers, viewer } = await setup(t);
  const v = viewer();
  v.say({ type: "rtcStart" });
  await tick();
  peers[0]!.connected = true;
  peers[0]!.events.onState("connected");
  agent.handlers.onFrame(jpegFrame(9));
  peers[0]!.connected = false;
  peers[0]!.events.onState("failed");
  assert.deepEqual(v.jpegs().map((b) => [...(b as Buffer)]), [[9]]);
});

test("ADR 0022: 見るだけの人は、画面を受け取るが、入力は端末に渡さない", async (t) => {
  const { agent, session, viewer, watcher } = await setup(t);
  viewer();
  const w = watcher();
  const before = agent.commands("touch").length;
  w.say({ type: "touch", action: "tap", x: 0.5, y: 0.5 });
  w.say({ type: "button", name: "home" });
  assert.equal(agent.commands("touch").length, before);
  assert.equal(agent.commands("button").length, 0);
  assert.equal(session.watchers.size, 1);
});

test("ADR 0022: 見るだけの人は、操作時刻・状態・WebRTC に触らない", async (t) => {
  const { session, peers, viewer, watcher } = await setup(t);
  const v = viewer();
  session.lastActivity = 12345;
  const w = watcher();
  w.say({ type: "rtcStart" });
  await tick();
  assert.equal(session.lastActivity, 12345);
  assert.equal(session.state, "CONNECTED");
  assert.equal(peers.length, 0);
  v.say({ type: "touch", action: "tap", x: 0, y: 0 });
  assert.notEqual(session.lastActivity, 12345);
});

test("ADR 0022: 操作している人が抜けたら、見るだけの人が残っていても端末を空ける方に進む", async (t) => {
  const { session, viewer, watcher } = await setup(t);
  const v = viewer();
  watcher();
  v.close();
  assert.equal(session.state, "DISCONNECTED");
  assert.ok(session.idleTimer);
});

test("ADR 0022: 見るだけの人が抜けても、操作している人の状態は変わらない", async (t) => {
  const { session, viewer, watcher } = await setup(t);
  viewer();
  const w = watcher();
  w.close();
  assert.equal(session.state, "CONNECTED");
  assert.equal(session.viewers.size, 1);
});

test("ADR 0022: 見るだけの人だけでは、READY のまま CONNECTED にならない", async (t) => {
  const { session, watcher } = await setup(t);
  watcher();
  assert.equal(session.state, "READY");
});
