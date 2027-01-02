import { createReadStream, statSync } from "node:fs";
import { pipeline } from "node:stream/promises";
import type { CreateGitHubManifestRequest, CreateSessionRequest, JoinRequest, PrOpenRequest } from "@wis/protocol";
import { HttpError } from "../shared/errors.ts";
import type { Fleet } from "../hosts/fleet.ts";
import type { GitHubApp } from "../github/app.ts";
import { manifestSuccessHtml } from "./manifestPage.ts";
import { parseWebhookEvent, verifyWebhookSignature } from "../github/webhook.ts";
import type { HostGateway } from "../hosts/hostGateway.ts";
import { clientIp, headerValue, html, json, readJson, readRawBody } from "./httpMessages.ts";
import type { PrService } from "../previews/prService.ts";
import type { Route } from "./router.ts";
import type { SessionManager } from "../sessions/sessions.ts";
import type { Stats } from "../sessions/stats.ts";
import type { Usage } from "../sessions/usage.ts";

const maxWebhookBytes = 5 * 1024 * 1024;

export type RouteServices = {
  sessions: SessionManager;
  fleet: Fleet;
  gateway: HostGateway;
  /** 参加 URL（/api/join）を有効にするか */
  join: boolean;
  stats: Stats;
  usage?: Usage;
  prService?: PrService;
  githubApp?: GitHubApp;
};

/** Session Manager の API の一覧。誰が呼べるかは access に書き、確かめるのは http.ts が行う。 */
export function createRoutes({ sessions, fleet, gateway, join, stats, usage, prService, githubApp }: RouteServices): Route[] {
  const previews = (): PrService => {
    if (!prService) throw new HttpError(404, "PR プレビューは無効（PR_REPO を指定する）");
    return prService;
  };
  const app = (): GitHubApp => {
    if (!githubApp) throw new HttpError(404, "GitHub App 管理は無効です");
    return githubApp;
  };
  const requireJoin = (enabled: boolean): void => {
    if (!enabled) throw new HttpError(404, "参加 URL は無効（JOIN=1 で有効にする）");
  };

  return [
    {
      access: "public",
      path: "/api/health",
      handle: ({ res }) => json(res, 200, { ok: true, join, previews: !!prService, githubApp: !!githubApp?.isConfigured() }),
    },
    {
      // GitHub からの Webhook。X-Hub-Signature-256 で確かめる（ADR 0029）
      access: "public",
      method: "POST",
      path: "/api/github/webhook",
      handle: async ({ req, res }) => {
        const active = githubApp?.credentials.current();
        if (!active) throw new HttpError(404, "GitHub App が設定されていません");
        const raw = await readRawBody(req, maxWebhookBytes);
        if (!verifyWebhookSignature(active.credentials.webhookSecret, raw, headerValue(req, "x-hub-signature-256"))) {
          throw new HttpError(401, "Webhook の署名が一致しません");
        }
        const payload = raw.length > 0 ? (JSON.parse(raw.toString("utf8")) as unknown) : {};
        const event = parseWebhookEvent(headerValue(req, "x-github-event"), payload);
        const result = prService ? prService.handleWebhook(event) : { handled: false, action: "no-pr-service" };
        json(res, 200, { ok: true, ...result });
      },
    },
    {
      // Mac アプリがビルド済みのアプリを受け取る。/api/prs/:number/mac が出す 1 回限りの鍵で確かめる（ADR 0032）
      access: "public",
      method: "GET",
      path: "/api/mac/app",
      handle: async ({ req, res }) => {
        const zip = await previews().macApp(headerValue(req, "authorization")?.match(/^Bearer ([\w-]+)$/)?.[1] ?? "");
        res.writeHead(200, { "content-type": "application/zip", "content-length": statSync(zip).size, "cache-control": "no-store" });
        // 途中で切られるのは相手の都合なので、記録しない
        await pipeline(createReadStream(zip), res).catch(() => res.destroy());
      },
    },

    {
      // GitHub App を作ったあとの戻り先。1 回限りの state で確かめる（ADR 0029）
      access: "login",
      method: "GET",
      path: "/api/github/manifest/callback",
      handle: async ({ res, query }) => {
        const created = await app().completeManifest(query.get("code") ?? "", query.get("state") ?? "");
        html(res, 200, manifestSuccessHtml(created.name ?? created.slug ?? `App #${created.appId}`, created.installUrl));
      },
    },
    { access: "login", method: "GET", path: "/api/prs", handle: ({ res }) => json(res, 200, previews().list()) },
    {
      access: "login",
      method: "GET",
      path: "/api/prs/:number",
      handle: ({ res, params }) => {
        const info = previews().get(Number(params.number));
        if (!info) throw new HttpError(404, `PR #${params.number} は見つからないか、すでに閉じています`);
        json(res, 200, info);
      },
    },
    {
      access: "login",
      method: "POST",
      path: "/api/prs/:number/open",
      handle: async ({ req, res, params, user }) => {
        const service = previews();
        json(res, 200, await service.open(Number(params.number), (await readJson(req)) as PrOpenRequest, clientIp(req), user));
      },
    },
    { access: "login", method: "POST", path: "/api/prs/:number/mac", handle: ({ res, params }) => json(res, 200, previews().openOnMac(Number(params.number))) },
    {
      // 端末を 1 台割り当てて、そのセッションの URL を返す（ADR 0011）
      access: "login",
      method: "POST",
      path: "/api/join",
      handle: async ({ req, res, user }) => {
        requireJoin(join);
        // 決めた項目だけを渡す。そのまま渡すと、この Mac の .app の場所（appPath）まで外から指定できてしまう
        const { resume } = (await readJson(req)) as JoinRequest;
        json(res, 201, await sessions.join({ resume, user }, clientIp(req)));
      },
    },
    {
      access: "login",
      method: "GET",
      path: "/api/join/:ticket",
      handle: ({ res, params }) => {
        requireJoin(join || !!prService);
        json(res, 200, sessions.status(params.ticket!));
      },
    },

    { access: "admin", method: "GET", path: "/api/stats", handle: ({ res }) => json(res, 200, stats.summary()) },
    { access: "admin", method: "GET", path: "/api/usage", handle: ({ res }) => json(res, 200, usage?.summary() ?? { months: [] }) },
    { access: "admin", method: "GET", path: "/api/sessions", handle: ({ res }) => json(res, 200, sessions.list()) },
    {
      access: "admin",
      method: "POST",
      path: "/api/sessions",
      handle: async ({ req, res }) => json(res, 201, await sessions.create((await readJson(req)) as CreateSessionRequest)),
    },
    {
      access: "admin",
      method: "DELETE",
      path: "/api/sessions/:id",
      handle: async ({ res, params }) => {
        if (!(await sessions.terminate(params.id!))) throw new HttpError(404, "セッションがない");
        json(res, 200, { ok: true });
      },
    },
    {
      access: "admin",
      method: "GET",
      path: "/api/github/app",
      handle: async ({ res, query }) => {
        if (!githubApp) return json(res, 200, { configured: false, webhookUrl: "" });
        json(res, 200, await githubApp.status(prService?.repository, query.get("refresh") === "1"));
      },
    },
    {
      access: "admin",
      method: "DELETE",
      path: "/api/github/app",
      handle: ({ res }) => {
        app().credentials.clear();
        json(res, 200, { ok: true });
      },
    },
    {
      access: "admin",
      method: "POST",
      path: "/api/github/manifest",
      handle: async ({ req, res }) => {
        const github = app();
        json(res, 200, github.createManifest(((await readJson(req)) as CreateGitHubManifestRequest).org));
      },
    },
    // Mac と端末の状態、割り当て停止、登録の取り消し、故障した端末のやり直し（ADR 0023、0024）
    { access: "admin", method: "GET", path: "/api/hosts", handle: ({ res }) => json(res, 200, fleet.list()) },
    {
      access: "admin",
      method: "DELETE",
      path: "/api/hosts/:id",
      handle: ({ res, params }) => {
        if (!gateway.revoke(params.id!)) throw new HttpError(404, "登録した Mac がない");
        json(res, 200, { ok: true });
      },
    },
    ...(["pause", "resume"] as const).map(
      (action): Route => ({
        access: "admin",
        method: "POST",
        path: `/api/hosts/:id/${action}`,
        handle: ({ res, params }) => {
          if (!gateway.setPaused(params.id!, action === "pause")) throw new HttpError(404, "Mac がない");
          json(res, 200, { ok: true });
        },
      }),
    ),
    {
      access: "admin",
      method: "POST",
      path: "/api/hosts/:id/slots/:number/retry",
      handle: ({ res, params }) => {
        if (!fleet.get(params.id!)?.retry(Number(params.number))) throw new HttpError(409, "故障した端末ではない");
        json(res, 200, { ok: true });
      },
    },
  ];
}
