import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { WebSocketServer } from "ws";
import type { AccessVerifier } from "./access.ts";
import { HttpError, messageOf } from "../shared/errors.ts";
import { hostPath } from "../hosts/hostProtocol.ts";
import { json } from "./httpMessages.ts";
import { createRouter } from "./router.ts";
import { createRoutes, type RouteServices } from "./routes.ts";
import { serveWebFile } from "./webFiles.ts";

/**
 * Session Manager の HTTP と WebSocket。API の一覧は routes.ts にある。ここでは、誰が呼べるかを確かめて振り分ける。
 * Cloudflare Access を使うとき（`access`）は、public の API と `/hosts/connect` のほかは、
 * 画面のファイルも含めてログインした人だけに返す（ADR 0030）。
 * - `/hosts/connect`: 端末を載せる Mac がつなぐ WebSocket。Mac ごとの鍵が要る（ADR 0025）
 * - `/ws/<セッション ID>`: 参加者のブラウザ。ID を知っていればつなげる。`?watch=1` は見るだけ（入力は捨てる。ADR 0022）
 * - API でも WebSocket でもないもの: Web クライアント
 */
export function createHttpServer(options: RouteServices & { adminToken: string; webDir: string; access?: AccessVerifier }): Server {
  const { sessions, gateway, adminToken, webDir, access } = options;
  const findRoute = createRouter(createRoutes(options));

  const handle = async (req: IncomingMessage, res: ServerResponse): Promise<void> => {
    const { pathname, searchParams: query } = new URL(req.url ?? "/", "http://x");
    const { route, params = {} } = findRoute(req.method, pathname) ?? {};
    if (route?.access === "public") return route.handle({ req, res, query, params });

    const user = await access?.authenticate(req);
    if (access && !user) throw new HttpError(403, "Cloudflare Access でのログインが要る");
    if (route?.access === "login") return route.handle({ req, res, query, params, user });
    if (!pathname.startsWith("/api/")) return serveWebFile(webDir, req, res);

    // 知らない API も、管理トークンが無い人には「ない」と教えない
    if (req.headers.authorization !== `Bearer ${adminToken}`) throw new HttpError(401, "管理トークンが違う");
    if (!route) throw new HttpError(404, "not found");
    return route.handle({ req, res, query, params, user });
  };

  const server = createServer((req, res) => {
    handle(req, res).catch((error: unknown) => {
      if (error instanceof HttpError) return json(res, error.status, { error: error.message });
      // 想定していないエラーには、ファイルの場所などが入り得る。相手には見せず、ログに残す
      console.error(`[http] ${req.method} ${req.url?.split("?")[0]}: ${messageOf(error)}`);
      json(res, 500, { error: "サーバーで問題が起きました" });
    });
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
