import assert from "node:assert/strict";
import type { AddressInfo } from "node:net";
import { test } from "node:test";
import type { AgentClient } from "../src/agent.ts";
import { createHttpServer } from "../src/http.ts";
import { Fleet } from "../src/fleet.ts";
import { HostGateway } from "../src/hostGateway.ts";
import { HostRegistry } from "../src/hostRegistry.ts";
import { LocalHost } from "../src/localHost.ts";
import { SessionManager } from "../src/sessions.ts";
import { Stats } from "../src/stats.ts";
import { FakeAgent, tick } from "./fakes.ts";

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
