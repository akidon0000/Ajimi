import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import type { PrListResponse, PrOpenResult } from "@wis/protocol";
import type { AgentClient } from "../src/hosts/agent.ts";
import { Fleet } from "../src/hosts/fleet.ts";
import { HostGateway } from "../src/hosts/hostGateway.ts";
import { HostRegistry } from "../src/hosts/hostRegistry.ts";
import { createHttpServer } from "../src/http/http.ts";
import { LocalHost } from "../src/hosts/localHost.ts";
import type { PullRequest } from "../src/github/pullRequests.ts";
import { sanitizeError } from "../src/previews/previewMessages.ts";
import { Previews } from "../src/previews/previews.ts";
import { PrService } from "../src/previews/prService.ts";
import { SessionManager } from "../src/sessions/sessions.ts";
import { Stats } from "../src/sessions/stats.ts";
import { FakeAgent, fakeGitHub, tick } from "./fakes.ts";

function fakeApp(dir: string, name: string): string {
  const app = join(dir, `${name}.app`);
  mkdirSync(app, { recursive: true });
  writeFileSync(join(app, "Info.plist"), name);
  return app;
}

test("PR ごとにビルドして置き、マージで消し、100 件まで上限を守れる", async (t) => {
  const root = mkdtempSync(join(tmpdir(), "wis-previews-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const built: number[] = [];
  let open: PullRequest[] = [
    { number: 1, title: "A", branch: "a", sha: "aaaaaaa1", updatedAt: "2026-12-30T01:00:00Z" },
    { number: 2, title: "B", branch: "b", sha: "bbbbbbb1", updatedAt: "2026-12-30T02:00:00Z" },
  ];
  const previews = new Previews({
    directory: join(root, "prs"),
    keep: 2,
    list: async () => open,
    build: async (pr) => {
      built.push(pr.number);
      return { path: fakeApp(root, `pr-${pr.number}-${pr.sha}`), commit: pr.sha, subject: `${pr.title} を直す` };
    },
  });

  await previews.sync();
  await previews.idle();
  assert.deepEqual(built, [2, 1], "最近更新された PR から順にビルドする");
  assert.equal(previews.get(1)?.state, "ready");
  assert.equal(previews.get(2)?.state, "ready");
  assert.equal(previews.get(1)?.builtSubject, "A を直す");
  const restarted = new Previews({ directory: join(root, "prs"), list: async () => open, build: async () => assert.fail("ビルド済みなら作り直さない") });
  await restarted.sync();
  assert.equal(restarted.get(1)?.builtSubject, "A を直す", "起動し直しても、件名が残る");
  const app1 = previews.get(1)!.path!;
  assert.equal(existsSync(app1), true);

  // 上限（keep=2）を超えた PR が来たら古いほうを asleep にして消す
  open = [...open, { number: 3, title: "C", branch: "c", sha: "ccccccc1", updatedAt: "2026-12-30T03:00:00Z" }];
  await previews.sync();
  await previews.idle();
  assert.equal(previews.get(1)?.state, "asleep");
  assert.equal(existsSync(app1), false);
  assert.equal(previews.get(3)?.state, "ready");

  // PR #3 が閉じたらアプリも消える
  const app3 = previews.get(3)!.path!;
  open = open.filter((pr) => pr.number !== 3);
  await previews.sync();
  assert.equal(previews.get(3), undefined);
  assert.equal(existsSync(app3), false);
});

test("HTTP API から PR を開いてセッションを取得でき、別の PR への切り替え・クローズ時の終了も動く", async (t) => {
  const root = mkdtempSync(join(tmpdir(), "wis-pr-http-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const agents = [new FakeAgent({ autoPrepare: true }), new FakeAgent({ autoPrepare: true })];
  const fleet = new Fleet();
  const sessions = new SessionManager(fleet, () => "https://preview.example", { idleSeconds: 60 });
  fleet.add(new LocalHost({ size: 2, createAgent: (slot) => agents[slot] as unknown as AgentClient }).start());
  const gateway = new HostGateway({ fleet, registry: new HostRegistry(), deviceType: "iPhone 17 Pro" });

  let open: PullRequest[] = [
    { number: 10, title: "Sample A", branch: "feat/a", sha: "1111111a", updatedAt: "2026-12-30T01:00:00Z" },
    { number: 11, title: "Sample B", branch: "feat/b", sha: "2222222b", updatedAt: "2026-12-30T02:00:00Z" },
  ];
  const comments: { number: number; body: string }[] = [];
  const prService = new PrService({
    repo: "owner/repo",
    storeDir: join(root, "store"),
    sessions,
    publicUrl: () => "https://preview.example",
    github: fakeGitHub({ open: () => open, onComment: (number, body) => void comments.push({ number, body }) }),
    build: async (pr) => ({ path: fakeApp(root, `app-${pr.number}`), commit: pr.sha }),
  });

  const server = createHttpServer({ sessions, fleet, gateway, adminToken: "secret", webDir: "/nonexistent", join: false, stats: new Stats(), prService });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => {
    prService.stop();
    server.close();
    sessions.shutdown();
  });
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;

  await sessions.whenAvailable(true);
  await prService.sync();
  await prService.idle();
  await tick();

  // health と PR 一覧
  const health = (await (await fetch(`${base}/api/health`)).json()) as { ok: boolean; previews: boolean };
  assert.equal(health.previews, true);
  const list = (await (await fetch(`${base}/api/prs`)).json()) as PrListResponse;
  assert.equal(list.repo, "owner/repo");
  assert.deepEqual(list.previews.map((p) => p.number), [11, 10]);

  // PR #10 を開くと、その PR の .app を指定したセッションが返る
  const opened10 = (await (await fetch(`${base}/api/prs/10/open`, { method: "POST", body: JSON.stringify({}) })).json()) as PrOpenResult;
  assert.equal(opened10.kind, "session");
  assert.equal(opened10.preview.number, 10);
  const session10 = opened10.session.id;

  // 同じ PR を同じ resume で開くと、同じセッションを再開する
  const resumed10 = (await (await fetch(`${base}/api/prs/10/open`, { method: "POST", body: JSON.stringify({ resume: session10 }) })).json()) as PrOpenResult;
  assert.equal(resumed10.kind, "session");
  assert.equal(resumed10.session.id, session10);

  // 別の PR #11 を同じ resume で開くと、前の PR #10 のセッションは終了し、#11 の新しいセッションが返る
  const opened11 = (await (await fetch(`${base}/api/prs/11/open`, { method: "POST", body: JSON.stringify({ resume: session10 }) })).json()) as PrOpenResult;
  assert.equal(opened11.kind, "session");
  assert.notEqual(opened11.session.id, session10);
  assert.equal(sessions.get(session10)?.state, "TERMINATED");

  // PR #11 が閉じたら、動いていたセッションも終わり、クローズコメントが入る
  open = open.filter((pr) => pr.number !== 11);
  await prService.sync();
  await tick();
  assert.equal(sessions.get(opened11.session.id)?.state, "TERMINATED");
  assert.equal((await fetch(`${base}/api/prs/11`)).status, 404);
  assert.equal(comments.some((c) => c.number === 11 && c.body.includes("ごちそうさまでした")), true);
  assert.equal(comments.some((c) => c.number === 10 && c.body.includes("https://preview.example/pr/10")), true);
});

test("ビルドのエラー文からこの Mac のフォルダ名を隠す", () => {
  const cleaned = sanitizeError("エラー\n/Users/someone/foo/repository/Apps/Sample/Main.swift:10: error: boom\n全部のログ: /tmp/secret.log");
  assert.equal(cleaned.includes("/repository/"), false);
  assert.equal(cleaned.includes("全部のログ"), false);
  assert.equal(cleaned.includes("Apps/Sample/Main.swift:10"), true);
});
