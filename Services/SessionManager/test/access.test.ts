import assert from "node:assert/strict";
import { createSign, generateKeyPairSync, type KeyObject } from "node:crypto";
import type { AddressInfo } from "node:net";
import { test } from "node:test";
import type { SessionInfo } from "@wis/protocol";
import WebSocket from "ws";
import { AccessVerifier, loadAccessFromEnv } from "../src/http/access.ts";
import type { AgentClient } from "../src/hosts/agent.ts";
import { Fleet } from "../src/hosts/fleet.ts";
import { HostGateway } from "../src/hosts/hostGateway.ts";
import { HostRegistry } from "../src/hosts/hostRegistry.ts";
import { createHttpServer } from "../src/http/http.ts";
import { LocalHost } from "../src/hosts/localHost.ts";
import { SessionManager } from "../src/sessions/sessions.ts";
import { Stats } from "../src/sessions/stats.ts";
import { FakeAgent } from "./fakes.ts";

const issuer = "https://team.cloudflareaccess.com";
const audience = "aud-of-this-app";
const now = () => Math.floor(Date.now() / 1000);

function signer(kid: string) {
  const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  return { kid, privateKey, jwk: { ...publicKey.export({ format: "jwk" }), kid, alg: "RS256", use: "sig" } };
}

function sign({ kid, privateKey }: { kid: string; privateKey: KeyObject }, claims: Record<string, unknown> = {}, header: Record<string, unknown> = {}): string {
  const part = (value: unknown) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const body = `${part({ alg: "RS256", typ: "JWT", kid, ...header })}.${part({ iss: issuer, aud: [audience], email: "pm@example.com", type: "app", iat: now(), nbf: now(), exp: now() + 600, ...claims })}`;
  return `${body}.${createSign("RSA-SHA256").update(body).sign(privateKey, "base64url")}`;
}

test("Access のトークンは、署名、宛先、発行元、期限が全部合うときだけ通す", async () => {
  const key = signer("k1");
  const access = new AccessVerifier({ issuer, audience, fetchKeys: async () => [key.jwk] });
  assert.equal(await access.verify(sign(key)), "pm@example.com");
  // サービストークンには email が無い
  assert.equal(await access.verify(sign(key, { email: undefined, common_name: "ci.access" })), "ci.access");

  const bad: Record<string, string | undefined> = {
    "無い": undefined,
    "形が違う": "a.b",
    "JSON でない": "x.y.z",
    "別のアプリ宛て": sign(key, { aud: ["other"] }),
    "別のチーム": sign(key, { iss: "https://evil.cloudflareaccess.com" }),
    "期限切れ": sign(key, { exp: now() - 120 }),
    "期限が無い": sign(key, { exp: undefined }),
    "まだ始まっていない": sign(key, { nbf: now() + 600 }),
    "別の鍵で署名": sign({ ...signer("k1") }),
    "署名なしの方式": sign(key, {}, { alg: "none" }),
    "中身を書き換えた": sign(key).replace(/\.[^.]+\./, `.${Buffer.from(JSON.stringify({ iss: issuer, aud: [audience], email: "boss@example.com", exp: now() + 600 })).toString("base64url")}.`),
  };
  for (const [name, token] of Object.entries(bad)) assert.equal(await access.verify(token), undefined, name);
});

test("Cloudflare が鍵を替えたら取り直す。知らない鍵が続けて来ても、取りに行きすぎない", async () => {
  const [old, next] = [signer("old"), signer("next")];
  let served = [old.jwk];
  let fetched = 0;
  let clock = Date.now();
  let offline = false;
  const access = new AccessVerifier({
    issuer,
    audience,
    now: () => clock,
    fetchKeys: async () => {
      fetched++;
      if (offline) throw new Error("offline");
      return served;
    },
  });
  await Promise.all([access.verify(sign(old)), access.verify(sign(old))]);
  assert.equal(fetched, 1, "同時に来ても 1 回だけ取る");

  served = [next.jwk, old.jwk];
  for (let i = 0; i < 5; i++) assert.equal(await access.verify(sign(next)), undefined);
  assert.equal(fetched, 1, "取った直後は、知らない鍵でも取り直さない");
  clock += 61_000;
  assert.equal(await access.verify(sign(next)), "pm@example.com");
  assert.equal(fetched, 2);

  // 鍵を取りに行けないときは、手元の鍵で確かめる
  offline = true;
  clock += 2 * 60_000;
  assert.equal(await access.verify(sign(signer("unknown"))), undefined);
  assert.equal(await access.verify(sign(next)), "pm@example.com");
});

test("設定は両方そろっているときだけ有効になり、片方だけなら起動を止める", () => {
  assert.equal(loadAccessFromEnv({}), undefined);
  for (const value of ["team", "team.cloudflareaccess.com", "https://team.cloudflareaccess.com/"]) {
    assert.deepEqual(loadAccessFromEnv({ ACCESS_TEAM_DOMAIN: value, ACCESS_AUD: audience }), { issuer, audience });
  }
  assert.throws(() => loadAccessFromEnv({ ACCESS_TEAM_DOMAIN: "team" }), /ACCESS_AUD/);
  assert.throws(() => loadAccessFromEnv({ ACCESS_AUD: audience }), /ACCESS_TEAM_DOMAIN/);
  assert.throws(() => loadAccessFromEnv({ ACCESS_TEAM_DOMAIN: "https://evil.example/", ACCESS_AUD: audience }), /ACCESS_TEAM_DOMAIN/);
});

test("Access を有効にすると、ログインした人だけが画面も API も WebSocket も使え、管理者は使っている人が分かる", async (t) => {
  const key = signer("k1");
  const agent = new FakeAgent({ autoPrepare: true });
  const fleet = new Fleet();
  const sessions = new SessionManager(fleet, () => "http://test", { idleSeconds: 60 });
  fleet.add(new LocalHost({ size: 1, createAgent: () => agent as unknown as AgentClient }).start());
  const gateway = new HostGateway({ fleet, registry: new HostRegistry(), deviceType: "iPhone 17 Pro" });
  const access = new AccessVerifier({ issuer, audience, fetchKeys: async () => [key.jwk] });
  const server = createHttpServer({ sessions, fleet, gateway, adminToken: "secret", webDir: "/nonexistent", join: true, stats: new Stats(), access });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => {
    server.close();
    sessions.shutdown();
  });
  await sessions.whenAvailable();
  const { port } = server.address() as AddressInfo;
  const base = `http://127.0.0.1:${port}`;
  const login = { "cf-access-jwt-assertion": sign(key) };
  const admin = { authorization: "Bearer secret" };

  for (const path of ["/", "/pr/1", "/api/prs", "/api/sessions", "/api/github/manifest/callback?code=x&state=y", "/api/github/webhook/", "/api/github/webhook"]) {
    assert.equal((await fetch(base + path, { headers: admin })).status, 403, path);
  }
  assert.equal((await fetch(`${base}/api/join`, { method: "POST" })).status, 403);
  // ログインできない相手のための入口は、それぞれの鍵で守る
  assert.equal((await fetch(`${base}/api/health`)).status, 200);
  assert.notEqual((await fetch(`${base}/api/github/webhook`, { method: "POST", body: "{}" })).status, 403);

  // ログインしていても、管理には管理トークンが要る
  assert.equal((await fetch(`${base}/api/sessions`, { headers: login })).status, 401);
  const joined = (await (await fetch(`${base}/api/join`, { method: "POST", headers: login })).json()) as { session: SessionInfo };
  assert.equal(joined.session.user, undefined, "参加者への返事には、名前を入れない");
  const [listed] = (await (await fetch(`${base}/api/sessions`, { headers: { ...login, ...admin } })).json()) as SessionInfo[];
  assert.equal(listed?.user, "pm@example.com");

  const connect = (path: string, headers: Record<string, string>) =>
    new Promise<string>((done) => {
      const socket = new WebSocket(`ws://127.0.0.1:${port}${path}`, { headers });
      socket.once("open", () => (done("open"), socket.close()));
      socket.once("unexpected-response", (_request, response) => (done(String(response.statusCode)), socket.terminate()));
      socket.once("error", () => {});
    });
  assert.equal(await connect(`/ws/${joined.session.id}`, {}), "403");
  assert.equal(await connect(`/ws/${joined.session.id}`, login), "open");
  assert.equal(await connect(`/ws/${joined.session.id}`, { cookie: `a=b; CF_Authorization=${sign(key)}` }), "open", "WebSocket では Cookie だけのことがある");
  assert.notEqual(await connect("/hosts/connect", {}), "403", "端末を載せる Mac は、Mac ごとの鍵で入る");
});
