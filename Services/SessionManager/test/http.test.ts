import assert from "node:assert/strict";
import type { AddressInfo } from "node:net";
import { test } from "node:test";
import type { AgentClient } from "../src/agent.ts";
import { createHttpServer } from "../src/http.ts";
import { SessionManager } from "../src/sessions.ts";
import { Stats } from "../src/stats.ts";
import { FakeAgent, tick } from "./fakes.ts";

test("端末の一覧とやり直しの API は、管理トークンが要る", async (t) => {
  const agent = new FakeAgent();
  const sessions = new SessionManager(() => agent as unknown as AgentClient, () => "http://test", { idleSeconds: 60, maxSessions: 1 });
  const server = createHttpServer({ sessions, adminToken: "secret", webDir: "/nonexistent", join: true, stats: new Stats() });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => {
    server.close();
    sessions.shutdown();
  });
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const call = (path: string, method = "GET", token = "secret") => fetch(base + path, { method, headers: { authorization: `Bearer ${token}` } });

  assert.equal((await call("/api/slots", "GET", "x")).status, 401);
  const slots = (await (await call("/api/slots")).json()) as { state: string }[];
  assert.deepEqual(slots.map((s) => s.state), ["PREPARING"]);
  assert.equal((await call("/api/slots/0/retry", "POST")).status, 409);
  for (let i = 0; i < 3; i++) {
    agent.prepareFailed();
    await tick();
  }
  assert.equal((await call("/api/slots/0/retry", "POST")).status, 200);
});
