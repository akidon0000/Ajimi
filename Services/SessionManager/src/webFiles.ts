import { existsSync, readFileSync, statSync } from "node:fs";
import type { IncomingMessage, ServerResponse } from "node:http";
import { extname, join, normalize } from "node:path";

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

/** ビルド済みの Web クライアントを返す。知らないパスは index.html（クライアント側で振り分ける）。 */
export function serveWebFile(webDir: string, req: IncomingMessage, res: ServerResponse): void {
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
