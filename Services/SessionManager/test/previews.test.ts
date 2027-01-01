import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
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
import { findBuild, type ApiBuilds } from "../src/github/builds.ts";
import type { PullRequest } from "../src/github/pullRequests.ts";
import { Previews, UnusableBuildError } from "../src/previews/previews.ts";
import { PrService } from "../src/previews/prService.ts";
import { receiveBuild } from "../src/previews/receiveBuild.ts";
import { SessionManager } from "../src/sessions/sessions.ts";
import { Stats } from "../src/sessions/stats.ts";
import { FakeAgent, fakeBuild, fakeGitHub, tick, writeArtifact } from "./fakes.ts";

function fakeApp(dir: string, name: string): string {
  const app = join(dir, `${name}.app`);
  mkdirSync(app, { recursive: true });
  writeFileSync(join(app, "Info.plist"), name);
  return app;
}

/** 受け取った成果物の番号を記録する Previews */
function makePreviews(t: { after: (fn: () => void) => void }, options: { open: () => PullRequest[]; builds: () => ApiBuilds; keep?: number; now?: () => number; fail?: () => Error | undefined }) {
  const root = mkdtempSync(join(tmpdir(), "wis-previews-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const received: number[] = [];
  const changes: string[] = [];
  const create = () =>
    new Previews({
      directory: join(root, "prs"),
      keep: options.keep,
      now: options.now,
      list: async () => options.open(),
      builds: async () => (pr) => findBuild(pr, options.builds()),
      receive: async (id, use) => {
        const error = options.fail?.();
        if (error) throw error;
        received.push(id);
        use(fakeApp(root, `build-${id}`));
      },
      onChanged: ({ number, state }) => void changes.push(`${number} ${state}`),
    });
  const sync = async (previews: Previews) => {
    await previews.sync();
    await previews.idle();
  };
  return { create, sync, received, changes };
}

const merge = (...items: ApiBuilds[]): ApiBuilds => ({ runs: items.flatMap((item) => item.runs), artifacts: items.flatMap((item) => item.artifacts) });
const prA: PullRequest = { number: 1, title: "A", branch: "a", sha: "aaaaaaa1", updatedAt: "2026-12-30T01:00:00Z" };
const prB: PullRequest = { number: 2, title: "B", branch: "b", sha: "bbbbbbb1", updatedAt: "2026-12-30T02:00:00Z" };
const prC: PullRequest = { number: 3, title: "C", branch: "c", sha: "ccccccc1", updatedAt: "2026-12-30T03:00:00Z" };

test("PR ごとに GitHub のビルドを受け取って置き、マージで消し、上限を守る", async (t) => {
  let open = [prA, prB];
  const { create, sync, received, changes } = makePreviews(t, { open: () => open, builds: () => merge(fakeBuild(prA, 11), fakeBuild(prB, 12), fakeBuild(prC, 13)), keep: 2 });
  const previews = create();
  await sync(previews);
  assert.deepEqual(received, [12, 11], "最近更新された PR から順に受け取る");
  assert.equal(previews.get(1)?.state, "ready");
  assert.equal(previews.get(1)?.builtSubject, "A を直す");
  assert.equal(previews.get(1)?.expiresAt, "2099-01-15T07:58:53Z");

  changes.length = 0;
  await sync(previews);
  assert.deepEqual([received.length, changes], [2, []], "変わっていなければ、受け取り直さず、知らせない");

  const restarted = create();
  await sync(restarted);
  assert.equal(received.length, 2, "起動し直しても、受け取り直さない");
  assert.equal(restarted.get(1)?.builtSubject, "A を直す");
  const app1 = previews.get(1)!.path!;
  assert.equal(existsSync(app1), true);

  // 上限（keep=2）を超えた PR が来たら、古いほうを消す。開こうとしたら、また受け取る
  open = [prA, prB, prC];
  await sync(previews);
  assert.equal(previews.get(1)?.state, "asleep");
  assert.equal(existsSync(app1), false);
  assert.equal(previews.get(3)?.state, "ready");
  await sync(previews);
  previews.request(1);
  await previews.idle();
  assert.equal(previews.get(1)?.state, "ready");
  assert.equal(previews.get(2)?.state, "asleep");

  // 閉じたらアプリも消える
  const app3 = previews.get(3)!.path!;
  open = [prA, prB];
  await sync(previews);
  assert.equal(previews.get(3), undefined);
  assert.equal(existsSync(app3), false);
});

test("ビルドし直している間は前のビルドを開け、終わると入れ替わる。期限が切れると消える", async (t) => {
  let builds = fakeBuild(prA, 11, { artifact: { expires_at: "2027-01-15T00:00:00Z" } });
  let now = Date.parse("2027-01-10T00:00:00Z");
  const { create, sync, received } = makePreviews(t, { open: () => [prA], builds: () => builds, now: () => now });
  const previews = create();
  await sync(previews);
  const first = previews.get(1)!.path!;

  builds = { ...builds, runs: [{ ...builds.runs[0]!, status: "in_progress", conclusion: null }] };
  await sync(previews);
  assert.equal(previews.get(1)?.state, "building");
  assert.equal(existsSync(first), true);

  builds = merge(builds, fakeBuild(prA, 20, { artifact: { expires_at: "2027-01-24T00:00:00Z" } }));
  await sync(previews);
  assert.deepEqual(received, [11, 20]);
  assert.equal(previews.get(1)?.state, "ready");
  assert.equal(previews.get(1)?.expiresAt, "2027-01-24T00:00:00Z");
  assert.equal(existsSync(first), false);

  now = Date.parse("2027-01-24T00:00:01Z");
  await sync(previews);
  assert.equal(previews.get(1)?.state, "expired");
  assert.equal(previews.get(1)?.path, undefined);
  assert.equal(previews.get(1)?.builtSha, prA.sha);
  const restarted = create();
  await sync(restarted);
  assert.equal(restarted.get(1)?.state, "expired", "起動し直しても、期限切れのまま");
  assert.equal(restarted.get(1)?.builtSubject, "A を直す");
});

test("ビルドの失敗、まだ始まっていない PR、受け取りの失敗を見分ける", async (t) => {
  let builds: ApiBuilds = { runs: [], artifacts: [] };
  let error: Error | undefined;
  const { create, sync, received } = makePreviews(t, { open: () => [prA], builds: () => builds, fail: () => error });
  const previews = create();
  await sync(previews);
  assert.equal(previews.get(1)?.state, "waiting");

  builds = fakeBuild(prA, 11, { run: { conclusion: "failure" }, artifact: null });
  await sync(previews);
  assert.equal(previews.get(1)?.state, "failed");
  assert.equal(previews.get(1)?.failedSubject, "A を直す");
  assert.equal(previews.get(1)?.buildUrl, "https://github.com/owner/repo/actions/runs/11");

  builds = fakeBuild(prA, 12);
  error = new Error("通信が切れた");
  await sync(previews);
  assert.equal(previews.get(1)?.state, "building", "通信の失敗は、ビルドの失敗にしない");
  error = new UnusableBuildError(".app が無い");
  await sync(previews);
  assert.equal(previews.get(1)?.error, ".app が無い");
  error = undefined;
  await sync(previews);
  assert.deepEqual([previews.get(1)?.state, received], ["failed", []], "使えない成果物は、受け取り直さない");

  builds = merge(builds, fakeBuild(prA, 13));
  await sync(previews);
  assert.equal(previews.get(1)?.state, "ready");
});

test("フォーク、別のブランチ、前のコミットのビルドと取り違えない", () => {
  const fork = fakeBuild(prA, 11, { run: { head_repository: { id: 2 } }, artifact: { workflow_run: { repository_id: 1, head_repository_id: 2, head_branch: "a", head_sha: prA.sha } } });
  const others = merge(fork, fakeBuild({ ...prA, branch: "other" }, 12), fakeBuild({ ...prA, sha: "aaaaaaa0" }, 13));
  assert.deepEqual(findBuild(prA, others), { state: "none", url: undefined, subject: undefined, artifact: undefined });
  assert.equal(findBuild(prA, merge(others, fakeBuild(prA, 14))).artifact?.id, 14);
});

test("受け取った成果物にアプリが無ければ、使えないと知らせ、受け取ったものを残さない", async (t) => {
  const root = mkdtempSync(join(tmpdir(), "wis-receive-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  let content = "";
  await receiveBuild(root, async (file) => writeArtifact(file, "中身"), (app) => void (content = readFileSync(join(app, "Info.plist"), "utf8")));
  assert.equal(content, "中身");
  await assert.rejects(receiveBuild(root, async (file) => writeFileSync(file, "壊れた zip"), () => assert.fail()), UnusableBuildError);
  assert.deepEqual(readdirSync(root), []);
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
  assert.equal(comments.some((c) => c.number === 10 && /href="https:\/\/preview\.example\/pr\/10"/.test(c.body)), true);
});
