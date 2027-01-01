import assert from "node:assert/strict";
import { test, type TestContext } from "node:test";
import type WebSocket from "ws";
import type { AgentEvent, ClientSignal, JoinResult } from "@wis/protocol";
import type { AgentClient } from "../src/hosts/agent.ts";
import type { PeerEvents, VideoFrame, ViewerPeerLike } from "../src/hosts/peer.ts";
import { Fleet } from "../src/hosts/fleet.ts";
import { LocalHost, type LocalHostOptions } from "../src/hosts/localHost.ts";
import { SessionManager } from "../src/sessions/sessions.ts";
import { FakeAgent, FakeViewer, tick } from "./fakes.ts";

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

function build(options: Omit<LocalHostOptions, "createAgent">, agents: FakeAgent[]) {
  const fleet = new Fleet();
  const manager = new SessionManager(fleet, () => "http://test", { idleSeconds: 60, iceServers: async () => [] });
  fleet.add(new LocalHost({ ...options, createAgent: (slot) => agents[slot] as unknown as AgentClient }).start());
  return { fleet, manager };
}

async function setup(t: TestContext) {
  const agent = new FakeAgent();
  const peers: FakePeer[] = [];
  const { manager } = build(
    {
      size: 1,
      createPeer: (events) => {
        const peer = new FakePeer(events);
        peers.push(peer);
        return peer;
      },
    },
    [agent],
  );
  await tick();
  agent.prepared();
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
  const { manager } = build({ size: 1, deviceSlotOffset: 8 }, [agent]);
  t.after(() => manager.shutdown());
  await tick();
  assert.equal(agent.prepares()[0]!.deviceName, "WebIOSSim iPhone 17 Pro #9");
  agent.prepared();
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
  assert.equal(session.viewers.size - session.viewers.participants, 1);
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

async function setupPool(t: TestContext, size: number) {
  const agents = Array.from({ length: size }, () => new FakeAgent());
  const { fleet, manager } = build({ size }, agents);
  t.after(() => manager.shutdown());
  await tick();
  return { agents, agent: agents[0]!, fleet, manager };
}
const sessionId = (result: JoinResult) => {
  assert.equal(result.kind, "session");
  return result.kind === "session" ? result.session.id : "";
};
const ticketOf = (result: JoinResult) => {
  assert.equal(result.kind, "waiting");
  return result.kind === "waiting" ? result.ticket : "";
};

test("ADR 0023: 準備中に来た人は待機列に入り、準備が済むと渡る", async (t) => {
  const { agent, manager } = await setupPool(t, 1);
  const ticket = ticketOf(await manager.join({}));
  agent.prepared();
  await tick();
  sessionId(manager.status(ticket));
});

test("ADR 0023: 終了した端末は、準備が済むまで次の人に渡らない", async (t) => {
  const { agent, manager } = await setupPool(t, 1);
  agent.prepared();
  await manager.terminate(sessionId(await manager.join({})));
  const waiting = await manager.join({});
  const ticket = ticketOf(waiting);
  assert.equal(waiting.kind === "waiting" && waiting.ahead, 1, "リセット中の端末を、前の 1 人と数える");
  await tick();
  assert.equal(manager.status(ticket).kind, "waiting");
  agent.prepared();
  await tick();
  sessionId(manager.status(ticket));
});

test("ADR 0023: 端末が 2 台なら、返却を待たずに別の端末を渡す", async (t) => {
  const { agents, manager } = await setupPool(t, 2);
  for (const agent of agents) {
    agent.prepared();
    await tick();
  }
  await manager.terminate(sessionId(await manager.join({})));
  const id = sessionId(await manager.join({}));
  assert.equal(manager.get(id)!.lease.label, "local #2");
});

test("ADR 0023: 終了が重なっても、準備は 1 回だけ", async (t) => {
  const { agent, manager } = await setupPool(t, 1);
  agent.prepared();
  const id = sessionId(await manager.join({}));
  assert.equal(await manager.terminate(id), true);
  assert.equal(await manager.terminate(id), false);
  await tick();
  assert.equal(agent.prepares().length, 2);
});

test("ADR 0023: 起動に失敗したセッションの端末も、準備からやり直す", async (t) => {
  const { agent, manager } = await setupPool(t, 1);
  agent.prepared();
  const id = sessionId(await manager.join({}));
  agent.reply({ type: "error", message: "起動できない", fatal: true });
  assert.equal(manager.get(id)!.state, "FAILED");
  await tick();
  assert.equal(agent.prepares().length, 2);
});

test("ADR 0023: whenAvailable は、最初の端末の準備が済むと解決する", async (t) => {
  const { agent, manager } = await setupPool(t, 1);
  let ready = false;
  void manager.whenAvailable().then(() => (ready = true));
  await tick();
  assert.equal(ready, false);
  agent.prepared();
  await tick();
  assert.equal(ready, true);
});

test("準備した機種と違う機種は、断る", async (t) => {
  const { agent, fleet, manager } = await setupPool(t, 1);
  agent.prepared();
  await assert.rejects(manager.create({ deviceType: "iPhone Air" }), /iPhone 17 Pro/);
  assert.equal(fleet.list()[0]!.slots[0]!.state, "AVAILABLE");
});

test("参加者が送れるのは操作の入力だけ。端末の準備や終了の命令は Agent に渡さない", async (t) => {
  const { agent, viewer } = await setup(t);
  const v = viewer();
  const before = agent.sent.length;
  v.say({ type: "prepare", requestId: "x", deviceName: "iPhone 17" });
  v.say({ type: "start", appPath: "/tmp/x.app" });
  v.say({ type: "stop" });
  v.say({ type: "video", enabled: false });
  v.say({ type: "ping" });
  v.say(null);
  assert.equal(agent.sent.length, before);
  for (const type of ["touch", "keyDown", "keyUp", "textInput", "button"]) v.say({ type });
  assert.equal(agent.sent.length, before + 5);
});

test("全員に WebRTC の映像が流れている間は、JPEG を受け取らない", async (t) => {
  const { agent, peers, session, viewer, watcher } = await setup(t);
  const v = viewer();
  v.say({ type: "rtcStart" });
  await tick();
  assert.equal(session.viewers.receivesJpeg, true);
  peers[0]!.connected = true;
  peers[0]!.events.onState("connected");
  assert.equal(session.viewers.receivesJpeg, false);
  agent.handlers.onFrame(jpegFrame(5));
  assert.equal(session.viewers.hasFrame, false);
  const w = watcher();
  assert.deepEqual(w.jpegs().map((b) => [...(b as Buffer)]), [[5]], "見るだけの人が来たら、すぐ最新の画面を出す");
  assert.equal(v.jpegs().length, 0);
  w.close();
  assert.equal(session.viewers.receivesJpeg, false);
});

test("起動中にタブを閉じた人の端末も、60 秒で空ける", async (t) => {
  const { agent, manager } = await setupPool(t, 1);
  agent.prepared();
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const id = sessionId(await manager.join({}));
  const v = new FakeViewer();
  manager.attach(manager.get(id)!, v as unknown as WebSocket);
  v.close();
  agent.reply({ type: "ready", udid: "u" });
  t.mock.timers.tick(60_000);
  assert.equal(manager.get(id)!.state, "TERMINATED");
});

test("起動が終わらないセッションは、時間で失敗にして端末を空ける", async (t) => {
  const { agent, manager } = await setupPool(t, 1);
  agent.prepared();
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const id = sessionId(await manager.join({}));
  manager.attach(manager.get(id)!, new FakeViewer() as unknown as WebSocket);
  t.mock.timers.tick(90_000);
  assert.equal(manager.get(id)!.state, "FAILED");
});

test("起動が済んだら、起動の時間切れでは終わらない", async (t) => {
  const { agent, manager } = await setupPool(t, 1);
  agent.prepared();
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const id = sessionId(await manager.join({}));
  manager.attach(manager.get(id)!, new FakeViewer() as unknown as WebSocket);
  agent.reply({ type: "ready", udid: "u" });
  t.mock.timers.tick(90_000);
  assert.equal(manager.get(id)!.state, "CONNECTED");
});

test("この Mac の端末を待つときは、別の Mac が空いても進まない", async (t) => {
  const { agent, fleet, manager } = await setupPool(t, 1);
  const other = new FakeAgent();
  const remote = new LocalHost({ id: "other", size: 1, createAgent: () => other as unknown as AgentClient });
  const info = remote.info.bind(remote);
  remote.info = () => ({ ...info(), local: false });
  fleet.add(remote.start());
  await tick();
  let ready = false;
  void manager.whenAvailable(true).then(() => (ready = true));
  other.prepared();
  await tick();
  assert.equal(ready, false);
  agent.prepared();
  await tick();
  assert.equal(ready, true);
});

test("遅い閲覧者には途中の画面を捨てるが、最後の 1 枚は届ける", async (t) => {
  const { agent, viewer } = await setup(t);
  const v = viewer();
  t.mock.timers.enable({ apis: ["setTimeout"] });
  v.bufferedAmount = 2_000_000;
  agent.handlers.onFrame(jpegFrame(1));
  agent.handlers.onFrame(jpegFrame(2));
  assert.equal(v.jpegs().length, 0);
  v.bufferedAmount = 0;
  t.mock.timers.tick(200);
  assert.deepEqual(v.jpegs().map((b) => [...(b as Buffer)]), [[2]]);
});
