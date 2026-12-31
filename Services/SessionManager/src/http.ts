import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { createReadStream, existsSync, readFileSync, statSync } from "node:fs";
import { extname, join, normalize } from "node:path";
import { pipeline } from "node:stream/promises";
import { WebSocketServer } from "ws";
import type { CreateGitHubManifestRequest, CreateSessionRequest, JoinRequest, PrOpenRequest } from "@wis/protocol";
import type { AccessVerifier } from "./access.ts";
import type { Fleet } from "./fleet.ts";
import { parseWebhookEvent, verifyWebhookSignature, type GitHubAppStore } from "./githubApp.ts";
import type { HostGateway } from "./hostGateway.ts";
import { hostPath } from "./hostProtocol.ts";
import type { PrService } from "./prService.ts";
import type { SessionManager } from "./sessions.ts";
import type { Stats } from "./stats.ts";

const mime: Record<string, string> = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".json": "application/json",
  ".ico": "image/x-icon",
  ".map": "application/json",
};

const maxWebhookBytes = 5 * 1024 * 1024;

/** HTTP エラーを状態コード付きで投げる */
export class HttpError extends Error {
  readonly status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

/** 接続元の IP。Cloudflare のトンネル越しなら CF-Connecting-IP に入っている */
function clientIp(req: IncomingMessage): string {
  const forwarded = req.headers["cf-connecting-ip"];
  return (Array.isArray(forwarded) ? forwarded[0] : forwarded) ?? req.socket.remoteAddress ?? "";
}

function headerValue(req: IncomingMessage, name: string): string | undefined {
  const raw = req.headers[name];
  return Array.isArray(raw) ? raw[0] : raw;
}

function json(res: ServerResponse, status: number, body: unknown): void {
  res.writeHead(status, { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" });
  res.end(JSON.stringify(body));
}

function html(res: ServerResponse, status: number, body: string): void {
  res.writeHead(status, { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" });
  res.end(body);
}

function escapeHtml(text: string): string {
  return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;");
}

async function readRawBody(req: IncomingMessage, maxBytes = 1024 * 1024): Promise<Buffer> {
  const chunks: Buffer[] = [];
  let total = 0;
  for await (const chunk of req) {
    const buf = chunk as Buffer;
    total += buf.length;
    if (total > maxBytes) throw new HttpError(413, "リクエストが大きすぎます");
    chunks.push(buf);
  }
  return Buffer.concat(chunks);
}

async function readJson(req: IncomingMessage): Promise<unknown> {
  const text = (await readRawBody(req)).toString();
  return text ? JSON.parse(text) : {};
}

/** ビルド済みの Web クライアントを返す。知らないパスは index.html（クライアント側で振り分ける）。 */
function serveStatic(webDir: string, req: IncomingMessage, res: ServerResponse): void {
  const pathname = decodeURIComponent(new URL(req.url ?? "/", "http://x").pathname);
  let file = join(webDir, normalize(pathname).replace(/^(\.\.[/\\])+/, ""));
  if (!file.startsWith(webDir) || !existsSync(file) || !statSync(file).isFile()) file = join(webDir, "index.html");
  if (!existsSync(file)) {
    res.writeHead(503, { "content-type": "text/plain; charset=utf-8" });
    res.end("Web クライアントがビルドされていない。make web を実行してください。");
    return;
  }
  res.writeHead(200, {
    "content-type": mime[extname(file)] ?? "application/octet-stream",
    "cache-control": file.includes("/assets/") ? "public, max-age=31536000, immutable" : "no-cache",
  });
  res.end(readFileSync(file));
}

function manifestSuccessHtml(appName: string, installUrl: string): string {
  const safeName = escapeHtml(appName);
  const safeInstall = escapeHtml(installUrl);
  return `<!doctype html>
<html lang="ja">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>GitHub App を作成しました</title>
  <style>
    body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #0f1115; color: #f3f4f6; display: grid; place-items: center; min-height: 100vh; margin: 0; padding: 24px; }
    main { max-width: 520px; background: #181b22; border: 1px solid #2a2f3a; border-radius: 14px; padding: 28px; }
    h1 { font-size: 20px; margin: 0 0 12px; }
    p { color: #9ca3af; line-height: 1.6; margin: 0 0 20px; }
    .actions { display: flex; flex-wrap: wrap; gap: 12px; }
    a.btn { display: inline-block; padding: 10px 16px; border-radius: 8px; text-decoration: none; font-weight: 600; font-size: 14px; }
    a.primary { background: #2563eb; color: #fff; }
    a.secondary { background: #262b36; color: #e5e7eb; }
  </style>
</head>
<body>
  <main>
    <h1>GitHub App「${safeName}」を作成しました</h1>
    <p>秘密鍵と Webhook Secret をこの Mac に保存しました。続けて、PR プレビューを有効にしたいリポジトリへこの App をインストールしてください。</p>
    <div class="actions">
      <a class="btn primary" href="${safeInstall}" target="_blank" rel="noreferrer">1. リポジトリにインストールする</a>
      <a class="btn secondary" href="/">2. 管理画面へ戻る</a>
    </div>
  </main>
</body>
</html>`;
}

/**
 * Session Manager の HTTP と WebSocket。
 * Cloudflare Access を使うとき（`access`）は、`/api/health`、`/api/github/webhook`、`/api/mac/app`、`/hosts/connect` のほかは、
 * 画面のファイルも含めてログインした人だけに返す（ADR 0030）。下の鍵は、それに加えて要る。
 * - `/api/health`: 誰でも
 * - `/api/github/webhook`: GitHub からの Webhook（X-Hub-Signature-256 で検証。ADR 0029）
 * - `/api/mac/app`: Mac アプリがビルド済みのアプリを受け取る。`/api/prs/:number/mac` が出す 1 回限りの鍵が要る（ADR 0032）
 * - `/api/github/manifest/callback`: GitHub App Manifest 作成後のリダイレクト受け口（1 回限りの state で検証。ADR 0029）
 * - `/api/github/app`, `/api/github/manifest`: 管理トークン（Bearer）が要る（ADR 0029）
 * - `/api/join`: 誰でも（`join` が有効なときだけ）。端末を 1 台割り当てて、そのセッションの URL を返す（ADR 0011）
 * - `/api/stats`: 管理トークン（Bearer）が要る。訪問と利用の集計（ADR 0021）
 * - `/api/sessions`: 管理トークン（Bearer）が要る（ADR 0007）
 * - `/api/hosts`: 管理トークンが要る。Mac と端末の状態、割り当て停止、登録の取り消し、故障した端末のやり直し（ADR 0023、0024）
 * - `/hosts/connect`: 端末を載せる Mac がつなぐ WebSocket。Mac ごとの鍵が要る（ADR 0025）
 * - `/ws/<セッション ID>`: 参加者のブラウザ。ID を知っていればつなげる。`?watch=1` は見るだけ（入力は捨てる。ADR 0022）
 * - それ以外: Web クライアント
 */
export function createHttpServer(options: {
  sessions: SessionManager;
  fleet: Fleet;
  gateway: HostGateway;
  adminToken: string;
  webDir: string;
  join: boolean;
  stats: Stats;
  prService?: PrService;
  githubApp?: GitHubAppStore;
  access?: AccessVerifier;
}): Server {
  const { sessions, fleet, gateway, adminToken, webDir, join, stats, prService, githubApp, access } = options;

  const api = async (req: IncomingMessage, res: ServerResponse, pathname: string) => {
    if (req.headers.authorization !== `Bearer ${adminToken}`) throw new HttpError(401, "管理トークンが違う");
    if (pathname === "/api/stats" && req.method === "GET") return json(res, 200, stats.summary());
    if (pathname === "/api/sessions" && req.method === "GET") return json(res, 200, sessions.list());
    if (pathname === "/api/sessions" && req.method === "POST") {
      return json(res, 201, await sessions.create((await readJson(req)) as CreateSessionRequest));
    }
    if (pathname === "/api/github/app" && req.method === "GET") {
      if (!githubApp) return json(res, 200, { configured: false, webhookUrl: "" });
      const refresh = new URL(req.url ?? "/", "http://x").searchParams.get("refresh") === "1";
      return json(res, 200, await githubApp.status(prService?.repository, refresh));
    }
    if (pathname === "/api/github/app" && req.method === "DELETE") {
      if (!githubApp) throw new HttpError(404, "GitHub App 管理は無効です");
      githubApp.clear();
      return json(res, 200, { ok: true });
    }
    if (pathname === "/api/github/manifest" && req.method === "POST") {
      if (!githubApp) throw new HttpError(404, "GitHub App 管理は無効です");
      const body = (await readJson(req)) as CreateGitHubManifestRequest;
      return json(res, 200, githubApp.createManifest(body.org));
    }
    if (pathname === "/api/hosts" && req.method === "GET") return json(res, 200, fleet.list());
    const retry = pathname.match(/^\/api\/hosts\/([\w-]+)\/slots\/(\d+)\/retry$/);
    if (retry && req.method === "POST") {
      if (!fleet.get(retry[1]!)?.retry(Number(retry[2]))) throw new HttpError(409, "故障した端末ではない");
      return json(res, 200, { ok: true });
    }
    const host = pathname.match(/^\/api\/hosts\/([\w-]+)(?:\/(pause|resume))?$/);
    if (host && req.method === "POST" && host[2]) {
      if (!gateway.setPaused(host[1]!, host[2] === "pause")) throw new HttpError(404, "Mac がない");
      return json(res, 200, { ok: true });
    }
    if (host && req.method === "DELETE" && !host[2]) {
      if (!gateway.revoke(host[1]!)) throw new HttpError(404, "登録した Mac がない");
      return json(res, 200, { ok: true });
    }
    const match = pathname.match(/^\/api\/sessions\/([\w-]+)$/);
    if (match && req.method === "DELETE") {
      if (!(await sessions.terminate(match[1]!))) throw new HttpError(404, "セッションがない");
      return json(res, 200, { ok: true });
    }
    throw new HttpError(404, "not found");
  };

  const server = createServer(async (req, res) => {
    try {
      const url = new URL(req.url ?? "/", "http://x");
      const { pathname } = url;
      if (pathname === "/api/health") return json(res, 200, { ok: true, join, previews: !!prService, githubApp: !!githubApp?.isConfigured() });
      if (pathname === "/api/github/webhook" && req.method === "POST") {
        const active = githubApp?.current();
        if (!active) throw new HttpError(404, "GitHub App が設定されていません");
        const raw = await readRawBody(req, maxWebhookBytes);
        if (!verifyWebhookSignature(active.credentials.webhookSecret, raw, headerValue(req, "x-hub-signature-256"))) {
          throw new HttpError(401, "Webhook の署名が一致しません");
        }
        const payload = raw.length > 0 ? (JSON.parse(raw.toString("utf8")) as unknown) : {};
        const event = parseWebhookEvent(headerValue(req, "x-github-event"), payload);
        const result = prService ? prService.handleWebhook(event) : { handled: false, action: "no-pr-service" };
        return json(res, 200, { ok: true, ...result });
      }
      if (pathname === "/api/mac/app" && req.method === "GET") {
        if (!prService) throw new HttpError(404, "PR プレビューは無効（PR_REPO を指定する）");
        const zip = await prService.macApp(headerValue(req, "authorization")?.match(/^Bearer ([\w-]+)$/)?.[1] ?? "");
        res.writeHead(200, { "content-type": "application/zip", "content-length": statSync(zip).size, "cache-control": "no-store" });
        // 途中で切られるのは相手の都合なので、記録しない
        return void (await pipeline(createReadStream(zip), res).catch(() => res.destroy()));
      }
      const user = await access?.authenticate(req);
      if (access && !user) throw new HttpError(403, "Cloudflare Access でのログインが要る");
      if (pathname === "/api/github/manifest/callback" && req.method === "GET") {
        if (!githubApp) throw new HttpError(404, "GitHub App 管理は無効です");
        const code = url.searchParams.get("code") ?? "";
        const state = url.searchParams.get("state") ?? "";
        const created = await githubApp.completeManifest(code, state);
        return html(res, 200, manifestSuccessHtml(created.name ?? created.slug ?? `App #${created.appId}`, created.installUrl));
      }
      if (pathname === "/api/prs" && req.method === "GET") {
        if (!prService) throw new HttpError(404, "PR プレビューは無効（PR_REPO を指定する）");
        return json(res, 200, prService.list());
      }
      const prOpen = pathname.match(/^\/api\/prs\/(\d+)\/open$/);
      if (prOpen && req.method === "POST") {
        if (!prService) throw new HttpError(404, "PR プレビューは無効（PR_REPO を指定する）");
        return json(res, 200, await prService.open(Number(prOpen[1]!), (await readJson(req)) as PrOpenRequest, clientIp(req), user));
      }
      const prMac = pathname.match(/^\/api\/prs\/(\d+)\/mac$/);
      if (prMac && req.method === "POST") {
        if (!prService) throw new HttpError(404, "PR プレビューは無効（PR_REPO を指定する）");
        return json(res, 200, prService.openOnMac(Number(prMac[1]!)));
      }
      const prRetry = pathname.match(/^\/api\/prs\/(\d+)\/retry$/);
      if (prRetry && req.method === "POST") {
        if (!prService) throw new HttpError(404, "PR プレビューは無効（PR_REPO を指定する）");
        return json(res, 200, prService.retry(Number(prRetry[1]!)));
      }
      const prDetail = pathname.match(/^\/api\/prs\/(\d+)$/);
      if (prDetail && req.method === "GET") {
        if (!prService) throw new HttpError(404, "PR プレビューは無効（PR_REPO を指定する）");
        const info = prService.get(Number(prDetail[1]!));
        if (!info) throw new HttpError(404, `PR #${prDetail[1]!} は見つからないか、すでに閉じています`);
        return json(res, 200, info);
      }
      if (pathname === "/api/join" && req.method === "POST") {
        if (!join) throw new HttpError(404, "参加 URL は無効（JOIN=1 で有効にする）");
        // 決めた項目だけを渡す。そのまま渡すと、この Mac の .app の場所（appPath）まで外から指定できてしまう
        const { resume } = (await readJson(req)) as JoinRequest;
        return json(res, 201, await sessions.join({ resume, user }, clientIp(req)));
      }
      const ticket = pathname.match(/^\/api\/join\/([\w-]+)$/);
      if (ticket && req.method === "GET") {
        if (!join && !prService) throw new HttpError(404, "参加 URL は無効（JOIN=1 で有効にする）");
        return json(res, 200, sessions.status(ticket[1]!));
      }
      if (pathname.startsWith("/api/")) return await api(req, res, pathname);
      serveStatic(webDir, req, res);
    } catch (error) {
      const status = error instanceof HttpError ? error.status : 500;
      json(res, status, { error: error instanceof Error ? error.message : String(error) });
    }
  });

  const viewers = new WebSocketServer({ noServer: true, maxPayload: 64 * 1024 });
  server.on("upgrade", async (req, socket, head) => {
    // 誰でも送れるので、おかしな要求や切断で例外を出してプロセスを落とさない
    socket.on("error", () => socket.destroy());
    if (!URL.canParse(req.url ?? "/", "http://x")) return void socket.end("HTTP/1.1 400 Bad Request\r\n\r\n");
    const url = new URL(req.url ?? "/", "http://x");
    if (url.pathname === hostPath) return gateway.handleUpgrade(req, socket, head);
    if (access && !(await access.authenticate(req))) return void socket.end("HTTP/1.1 403 Forbidden\r\n\r\n");
    const match = url.pathname.match(/^\/ws\/([\w-]+)$/);
    const session = match ? sessions.get(match[1]!) : undefined;
    if (!session) {
      socket.end("HTTP/1.1 404 Not Found\r\n\r\n");
      return;
    }
    viewers.handleUpgrade(req, socket, head, (ws) => {
      ws.on("error", (error) => console.warn(`[ws] 閲覧者の接続を切る: ${error.message}`)); // 続けて close が来る
      sessions.attach(session, ws, url.searchParams.get("watch") === "1");
    });
  });

  return server;
}
