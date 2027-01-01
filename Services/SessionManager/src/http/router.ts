import type { IncomingMessage, ServerResponse } from "node:http";

/**
 * 誰が呼べるか。
 * - public: 誰でも。Cloudflare Access の外にも出す。要るなら、処理の中で署名や 1 回限りの鍵を確かめる
 * - login: Cloudflare Access を使うときは、ログインした人だけ（ADR 0030）。使わないときは誰でも
 * - admin: login に加えて、管理トークン（Bearer）が要る（ADR 0007）
 */
export type RouteAccess = "public" | "login" | "admin";

export type RouteContext = {
  req: IncomingMessage;
  res: ServerResponse;
  query: URLSearchParams;
  params: Record<string, string>;
  /** Cloudflare Access でログインした人 */
  user?: string;
};

export type Route = {
  access: RouteAccess;
  /** 省くと、どのメソッドでもよい */
  method?: "GET" | "POST" | "DELETE";
  /** `:number` は数字、ほかの `:名前` は英数字と `-` と `_` に合う */
  path: string;
  handle(context: RouteContext): void | Promise<void>;
};

export type MatchRoute = (method: string | undefined, pathname: string) => { route: Route; params: Record<string, string> } | undefined;

export function createRouter(routes: Route[]): MatchRoute {
  const compiled = routes.map((route) => ({
    route,
    pattern: new RegExp(`^${route.path.replace(/:(\w+)/g, (_, name: string) => `(?<${name}>${name === "number" ? "\\d+" : "[\\w-]+"})`)}$`),
  }));
  return (method, pathname) => {
    for (const { route, pattern } of compiled) {
      if (route.method && route.method !== method) continue;
      const match = pathname.match(pattern);
      if (match) return { route, params: { ...match.groups } };
    }
    return undefined;
  };
}
