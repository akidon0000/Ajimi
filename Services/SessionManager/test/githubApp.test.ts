import assert from "node:assert/strict";
import { createHmac, createVerify, generateKeyPairSync } from "node:crypto";
import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync } from "node:fs";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import type { CreateGitHubManifestResponse, GitHubAppStatus } from "@wis/protocol";
import type { AgentClient } from "../src/hosts/agent.ts";
import { updateApp } from "../src/apps/appBuilder.ts";
import { AppStore } from "../src/apps/appStore.ts";
import { Fleet } from "../src/hosts/fleet.ts";
import type { ApiBuilds } from "../src/github/builds.ts";
import { createAppJwt } from "../src/github/api.ts";
import { GitHubApp } from "../src/github/app.ts";
import { connectPullRequests } from "../src/github/connect.ts";
import { loadGitHubAppFromEnv } from "../src/github/credentials.ts";
import { verifyWebhookSignature } from "../src/github/webhook.ts";
import { HostGateway } from "../src/hosts/hostGateway.ts";
import { HostRegistry } from "../src/hosts/hostRegistry.ts";
import { createHttpServer } from "../src/http/http.ts";
import { LocalHost } from "../src/hosts/localHost.ts";
import { PrService } from "../src/previews/prService.ts";
import { SessionManager } from "../src/sessions/sessions.ts";
import { Stats } from "../src/sessions/stats.ts";
import { FakeAgent, fakeBuild, writeArtifact } from "./fakes.ts";

const { privateKey, publicKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  publicKeyEncoding: { type: "spki", format: "pem" },
  privateKeyEncoding: { type: "pkcs8", format: "pem" },
});

function signWebhook(secret: string, body: string): string {
  return `sha256=${createHmac("sha256", secret).update(body).digest("hex")}`;
}

async function readBody(req: IncomingMessage): Promise<string> {
  const chunks: Buffer[] = [];
  for await (const chunk of req) chunks.push(chunk as Buffer);
  return Buffer.concat(chunks).toString("utf8");
}

test("RS256 の App JWT と Webhook 署名検証、環境変数の読み込みが正しく動く", () => {
  const now = 1_700_000_000_000;
  const jwt = createAppJwt(12345, privateKey, now);
  const [headerB64, payloadB64, sigB64] = jwt.split(".");
  assert.ok(headerB64 && payloadB64 && sigB64);

  const verified = createVerify("RSA-SHA256").update(`${headerB64}.${payloadB64}`).verify(publicKey, sigB64, "base64url");
  assert.equal(verified, true);
  const payload = JSON.parse(Buffer.from(payloadB64, "base64url").toString("utf8")) as { iss: string; iat: number; exp: number };
  assert.equal(payload.iss, "12345");
  assert.equal(payload.exp - payload.iat, 600);

  const raw = Buffer.from('{"action":"opened"}', "utf8");
  const sig = signWebhook("whsec_test", raw.toString("utf8"));
  assert.equal(verifyWebhookSignature("whsec_test", raw, sig), true);
  assert.equal(verifyWebhookSignature("wrong", raw, sig), false);
  assert.equal(verifyWebhookSignature("whsec_test", raw, "sha256=short"), false);
  assert.equal(verifyWebhookSignature("whsec_test", raw, undefined), false);

  assert.equal(loadGitHubAppFromEnv({}), undefined);
  const loaded = loadGitHubAppFromEnv({
    GITHUB_APP_ID: "99",
    GITHUB_APP_PRIVATE_KEY: privateKey.replace(/\n/g, "\\n"),
    GITHUB_WEBHOOK_SECRET: "sec",
  });
  assert.equal(loaded?.appId, 99);
  assert.equal(loaded?.privateKey, privateKey);
});

test("Manifest フローでの自動作成と、Webhook・Check Run・Bot コメント・再試行が一貫して動く", async (t) => {
  const root = mkdtempSync(join(tmpdir(), "wis-ghapp-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));

  // GitHub REST API のモックサーバー（JWT 検証・Installation Token 発行・Check Run・コメント）
  const issuedToken = "ghs_mock_installation_token_123";
  const checkRuns: { id: number; head_sha: string; status: string; conclusion: string | null; details_url?: string; title?: string }[] = [];
  const comments: { id: number; number: number; body: string }[] = [];
  let requestedScopes: string[] | undefined;

  let openPulls: unknown[] = [];
  let builds: ApiBuilds = { runs: [], artifacts: [] };
  // 成果物の置き場所。トークンを受け取らない
  const storage = createServer((req, res) => {
    assert.equal(req.headers.authorization, undefined, "転送先にトークンを送らない");
    writeArtifact(join(root, "artifact.zip"), "app");
    res.end(readFileSync(join(root, "artifact.zip")));
  });
  await new Promise<void>((done) => storage.listen(0, "127.0.0.1", done));
  t.after(() => storage.close());
  const storageUrl = `http://localhost:${(storage.address() as AddressInfo).port}/artifact`;

  const ghApi = createServer(async (req, res: ServerResponse) => {
    const url = new URL(req.url ?? "/", "http://gh.local");
    const auth = req.headers.authorization ?? "";
    const bodyText = await readBody(req);
    const body = bodyText ? (JSON.parse(bodyText) as Record<string, unknown>) : {};

    const send = (status: number, data: unknown) => {
      res.writeHead(status, { "content-type": "application/json" });
      res.end(JSON.stringify(data));
    };

    if (req.method === "POST" && url.pathname === "/app-manifests/good-code/conversions") {
      return send(201, {
        id: 777,
        slug: "wis-test-bot",
        name: "Ajimi Test",
        html_url: "https://github.com/apps/wis-test-bot",
        pem: privateKey,
        webhook_secret: "whsec_live_777",
      });
    }

    if (url.pathname === "/repos/owner/repo/installation") {
      const token = auth.replace(/^Bearer /, "");
      const [h, p, s] = token.split(".");
      assert.ok(h && p && s && createVerify("RSA-SHA256").update(`${h}.${p}`).verify(publicKey, s, "base64url"));
      return send(200, { id: 555, account: { login: "owner" } });
    }

    if (req.method === "POST" && url.pathname === "/app/installations/555/access_tokens") {
      requestedScopes = body.repositories as string[] | undefined;
      return send(201, {
        token: issuedToken,
        expires_at: new Date(Date.now() + 3600_000).toISOString(),
      });
    }

    // ここから下は Installation Access Token が必須
    if (auth !== `Bearer ${issuedToken}`) return send(401, { message: "Bad credentials" });

    if (req.method === "GET" && url.pathname === "/repos/owner/repo/pulls") {
      return send(200, openPulls);
    }
    if (url.pathname === "/repos/owner/repo/actions/workflows/ajimi.yml/runs") return send(200, { workflow_runs: builds.runs });
    if (url.pathname === "/repos/owner/repo/actions/artifacts") {
      assert.equal(url.searchParams.get("name"), "ajimi-app");
      return send(200, { artifacts: builds.artifacts });
    }
    if (/^\/repos\/owner\/repo\/actions\/artifacts\/\d+\/zip$/.test(url.pathname)) {
      // 本物と同じく、別の置き場所へ転送する
      res.writeHead(302, { location: storageUrl });
      return res.end();
    }

    const checkListMatch = url.pathname.match(/^\/repos\/owner\/repo\/commits\/([^/]+)\/check-runs$/);
    if (req.method === "GET" && checkListMatch) {
      const sha = checkListMatch[1]!;
      return send(200, {
        check_runs: checkRuns.filter((c) => c.head_sha === sha).map((c) => ({ ...c, app: { id: 777 } })),
      });
    }

    if (req.method === "POST" && url.pathname === "/repos/owner/repo/check-runs") {
      const out = body.output as { title?: string } | undefined;
      const created = {
        id: checkRuns.length + 1,
        head_sha: String(body.head_sha),
        status: String(body.status),
        conclusion: (body.conclusion as string | undefined) ?? null,
        details_url: body.details_url as string | undefined,
        title: out?.title,
      };
      checkRuns.push(created);
      return send(201, created);
    }

    const checkPatchMatch = url.pathname.match(/^\/repos\/owner\/repo\/check-runs\/(\d+)$/);
    if (req.method === "PATCH" && checkPatchMatch) {
      const runItem = checkRuns.find((c) => c.id === Number(checkPatchMatch[1]));
      assert.ok(runItem);
      const out = body.output as { title?: string } | undefined;
      if (body.status) runItem.status = String(body.status);
      if ("conclusion" in body) runItem.conclusion = (body.conclusion as string | null) ?? null;
      if (body.details_url) runItem.details_url = String(body.details_url);
      if (out?.title) runItem.title = out.title;
      return send(200, runItem);
    }

    const commentListMatch = url.pathname.match(/^\/repos\/owner\/repo\/issues\/(\d+)\/comments$/);
    if (req.method === "GET" && commentListMatch) {
      const num = Number(commentListMatch[1]);
      return send(200, comments.filter((c) => c.number === num));
    }
    if (req.method === "POST" && commentListMatch) {
      const created = { id: comments.length + 1, number: Number(commentListMatch[1]), body: String(body.body) };
      comments.push(created);
      return send(201, created);
    }
    const commentPatchMatch = url.pathname.match(/^\/repos\/owner\/repo\/issues\/comments\/(\d+)$/);
    if (req.method === "PATCH" && commentPatchMatch) {
      const target = comments.find((c) => c.id === Number(commentPatchMatch[1]));
      assert.ok(target);
      target.body = String(body.body);
      return send(200, target);
    }

    return send(404, { message: `Unhandled ${req.method} ${url.pathname}` });
  });

  await new Promise<void>((done) => ghApi.listen(0, "127.0.0.1", done));
  t.after(() => ghApi.close());
  const ghBase = `http://127.0.0.1:${(ghApi.address() as AddressInfo).port}`;

  const appFile = join(root, "github-app.json");
  const githubApp = new GitHubApp({
    filePath: appFile,
    publicUrl: () => "https://preview.example",
    apiBaseUrl: ghBase,
  });

  const agents = [new FakeAgent({ autoPrepare: true })];
  const fleet = new Fleet();
  const sessions = new SessionManager(fleet, () => "https://preview.example", { idleSeconds: 60 });
  fleet.add(new LocalHost({ size: 1, createAgent: (slot) => agents[slot] as unknown as AgentClient }).start());
  const gateway = new HostGateway({ fleet, registry: new HostRegistry(), deviceType: "iPhone 17 Pro" });

  const prService = new PrService({
    repo: "owner/repo",
    storeDir: join(root, "store"),
    sessions,
    publicUrl: () => "https://preview.example",
    github: connectPullRequests({ repo: "owner/repo", app: githubApp, comment: "auto" }),
  });

  const server = createHttpServer({
    sessions,
    fleet,
    gateway,
    adminToken: "admin-secret",
    webDir: "/nonexistent",
    join: false,
    stats: new Stats(),
    prService,
    githubApp,
  });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => {
    prService.stop();
    server.close();
    sessions.shutdown();
  });
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;

  // 1. Manifest フローで GitHub App を自動作成する
  const manifestRes = (await (
    await fetch(`${base}/api/github/manifest`, {
      method: "POST",
      headers: { authorization: "Bearer admin-secret", "content-type": "application/json" },
      body: JSON.stringify({ org: "my-org" }),
    })
  ).json()) as CreateGitHubManifestResponse;
  assert.equal(manifestRes.actionUrl.startsWith("https://github.com/organizations/my-org/settings/apps/new?state="), true);
  const state = new URL(manifestRes.actionUrl).searchParams.get("state")!;
  const parsedManifest = JSON.parse(manifestRes.manifest) as { name: string; hook_attributes: { url: string } };
  assert.equal(parsedManifest.name.length <= 34, true);
  assert.match(parsedManifest.name, /^Ajimi \([0-9a-f]{6}\)$/);
  assert.equal(parsedManifest.hook_attributes.url, "https://preview.example/api/github/webhook");

  const callbackRes = await fetch(`${base}/api/github/manifest/callback?code=good-code&state=${encodeURIComponent(state)}`);
  assert.equal(callbackRes.status, 200);
  const callbackHtml = await callbackRes.text();
  assert.match(callbackHtml, /href="https:\/\/github\.com\/apps\/wis-test-bot\/installations\/new"/);

  // 保存ファイルの権限が 0600 で、同じ state の再利用は拒否される
  assert.equal(statSync(appFile).mode & 0o777, 0o600);
  const replayRes = await fetch(`${base}/api/github/manifest/callback?code=good-code&state=${encodeURIComponent(state)}`);
  assert.equal(replayRes.status, 400);

  // 管理 API のステータスに秘密鍵や Webhook Secret が漏れない
  const statusRaw = await (await fetch(`${base}/api/github/app`, { headers: { authorization: "Bearer admin-secret" } })).text();
  assert.equal(statusRaw.includes("PRIVATE KEY"), false);
  assert.equal(statusRaw.includes("whsec_live_777"), false);
  const appStatus = JSON.parse(statusRaw) as GitHubAppStatus;
  assert.equal(appStatus.configured, true);
  assert.equal(appStatus.installed, true);
  assert.equal(appStatus.installationAccount, "owner");

  // 2. 署名が不正な Webhook は 401 で弾く
  const badWebhook = await fetch(`${base}/api/github/webhook`, {
    method: "POST",
    headers: { "x-github-event": "ping", "x-hub-signature-256": "sha256=deadbeef" },
    body: "{}",
  });
  assert.equal(badWebhook.status, 401);

  // 3. フォークからの PR は Webhook でも無視し、ビルドしない
  const forkPayload = JSON.stringify({
    action: "opened",
    repository: { full_name: "owner/repo" },
    pull_request: {
      number: 99,
      title: "Fork PR",
      head: { ref: "evil", sha: "deadbeef1234", repo: { full_name: "attacker/repo" } },
      base: { repo: { full_name: "owner/repo" } },
    },
  });
  const forkRes = await fetch(`${base}/api/github/webhook`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "x-github-event": "pull_request",
      "x-hub-signature-256": signWebhook("whsec_live_777", forkPayload),
    },
    body: forkPayload,
  });
  assert.equal(forkRes.status, 200);
  assert.equal(prService.get(99), undefined);

  // 4. 同一リポジトリの PR を Webhook で知り、GitHub Actions のビルドを受け取って、Check Run と Bot コメントを更新する
  const send = async (event: string, payload: unknown) => {
    const body = JSON.stringify(payload);
    const res = await fetch(`${base}/api/github/webhook`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-github-event": event, "x-hub-signature-256": signWebhook("whsec_live_777", body) },
      body,
    });
    assert.equal(res.status, 200);
  };
  const sync = async () => {
    await prService.sync();
    await prService.idle();
  };
  const pull = (sha: string) => ({
    number: 42,
    title: "Add preview header",
    updated_at: "2026-12-30T10:00:00Z",
    head: { ref: "feat/header", sha, repo: { full_name: "owner/repo" } },
    base: { repo: { full_name: "owner/repo" } },
  });
  const pr = (sha: string) => ({ number: 42, title: "Add preview header", branch: "feat/header", sha, updatedAt: "" });
  openPulls = [pull("abcdef1234567")];
  await send("pull_request", { action: "opened", repository: { full_name: "owner/repo" }, pull_request: openPulls[0] });
  assert.equal(prService.get(42)?.state, "waiting");

  builds = fakeBuild(pr("abcdef1234567"), 1, { run: { status: "in_progress", conclusion: null }, artifact: null });
  await sync();
  assert.equal(checkRuns[0]?.status, "in_progress");
  assert.equal(comments.length, 0, "終わるまでコメントしない");

  builds = fakeBuild(pr("abcdef1234567"), 1);
  await sync();
  assert.deepEqual(requestedScopes, ["repo"]);
  assert.equal(prService.get(42)?.state, "ready");
  assert.equal(checkRuns.length, 1, "同じコミットの Check Run は重複作成せず 1 件を更新する");
  assert.equal(checkRuns[0]?.conclusion, "success");
  assert.equal(checkRuns[0]?.details_url, "https://preview.example/pr/42");
  assert.equal(comments.length, 1);
  assert.match(comments[0]?.body ?? "", /href="https:\/\/preview\.example\/pr\/42"/);

  // 5. 新しいコミットのビルドが失敗したら、そう知らせる。ビルドし直すと戻る
  openPulls = [pull("badbad7654321")];
  await send("pull_request", { action: "synchronize", repository: { full_name: "owner/repo" }, pull_request: openPulls[0] });
  builds = fakeBuild(pr("badbad7654321"), 2, { run: { conclusion: "failure" }, artifact: null });
  await sync();
  assert.equal(prService.get(42)?.state, "failed");
  assert.equal(checkRuns.find((c) => c.head_sha === "badbad7654321")?.conclusion, "failure");
  assert.match(comments[0]!.body, /actions\/runs\/2/);

  builds = fakeBuild(pr("badbad7654321"), 3);
  await sync();
  assert.equal(prService.get(42)?.state, "ready");

  // Check Run の Re-run を押すと、GitHub が queued に戻す。今の結果を報告し直す
  const rerun = checkRuns.find((c) => c.head_sha === "badbad7654321" && c.conclusion === "success")!;
  Object.assign(rerun, { status: "queued", conclusion: null });
  await send("check_run", { action: "rerequested", repository: { full_name: "owner/repo" }, check_run: { head_sha: "badbad7654321", pull_requests: [{ number: 42 }] } });
  await prService.idle();
  assert.equal(rerun.status, "completed", "Re-run が待ちのまま残らない");
  assert.equal(rerun.conclusion, "success");

  // 6. PR クローズの Webhook でアプリが即削除され、クローズコメントに書き換わる
  const closePayload = JSON.stringify({
    action: "closed",
    repository: { full_name: "owner/repo" },
    pull_request: { number: 42, state: "closed" },
  });
  await fetch(`${base}/api/github/webhook`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "x-github-event": "pull_request",
      "x-hub-signature-256": signWebhook("whsec_live_777", closePayload),
    },
    body: closePayload,
  });
  await prService.idle();
  assert.equal(prService.get(42), undefined);
  assert.equal(comments.length, 1, "コメントは増やさず 1 件を書き換える");
  assert.equal(comments[0]?.body.includes("ごちそうさまでした"), true);
});

test("gitToken は URL やログに残さず HTTP Authorization ヘッダーとして git fetch に渡る", async (t) => {
  const root = mkdtempSync(join(tmpdir(), "wis-git-token-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));

  const secretToken = "ghs_super_secret_token_999";
  let receivedAuth: string | undefined;
  const gitHttp = createServer((req, res) => {
    receivedAuth = req.headers.authorization;
    res.writeHead(404, { "content-type": "text/plain" });
    res.end("not a real repo");
  });
  await new Promise<void>((done) => gitHttp.listen(0, "127.0.0.1", done));
  t.after(() => gitHttp.close());
  const gitUrl = `http://127.0.0.1:${(gitHttp.address() as AddressInfo).port}/owner/private.git`;

  const store = new AppStore(join(root, "store"));
  const source = { repo: gitUrl, branch: "main", dir: "." };
  await assert.rejects(
    () => updateApp({ store, source, gitToken: async () => secretToken }),
    (err: unknown) => {
      const msg = err instanceof Error ? err.message : String(err);
      assert.equal(msg.includes(secretToken), false, "エラー文にトークンが含まれない");
      assert.equal(msg.includes("GitHub App"), true);
      return true;
    },
  );

  const expectedBasic = `basic ${Buffer.from(`x-access-token:${secretToken}`).toString("base64")}`;
  assert.equal(receivedAuth?.toLowerCase(), expectedBasic.toLowerCase());

  const gitLogPath = join(store.workDirectory(source), "git.log");
  if (existsSync(gitLogPath)) {
    assert.equal(readFileSync(gitLogPath, "utf8").includes(secretToken), false, "git.log にトークンが残らない");
  }
});
