import assert from "node:assert/strict";
import type { AddressInfo } from "node:net";
import { test } from "node:test";
import { AccessVerifier } from "../src/http/access.ts";
import { Fleet } from "../src/hosts/fleet.ts";
import { HostGateway } from "../src/hosts/hostGateway.ts";
import { HostRegistry } from "../src/hosts/hostRegistry.ts";
import { createHttpServer } from "../src/http/http.ts";
import { createRouter } from "../src/http/router.ts";
import { createRoutes } from "../src/http/routes.ts";
import { SessionManager } from "../src/sessions/sessions.ts";
import { Stats } from "../src/sessions/stats.ts";

const services = () => {
  const fleet = new Fleet();
  const sessions = new SessionManager(fleet, () => "http://test", { idleSeconds: 60 });
  return { fleet, sessions, gateway: new HostGateway({ fleet, registry: new HostRegistry(), deviceType: "iPhone 17 Pro" }), join: true, stats: new Stats() };
};

test("誰でも呼べる API は、決めた 3 つだけ", (t) => {
  const all = services();
  t.after(() => all.sessions.shutdown());
  assert.deepEqual(
    createRoutes(all).filter((route) => route.access === "public").map((route) => `${route.method ?? "*"} ${route.path}`),
    ["* /api/health", "POST /api/github/webhook", "GET /api/mac/app"],
  );
});

test("一覧にある API は、ログインや管理トークンが無ければどれも断る", async (t) => {
  const all = services();
  const access = new AccessVerifier({ issuer: "https://example.cloudflareaccess.com", audience: "aud" });
  const open = createHttpServer({ ...all, adminToken: "secret", webDir: "/nonexistent" });
  const closed = createHttpServer({ ...all, adminToken: "secret", webDir: "/nonexistent", access });
  for (const server of [open, closed]) await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => {
    open.close();
    closed.close();
    all.sessions.shutdown();
  });
  const status = async (server: typeof open, method: string, path: string) =>
    (await fetch(`http://127.0.0.1:${(server.address() as AddressInfo).port}${path.replace(":number", "1").replace(/:\w+/, "x")}`, { method })).status;

  for (const { access: who, method = "GET", path } of createRoutes(all)) {
    if (who === "public") continue;
    assert.equal(await status(closed, method, path), 403, `${method} ${path}`);
    if (who === "admin") assert.equal(await status(open, method, path), 401, `${method} ${path}`);
  }
  assert.equal(await status(open, "GET", "/api/unknown"), 401);
});

test("道の番号は数字だけに合い、メソッドが違えば合わない", () => {
  const find = createRouter([{ access: "login", method: "GET", path: "/api/prs/:number", handle() {} }]);
  assert.deepEqual(find("GET", "/api/prs/12")?.params, { number: "12" });
  assert.equal(find("GET", "/api/prs/abc"), undefined);
  assert.equal(find("GET", "/api/prs/12/open"), undefined);
  assert.equal(find("POST", "/api/prs/12"), undefined);
});

test("想定外のエラーの中身は、相手に見せない。読めない JSON は 400 で断る", async (t) => {
  const all = services();
  const server = createHttpServer({ ...all, adminToken: "secret", webDir: "/nonexistent" });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => {
    server.close();
    all.sessions.shutdown();
  });
  const call = (path: string, init: RequestInit = {}) =>
    fetch(`http://127.0.0.1:${(server.address() as AddressInfo).port}${path}`, { ...init, headers: { authorization: "Bearer secret" } });

  const log = t.mock.method(console, "error", () => {});
  t.mock.method(all.fleet, "list", () => {
    throw new Error("ENOENT: /Users/someone/hosts.json");
  });
  const response = await call("/api/hosts");
  assert.equal(response.status, 500);
  assert.deepEqual(await response.json(), { error: "サーバーで問題が起きました" });
  assert.match(String(log.mock.calls[0]?.arguments[0]), /ENOENT/, "調べられるように、ログには残す");

  assert.equal((await call("/api/sessions", { method: "POST", body: "{こわれた" })).status, 400);
});
