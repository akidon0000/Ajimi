import assert from "node:assert/strict";
import { connect, type AddressInfo } from "node:net";
import { test } from "node:test";
import WebSocket from "ws";
import type { AgentClient } from "../src/hosts/agent.ts";
import { createHttpServer } from "../src/http/http.ts";
import { Fleet } from "../src/hosts/fleet.ts";
import { HostGateway } from "../src/hosts/hostGateway.ts";
import { HostRegistry } from "../src/hosts/hostRegistry.ts";
import { LocalHost } from "../src/hosts/localHost.ts";
import { SessionManager } from "../src/sessions/sessions.ts";
import { Stats } from "../src/sessions/stats.ts";
import { FakeAgent, tick } from "./fakes.ts";

test("大きすぎるメッセージや、おかしなパスの接続が来ても、受付は落ちない", async (t) => {
  const agent = new FakeAgent({ autoPrepare: true });
  const fleet = new Fleet();
  const sessions = new SessionManager(fleet, () => "http://test", { idleSeconds: 60 });
  fleet.add(new LocalHost({ size: 1, createAgent: () => agent as unknown as AgentClient }).start());
  const gateway = new HostGateway({ fleet, registry: new HostRegistry(), deviceType: "iPhone 17 Pro" });
  const server = createHttpServer({ sessions, fleet, gateway, adminToken: "secret", webDir: "/nonexistent", join: true, stats: new Stats() });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => {
    server.close();
    sessions.shutdown();
  });
  const { port } = server.address() as AddressInfo;
  await sessions.whenAvailable();
  const { id } = await sessions.create({});

  const viewer = new WebSocket(`ws://127.0.0.1:${port}/ws/${id}`);
  await new Promise((open) => viewer.once("open", open));
  const closed = new Promise((done) => viewer.once("close", done));
  viewer.send("x".repeat(100_000));
  await closed;

  await new Promise<void>((done) => {
    const socket = connect(port, "127.0.0.1", () =>
      socket.write("GET // HTTP/1.1\r\nHost: x\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n"),
    );
    socket.on("error", () => {});
    socket.on("close", () => done());
    socket.resume();
  });
  assert.equal((await fetch(`http://127.0.0.1:${port}/api/health`)).status, 200);
});

test("端末の一覧とやり直しの API は、管理トークンが要る", async (t) => {
  const agent = new FakeAgent();
  const fleet = new Fleet();
  const sessions = new SessionManager(fleet, () => "http://test", { idleSeconds: 60 });
  fleet.add(new LocalHost({ size: 1, createAgent: () => agent as unknown as AgentClient }).start());
  const gateway = new HostGateway({ fleet, registry: new HostRegistry(), deviceType: "iPhone 17 Pro" });
  const server = createHttpServer({ sessions, fleet, gateway, adminToken: "secret", webDir: "/nonexistent", join: true, stats: new Stats() });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => {
    server.close();
    sessions.shutdown();
  });
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const call = (path: string, method = "GET", token = "secret") => fetch(base + path, { method, headers: { authorization: `Bearer ${token}` } });

  assert.equal((await call("/api/hosts", "GET", "x")).status, 401);
  const [host] = (await (await call("/api/hosts")).json()) as { slots: { state: string }[] }[];
  assert.deepEqual(host!.slots.map((s) => s.state), ["PREPARING"]);
  assert.equal((await call("/api/hosts/local/slots/0/retry", "POST")).status, 409);
  for (let i = 0; i < 3; i++) {
    agent.prepareFailed();
    await tick();
  }
  assert.equal((await call("/api/hosts/local/slots/0/retry", "POST")).status, 200);

  assert.equal((await call("/api/hosts/local/pause", "POST")).status, 200);
  assert.equal(fleet.list()[0]!.paused, true);
  assert.equal((await call("/api/hosts/local/resume", "POST")).status, 200);
  assert.equal(fleet.list()[0]!.paused, false);
  assert.equal((await call("/api/hosts/none/pause", "POST")).status, 404);
  assert.equal((await call("/api/hosts/local", "DELETE")).status, 404, "受付と同じ Mac は外せない");

  // 参加者に返す内容に、Mac の名前を入れない
  await call("/api/hosts/local/pause", "POST");
  assert.equal(JSON.stringify(await (await fetch(`${base}/api/join`, { method: "POST" })).json()).includes("local"), false);
});

test("参加する人は、端末に入れるアプリの場所を指定できない", async (t) => {
  const agent = new FakeAgent({ autoPrepare: true });
  const fleet = new Fleet();
  const sessions = new SessionManager(fleet, () => "http://test", { idleSeconds: 60 });
  fleet.add(new LocalHost({ size: 1, createAgent: () => agent as unknown as AgentClient }).start());
  const gateway = new HostGateway({ fleet, registry: new HostRegistry(), deviceType: "iPhone 17 Pro" });
  const server = createHttpServer({ sessions, fleet, gateway, adminToken: "secret", webDir: "/nonexistent", join: true, stats: new Stats() });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => {
    server.close();
    sessions.shutdown();
  });
  await sessions.whenAvailable();
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const response = await fetch(`${base}/api/join`, { method: "POST", body: JSON.stringify({ appPath: "/Users/someone/Secret.app" }) });
  const { session } = (await response.json()) as { session: { id: string } };
  assert.equal(sessions.get(session.id)?.appPath, undefined);
});
