import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { existsSync, readFileSync, statSync } from "node:fs";
import { extname, join, normalize } from "node:path";
import { WebSocketServer } from "ws";
import type { CreateSessionRequest, JoinRequest, PrOpenRequest } from "@wis/protocol";
import type { Fleet } from "./fleet.ts";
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

function json(res: ServerResponse, status: number, body: unknown): void {
  res.writeHead(status, { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" });
  res.end(JSON.stringify(body));
}

async function readJson(req: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  for await (const chunk of req) chunks.push(chunk as Buffer);
  const text = Buffer.concat(chunks).toString();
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

/**
 * Session Manager の HTTP と WebSocket。
 * - `/api/health`: 誰でも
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
}): Server {
  const { sessions, fleet, gateway, adminToken, webDir, join, stats, prService } = options;

  const api = async (req: IncomingMessage, res: ServerResponse, pathname: string) => {
    if (req.headers.authorization !== `Bearer ${adminToken}`) throw new HttpError(401, "管理トークンが違う");
    if (pathname === "/api/stats" && req.method === "GET") return json(res, 200, stats.summary());
    if (pathname === "/api/sessions" && req.method === "GET") return json(res, 200, sessions.list());
    if (pathname === "/api/sessions" && req.method === "POST") {
      return json(res, 201, await sessions.create((await readJson(req)) as CreateSessionRequest));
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
      const { pathname } = new URL(req.url ?? "/", "http://x");
      if (pathname === "/api/health") return json(res, 200, { ok: true, join, previews: !!prService });
      if (pathname === "/api/prs" && req.method === "GET") {
        if (!prService) throw new HttpError(404, "PR プレビューは無効（PR_REPO を指定する）");
        return json(res, 200, prService.list());
      }
      const prOpen = pathname.match(/^\/api\/prs\/(\d+)\/open$/);
      if (prOpen && req.method === "POST") {
        if (!prService) throw new HttpError(404, "PR プレビューは無効（PR_REPO を指定する）");
        return json(res, 200, await prService.open(Number(prOpen[1]!), (await readJson(req)) as PrOpenRequest, clientIp(req)));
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
        return json(res, 201, await sessions.join((await readJson(req)) as JoinRequest, clientIp(req)));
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
  server.on("upgrade", (req, socket, head) => {
    // 誰でも送れるので、おかしな要求や切断で例外を出してプロセスを落とさない
    socket.on("error", () => socket.destroy());
    if (!URL.canParse(req.url ?? "/", "http://x")) return void socket.end("HTTP/1.1 400 Bad Request\r\n\r\n");
    const url = new URL(req.url ?? "/", "http://x");
    if (url.pathname === hostPath) return gateway.handleUpgrade(req, socket, head);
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
