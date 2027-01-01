import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import type { MacOpenResult } from "@wis/protocol";
import { AccessVerifier } from "../src/http/access.ts";
import { Fleet } from "../src/hosts/fleet.ts";
import { HostGateway } from "../src/hosts/hostGateway.ts";
import { HostRegistry } from "../src/hosts/hostRegistry.ts";
import { createHttpServer } from "../src/http/http.ts";
import { MacApps } from "../src/previews/macApps.ts";
import type { PullRequest } from "../src/github/pullRequests.ts";
import { PrService } from "../src/previews/prService.ts";
import { SessionManager } from "../src/sessions/sessions.ts";
import { Stats } from "../src/sessions/stats.ts";
import { fakeGitHub } from "./fakes.ts";

test("引き換えの鍵は 1 回だけ、期限の中でだけ使える", () => {
  let now = 0;
  const apps = new MacApps({ now: () => now });
  const first = apps.issue("/a.app");
  assert.equal(apps.redeem("unknown"), undefined);
  assert.equal(apps.redeem(first), "/a.app");
  assert.equal(apps.redeem(first), undefined, "2 回目は使えない");
  const late = apps.issue("/a.app");
  now += 5 * 60_000 + 1;
  assert.equal(apps.redeem(late), undefined, "期限が切れたら使えない");
});

async function start(t: { after: (fn: () => void) => void }, access?: AccessVerifier) {
  const root = mkdtempSync(join(tmpdir(), "wis-mac-"));
  let open: PullRequest[] = [{ number: 10, title: "ヘッダーを直す", branch: "feat/a", sha: "1111111a", updatedAt: "2026-12-30T01:00:00Z" }];
  const comments: string[] = [];
  const fleet = new Fleet();
  const sessions = new SessionManager(fleet, () => "https://preview.example", { idleSeconds: 60 });
  const prService = new PrService({
    repo: "owner/repo",
    storeDir: join(root, "store"),
    sessions,
    publicUrl: () => "https://preview.example/",
    github: fakeGitHub({ open: () => open, onComment: (_number, body) => void comments.push(body) }),
    build: async (pr) => {
      const app = join(root, "My App.app");
      mkdirSync(app, { recursive: true });
      writeFileSync(join(app, "Info.plist"), pr.sha);
      return { path: app, commit: pr.sha };
    },
  });
  const gateway = new HostGateway({ fleet, registry: new HostRegistry(), deviceType: "iPhone 17 Pro" });
  const server = createHttpServer({ sessions, fleet, gateway, adminToken: "secret", webDir: "/nonexistent", join: false, stats: new Stats(), prService, access });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => {
    prService.stop();
    server.close();
    sessions.shutdown();
    rmSync(root, { recursive: true, force: true });
  });
  await prService.sync();
  await prService.idle();
  return { root, comments, prService, sessions, base: `http://127.0.0.1:${(server.address() as AddressInfo).port}`, close: async () => ((open = []), prService.sync()) };
}

const download = (base: string, token: string) => fetch(`${base}/api/mac/app`, { headers: { authorization: `Bearer ${token}` } });
const tokenOf = (result: MacOpenResult) => (assert.equal(result.kind, "ready"), new URL((result as { url: string }).url).searchParams.get("token")!);

test("Mac で開くリンクから、ビルド済みのアプリをそのまま受け取れる。端末は使わない", async (t) => {
  const { root, comments, sessions, base, close } = await start(t);
  const issue = async (number = 10) => (await fetch(`${base}/api/prs/${number}/mac`, { method: "POST" })).json() as Promise<MacOpenResult>;

  const opened = await issue();
  assert.equal(opened.kind, "ready");
  const url = new URL((opened as { url: string }).url);
  assert.equal(url.protocol, "ajimi:");
  assert.equal(url.searchParams.get("server"), "https://preview.example");
  assert.equal(url.searchParams.get("pr"), "10");
  assert.equal(url.searchParams.get("title"), "ヘッダーを直す");

  const token = tokenOf(opened);
  const response = await download(base, token);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("content-type"), "application/zip");
  const zip = join(root, "got.zip");
  const body = Buffer.from(await response.arrayBuffer());
  assert.equal(response.headers.get("content-length"), String(body.length));
  writeFileSync(zip, body);
  execFileSync("/usr/bin/ditto", ["-x", "-k", zip, join(root, "out")]);
  assert.equal(readFileSync(join(root, "out/My App.app/Info.plist"), "utf8"), "1111111a");
  assert.equal(sessions.list().length, 0, "ブラウザ用の端末は割り当てない");

  assert.equal((await download(base, token)).status, 401, "同じ鍵は 2 回使えない");
  assert.equal((await fetch(`${base}/api/mac/app`)).status, 401);
  assert.equal((await fetch(`${base}/api/prs/99/mac`, { method: "POST" })).status, 404);
  const both = await Promise.all([issue(), issue()]);
  assert.deepEqual(await Promise.all(both.map(async (r) => (await download(base, tokenOf(r))).status)), [200, 200], "同時でも受け取れる");

  assert.match(comments[0]!, /href="https:\/\/preview\.example\/pr\/10"/);
  assert.match(comments[0]!, /href="https:\/\/preview\.example\/pr\/10\/mac"/);

  const stale = tokenOf(await issue());
  await close();
  assert.equal((await download(base, stale)).status, 410, "PR が閉じたら渡さない");
});

test("Access を有効にしても、鍵を出すのはログインした人だけで、受け取りは鍵だけで通る", async (t) => {
  const { base } = await start(t, new AccessVerifier({ issuer: "https://team.cloudflareaccess.com", audience: "aud", fetchKeys: async () => [] }));
  assert.equal((await fetch(`${base}/api/prs/10/mac`, { method: "POST" })).status, 403);
  assert.equal((await download(base, "wrong")).status, 401);
  assert.equal((await fetch(`${base}/api/mac/app/x`)).status, 403);
});
