import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, statSync } from "node:fs";
import { EventEmitter } from "node:events";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import type { Duplex } from "node:stream";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";
import WebSocket from "ws";
import type { JoinResult, SlotState } from "@wis/protocol";
import type { AgentClient } from "../src/hosts/agent.ts";
import { Fleet } from "../src/hosts/fleet.ts";
import { HostGateway } from "../src/hosts/hostGateway.ts";
import { HostLink, hostUrl } from "../src/hosts/hostLink.ts";
import { HostRegistry } from "../src/hosts/hostRegistry.ts";
import { LocalHost } from "../src/hosts/localHost.ts";
import type { PeerEvents, ViewerPeerLike } from "../src/hosts/peer.ts";
import { RemoteHost } from "../src/hosts/remoteHost.ts";
import { SessionManager } from "../src/sessions/sessions.ts";
import { FakeAgent, FakeViewer } from "./fakes.ts";

const deviceType = "iPhone 17 Pro";
const until = async (condition: () => boolean, what: string) => {
  const deadline = Date.now() + 3_000;
  while (!condition()) {
    if (Date.now() > deadline) assert.fail(`時間内に起きなかった: ${what}`);
    await new Promise((done) => setTimeout(done, 5));
  }
};

/** 受付。port を渡すと、同じ場所で立て直せる（再起動の代わり） */
async function startServer(t: TestContext, options: { registry?: HostRegistry; port?: number; graceMs?: number } = {}) {
  const registry = options.registry ?? new HostRegistry();
  const fleet = new Fleet();
  const sessions = new SessionManager(fleet, () => "http://test", { idleSeconds: 60, iceServers: async () => [{ urls: ["stun:x"] }] });
  const gateway = new HostGateway({ fleet, registry, deviceType, graceMs: options.graceMs });
  const server = createServer();
  const sockets = new Set<Duplex>();
  server.on("connection", (socket) => sockets.add(socket));
  server.on("upgrade", (req, socket, head) => gateway.handleUpgrade(req, socket, head));
  await new Promise<void>((done) => server.listen(options.port ?? 0, "127.0.0.1", done));
  const port = (server.address() as AddressInfo).port;
  const stop = async () => {
    sessions.shutdown();
    await new Promise((done) => {
      server.close(done);
      for (const socket of sockets) socket.destroy();
    });
  };
  t.after(stop);
  return { registry, fleet, sessions, gateway, port, url: `http://127.0.0.1:${port}`, stop };
}

type FakePeer = ViewerPeerLike & { events: PeerEvents; signals: unknown[]; frames: number; closed: boolean; connected: boolean };

/** 端末を載せる Mac。本物の WebSocket で受付につなぐ */
function startHost(t: TestContext, url: string, joinToken: string | undefined, options: { name?: string; size?: number; key?: string; releaseAfterMs?: number; deviceType?: string } = {}) {
  const agents = Array.from({ length: options.size ?? 1 }, () => new FakeAgent({ autoPrepare: true }));
  const peers: FakePeer[] = [];
  const host = new LocalHost({
    name: options.name ?? "mac",
    size: agents.length,
    createAgent: (slot) => agents[slot] as unknown as AgentClient,
    createPeer: (events) => {
      const peer: FakePeer = {
        events,
        signals: [],
        frames: 0,
        closed: false,
        connected: false,
        start: () => events.onSignal({ type: "offer", sdp: "sdp", iceServers: [] }),
        handleSignal: (signal) => void peer.signals.push(signal),
        sendFrame: () => void peer.frames++,
        isConnected: () => peer.connected,
        close: () => void (peer.closed = true),
      };
      peers.push(peer);
      return peer;
    },
  }).start();
  const errors: string[] = [];
  const link = new HostLink({
    url,
    key: options.key ?? `key-${options.name ?? "mac"}`,
    joinToken,
    host,
    deviceType: options.deviceType ?? deviceType,
    releaseAfterMs: options.releaseAfterMs,
    retryMs: 20,
    onFatal: (message) => errors.push(message),
  });
  link.start();
  t.after(() => link.stop());
  return { agents, agent: agents[0]!, peers, host, link, errors };
}

const free = (fleet: Fleet) => fleet.list().flatMap((h) => (h.connected ? h.slots : [])).filter((s) => s.state === "AVAILABLE").length;
const sessionId = (result: JoinResult) => {
  assert.equal(result.kind, "session");
  return result.kind === "session" ? result.session.id : "";
};
const view = (sessions: SessionManager, id: string) => {
  const viewer = new FakeViewer();
  sessions.attach(sessions.get(id)!, viewer as unknown as WebSocket);
  return viewer;
};

test("別の Mac の端末を借りて、画面・操作・返却が通る", async (t) => {
  const { fleet, sessions, registry, url } = await startServer(t);
  const { agent } = startHost(t, url, registry.joinToken, { name: "book" });
  await until(() => free(fleet) === 1, "端末の準備");
  const id = sessionId(await sessions.join({}));
  await until(() => agent.commands("start").length === 1, "アプリの起動");
  agent.reply({ type: "screen", width: 10, height: 20 });
  agent.reply({ type: "ready", udid: "u" });
  await until(() => sessions.get(id)!.state === "READY", "ready");
  assert.equal(sessions.list()[0]!.device, "book #1");

  const viewer = view(sessions, id);
  viewer.say({ type: "touch", action: "tap", x: 0.5, y: 0.5 });
  await until(() => agent.commands("touch").length === 1, "タップ");
  agent.handlers.onFrame({ kind: "jpeg", jpeg: Buffer.from([1, 2, 3]) });
  await until(() => viewer.jpegs().length === 1, "JPEG");
  assert.deepEqual([...(viewer.jpegs()[0] as Buffer)], [1, 2, 3]);

  await sessions.terminate(id);
  assert.equal(free(fleet), 0, "返却した直後は貸せない");
  await until(() => agent.prepares().length === 2, "消去");
  await until(() => free(fleet) === 1, "準備のやり直し");
});

test("見る人がいない間と、WebRTC が流れている間は、JPEG を受付へ送らない。映像は Mac から直接送る", async (t) => {
  const { fleet, sessions, registry, url } = await startServer(t);
  const { agent, peers } = startHost(t, url, registry.joinToken);
  await until(() => free(fleet) === 1, "端末の準備");
  const id = sessionId(await sessions.join({}));
  await until(() => agent.commands("start").length === 1, "アプリの起動");
  agent.reply({ type: "ready", udid: "u" });
  agent.handlers.onFrame({ kind: "jpeg", jpeg: Buffer.from([1]) });
  await until(() => sessions.get(id)!.state === "READY", "ready");
  assert.equal(sessions.get(id)!.viewers.hasFrame, false);

  const viewer = view(sessions, id);
  await until(() => viewer.jpegs().length === 1, "見る人が来たら、最新の 1 枚");
  viewer.say({ type: "rtcStart" });
  await until(() => viewer.json().some((e) => e.type === "offer"), "offer");
  viewer.say({ type: "answer", sdp: "a" });
  await until(() => peers[0]!.signals.length === 1, "answer");
  agent.handlers.onFrame({ kind: "h264", data: Buffer.from([0]), keyframe: true, timestampMs: 1 });
  assert.equal(peers[0]!.frames, 1);
  peers[0]!.connected = true;
  peers[0]!.events.onState("connected");
  await until(() => viewer.json().some((e) => e.type === "rtc"), "WebRTC がつながる");
  viewer.say({ type: "textInput", text: "x" });
  await until(() => agent.commands("textInput").length === 1, "ここまでの命令が届く");
  agent.handlers.onFrame({ kind: "jpeg", jpeg: Buffer.from([2]) });
  peers[0]!.events.onState("failed");
  await until(() => viewer.jpegs().length === 2, "失敗したら JPEG に戻る");
  assert.deepEqual([...(viewer.jpegs()[1] as Buffer)], [2]);
  assert.equal(peers[0]!.closed, true);
});

test("Mac mini 4 台分と MacBook 2 台分に、割合どおりに分かれる。割り当て停止にすると新しい人は来ない", async (t) => {
  const { fleet, sessions, registry, gateway, url } = await startServer(t);
  startHost(t, url, registry.joinToken, { name: "mini", size: 4 });
  startHost(t, url, registry.joinToken, { name: "book", size: 2 });
  await until(() => free(fleet) === 6, "端末の準備");
  const devices = async (n: number) => {
    for (let i = 0; i < n; i++) sessionId(await sessions.join({}));
    return sessions.list().map((s) => s.device!.split(" ")[0]);
  };
  assert.equal((await devices(3)).filter((d) => d === "mini").length, 2);
  const mini = fleet.list().find((h) => h.name === "mini")!.id;
  assert.equal(gateway.setPaused(mini, true), true);
  assert.equal((await devices(1)).filter((d) => d === "book").length, 2);
  assert.equal((await sessions.join({})).kind, "waiting", "mini に空きがあっても割り当てない");
  gateway.setPaused(mini, false);
  await until(() => sessions.list().length === 5, "再開すると、待っている人に渡る");
});

test("1 台の Mac が落ちても、もう 1 台のセッションは続き、新しい人はそちらに入る", async (t) => {
  const { fleet, sessions, registry, url } = await startServer(t, { graceMs: 50 });
  const hosts = { a: startHost(t, url, registry.joinToken, { name: "a", size: 2 }), b: startHost(t, url, registry.joinToken, { name: "b", size: 2 }) };
  await until(() => free(fleet) === 4, "端末の準備");
  const ids = [sessionId(await sessions.join({})), sessionId(await sessions.join({}))];
  const onA = ids.find((id) => sessions.get(id)!.lease.label.startsWith("a"))!;
  const onB = ids.find((id) => id !== onA)!;
  hosts.a.link.stop();
  await until(() => sessions.get(onA)!.state === "FAILED", "落ちた Mac のセッションが終わる");
  assert.match(sessions.get(onA)!.message!, /接続が切れた/);
  assert.equal(sessions.get(onB)!.state, "STARTING");
  assert.match(sessions.get(sessionId(await sessions.join({})))!.lease.label, /^b/);
});

test("接続が一度切れても、すぐ戻ればセッションは続き、切れている間の出来事も届く", async (t) => {
  const { fleet, sessions, registry, url } = await startServer(t);
  const { agent, link } = startHost(t, url, registry.joinToken);
  await until(() => free(fleet) === 1, "端末の準備");
  const id = sessionId(await sessions.join({}));
  await until(() => agent.commands("start").length === 1, "アプリの起動");
  link.disconnect();
  agent.reply({ type: "ready", udid: "u" });
  await until(() => sessions.get(id)!.state === "READY", "つなぎ直したあとの ready");
  assert.equal(agent.prepares().length, 1, "消去していない");
});

test("切れている間に終わったセッションの端末は、つなぎ直したときに消去する", async (t) => {
  const { fleet, sessions, registry, url } = await startServer(t);
  const { agent, link } = startHost(t, url, registry.joinToken);
  await until(() => free(fleet) === 1, "端末の準備");
  const id = sessionId(await sessions.join({}));
  await until(() => agent.commands("start").length === 1, "アプリの起動");
  link.disconnect();
  await until(() => !fleet.list()[0]!.connected, "切断");
  await sessions.terminate(id);
  await until(() => agent.prepares().length === 2, "消去");
});

test("受付が再起動したら、使用中だった端末は消去し、同じ鍵でつなぎ直す", async (t) => {
  const first = await startServer(t);
  const { agent } = startHost(t, first.url, first.registry.joinToken);
  await until(() => free(first.fleet) === 1, "端末の準備");
  sessionId(await first.sessions.join({}));
  await until(() => agent.commands("start").length === 1, "アプリの起動");
  first.fleet.shutdown = () => {}; // 突然落ちた想定。返却を伝えずに切れる
  await first.stop();
  const second = await startServer(t, { registry: first.registry, port: first.port });
  await until(() => agent.prepares().length === 2, "消去");
  await until(() => free(second.fleet) === 1, "新しい受付で貸せる");
});

test("受付と長く切れたら、Mac は使用中の端末を自分で消去する", async (t) => {
  const { fleet, sessions, registry, url, stop } = await startServer(t);
  const { agent } = startHost(t, url, registry.joinToken, { releaseAfterMs: 50 });
  await until(() => free(fleet) === 1, "端末の準備");
  sessionId(await sessions.join({}));
  await until(() => agent.commands("start").length === 1, "アプリの起動");
  fleet.shutdown = () => {};
  await stop();
  await until(() => agent.prepares().length === 2, "消去");
});

test("参加用トークンが違う Mac は断る。登録したあとは、鍵だけでつながる", async (t) => {
  const { fleet, registry, url } = await startServer(t);
  const bad = startHost(t, url, "wrong", { name: "bad" });
  await until(() => bad.errors.length === 1, "断られる");
  assert.match(bad.errors[0]!, /トークン/);
  const first = startHost(t, url, registry.joinToken, { name: "book" });
  await until(() => free(fleet) === 1, "登録");
  first.link.stop();
  await until(() => !fleet.list()[0]!.connected, "切断");
  startHost(t, url, undefined, { name: "book" });
  await until(() => free(fleet) === 1, "鍵だけでつながる");
  assert.equal(fleet.list().length, 1);
});

test("無効にした Mac は切れ、セッションは終わり、同じ鍵ではつながらない", async (t) => {
  const { fleet, sessions, registry, gateway, url } = await startServer(t);
  const { errors } = startHost(t, url, registry.joinToken);
  await until(() => free(fleet) === 1, "端末の準備");
  const id = sessionId(await sessions.join({}));
  assert.equal(gateway.revoke(fleet.list()[0]!.id), true);
  assert.equal(sessions.get(id)!.state, "FAILED");
  assert.equal(fleet.list().length, 0);
  await until(() => errors.length === 1, "Mac 側に理由が出る");
  const again = startHost(t, url, undefined);
  await until(() => again.errors.length === 1, "断られる");
});

test("機種の違う Mac は、理由を出して断る", async (t) => {
  const { fleet, registry, url } = await startServer(t);
  const { errors } = startHost(t, url, registry.joinToken, { deviceType: "iPhone Air" });
  await until(() => errors.length === 1, "断られる");
  assert.match(errors[0]!, /iPhone 17 Pro/);
  assert.ok(fleet.list().every((h) => !h.connected));
});

test("登録済みの Mac が壊れたメッセージを送っても、受付は落ちず、その接続だけを切る", async (t) => {
  const { fleet, registry, url } = await startServer(t);
  for (const bad of ["{", "null", '{"type":"hello"}', '{"type":"hello","version":1,"deviceType":"iPhone 17 Pro","name":"x","slots":[null],"leases":[],"machine":{}}']) {
    const ws = new WebSocket(hostUrl(url), { headers: { authorization: "Bearer k", "x-wis-join-token": registry.joinToken } });
    await new Promise((open) => ws.once("open", open));
    const closed = new Promise((done) => ws.once("close", done));
    ws.send(bad);
    await closed;
  }
  assert.ok(fleet.list().every((h) => !h.connected));
});

test("暗号化しない接続は、同じ Mac の中だけ", () => {
  assert.equal(hostUrl("https://ios.example.com/"), "wss://ios.example.com/hosts/connect");
  assert.equal(hostUrl("http://localhost:8787"), "ws://localhost:8787/hosts/connect");
  assert.throws(() => hostUrl("http://192.168.1.5:8787"), /https/);
});

test("登録はファイルに残り、鍵そのものは書かない。ファイルは本人だけが読める", (t) => {
  const dir = mkdtempSync(join(tmpdir(), "wis-hosts-"));
  t.after(() => rmSync(dir, { recursive: true }));
  const file = join(dir, "hosts.json");
  const registry = new HostRegistry(file);
  const host = registry.authenticate("my-secret-key", registry.joinToken)!;
  registry.setPaused(host.id, true);
  assert.equal(readFileSync(file, "utf8").includes("my-secret-key"), false);
  assert.equal(statSync(file).mode & 0o777, 0o600);
  const reloaded = new HostRegistry(file);
  assert.equal(reloaded.joinToken, registry.joinToken);
  assert.equal(reloaded.authenticate("my-secret-key")?.id, host.id);
  assert.equal(reloaded.isPaused(host.id), true);
  assert.equal(reloaded.authenticate("other-key"), undefined);
});

test("Mac 10 台・100 端末で、出入りと切断をくり返しても、同じ端末を 2 人に貸さず、消去前の端末を貸さない", async (t) => {
  const { fleet, sessions, registry, url } = await startServer(t);
  const hosts = Array.from({ length: 10 }, (_, i) => startHost(t, url, registry.joinToken, { name: `m${i}`, size: 10 }));
  await until(() => free(fleet) === 100, "100 端末の準備");
  const agents = hosts.flatMap((h) => h.agents);
  // start は、必ず消去（prepare）の直後に 1 回だけ届く
  const violations = () => agents.filter((a) => {
    const order = a.sent.filter((c) => c.type === "prepare" || c.type === "start").map((c) => c.type);
    return order.some((type, i) => type === "start" && order[i - 1] !== "prepare");
  });
  let seed = 7;
  const random = (n: number) => (seed = (seed * 48271) % 2147483647) % n;
  for (let round = 0; round < 60; round++) {
    await Promise.all(Array.from({ length: 5 }, () => sessions.join({})));
    const active = sessions.list().filter((s) => s.state !== "TERMINATED" && s.state !== "FAILED");
    const devices = active.map((s) => s.device);
    assert.equal(new Set(devices).size, devices.length, "同じ端末が 2 つのセッションにある");
    for (let i = 0; i < 4 && active.length > 0; i++) await sessions.terminate(active[random(active.length)]!.id);
    if (round % 10 === 5) hosts[random(10)]!.link.disconnect();
    await new Promise((done) => setTimeout(done, 2));
  }
  await until(() => fleet.list().every((h) => h.connected), "全部つなぎ直す");
  assert.equal(violations().length, 0);
  assert.ok(agents.some((a) => a.commands("start").length > 1) || agents.filter((a) => a.commands("start").length > 0).length > 50, "十分に貸し出した");
});

test("返却の前に出た古い報告で「空き」と言われても、もう一度貸さない", () => {
  const socket = Object.assign(new EventEmitter(), { sent: [] as string[], send: (data: string) => socket.sent.push(data), close() {}, terminate() {} });
  const host = new RemoteHost({ id: "h", name: "mac", paused: false, graceMs: 1000 });
  const machine = { cores: 10, memoryGB: 32, cpu: 0, memoryFree: 1 };
  const slots = (state: SlotState) => [{ slot: 0, state, deviceName: "d", since: "" }];
  const status = (state: SlotState, ack: number) => socket.emit("message", Buffer.from(JSON.stringify({ type: "status", slots: slots(state), machine, ack })), false);
  host.attach(socket as unknown as WebSocket, { type: "hello", version: 1, name: "mac", deviceType, leases: [], slots: slots("AVAILABLE"), machine });

  host.acquire()!.release();
  status("AVAILABLE", 0); // 貸す命令を処理する前の報告
  assert.equal(host.acquire(), undefined);
  status("IN_USE", 1);
  assert.equal(host.acquire(), undefined);
  status("RESETTING", 2);
  assert.equal(host.acquire(), undefined);
  status("AVAILABLE", 2);
  assert.ok(host.acquire());
});

test("切れている間に登録を取り消した Mac は、参加用トークンを持っていても戻れない", async (t) => {
  const { fleet, registry, gateway, url } = await startServer(t);
  const token = registry.joinToken;
  const { link, errors } = startHost(t, url, token);
  await until(() => free(fleet) === 1, "登録");
  link.disconnect();
  await until(() => !fleet.list()[0]!.connected, "切断");
  assert.equal(gateway.revoke(fleet.list()[0]!.id), true);
  await until(() => errors.length === 1, "断られる");
  assert.equal(fleet.list().length, 0);
  assert.equal(registry.authenticate("another-key", token), undefined, "前のトークンでは、別の鍵でも登録できない");
});
