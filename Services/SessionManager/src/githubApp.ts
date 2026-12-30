// GitHub App の認証（RS256 JWT・Installation Token）、Manifest 自動作成、Webhook 署名検証（ADR 0029）。
import { createHmac, createSign, randomBytes, timingSafeEqual } from "node:crypto";
import { chmodSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import type { CreateGitHubManifestResponse, GitHubAppStatus } from "@wis/protocol";
import { HttpError } from "./http.ts";
import type { PullRequest } from "./previews.ts";

export type GitHubAppCredentials = {
  appId: number;
  slug?: string;
  name?: string;
  htmlUrl?: string;
  privateKey: string;
  webhookSecret: string;
};

export type WebhookEvent =
  | { kind: "ping" }
  | { kind: "pr_upsert"; repo: string; pr: PullRequest }
  | { kind: "pr_closed"; repo: string; number: number }
  | { kind: "check_rerequested"; repo: string; headSha: string; numbers: number[] }
  | { kind: "ignored"; reason: string };

type CachedToken = { token: string; expiresAtMs: number };
type PendingState = { expiresAtMs: number };

const stateTtlMs = 15 * 60_000;
const tokenRefreshMarginMs = 5 * 60_000;

/** 環境変数から GitHub App の資格情報を読む。未指定なら undefined、片手落ちなら起動時に気づけるよう例外にする */
export function loadGitHubAppFromEnv(env: NodeJS.ProcessEnv = process.env): GitHubAppCredentials | undefined {
  const rawId = env.GITHUB_APP_ID?.trim();
  const keyFile = env.GITHUB_APP_PRIVATE_KEY_FILE?.trim();
  const inlineKey = env.GITHUB_APP_PRIVATE_KEY?.trim();
  const secret = env.GITHUB_WEBHOOK_SECRET?.trim();
  if (!rawId && !keyFile && !inlineKey && !secret) return undefined;
  const appId = Number(rawId);
  if (!rawId || !Number.isInteger(appId) || appId <= 0) {
    throw new Error("GITHUB_APP_ID は正の整数で指定する");
  }
  const privateKey = keyFile ? readFileSync(keyFile, "utf8") : inlineKey?.replace(/\\n/g, "\n");
  if (!privateKey || !privateKey.includes("PRIVATE KEY")) {
    throw new Error("GITHUB_APP_PRIVATE_KEY または GITHUB_APP_PRIVATE_KEY_FILE に PEM 形式の秘密鍵を指定する");
  }
  if (!secret) {
    throw new Error("GITHUB_WEBHOOK_SECRET を指定する");
  }
  return {
    appId,
    slug: env.GITHUB_APP_SLUG?.trim() || undefined,
    name: env.GITHUB_APP_NAME?.trim() || undefined,
    htmlUrl: env.GITHUB_APP_HTML_URL?.trim() || undefined,
    privateKey,
    webhookSecret: secret,
  };
}

/** GitHub App 自身の認証に使う短命の RS256 JWT（有効 9 分、時計ずれ許容 60 秒） */
export function createAppJwt(appId: number, privateKey: string, nowMs = Date.now()): string {
  const nowSec = Math.floor(nowMs / 1000);
  const header = Buffer.from(JSON.stringify({ alg: "RS256", typ: "JWT" })).toString("base64url");
  const payload = Buffer.from(JSON.stringify({ iat: nowSec - 60, exp: nowSec + 540, iss: String(appId) })).toString("base64url");
  const unsigned = `${header}.${payload}`;
  const signature = createSign("RSA-SHA256").update(unsigned).sign(privateKey, "base64url");
  return `${unsigned}.${signature}`;
}

/** GitHub Webhook の X-Hub-Signature-256（HMAC-SHA256）を定数時間で検証する */
export function verifyWebhookSignature(secret: string, rawBody: Buffer, signatureHeader: string | undefined): boolean {
  if (!secret || !signatureHeader || !signatureHeader.startsWith("sha256=")) return false;
  const expected = Buffer.from(`sha256=${createHmac("sha256", secret).update(rawBody).digest("hex")}`, "utf8");
  const actual = Buffer.from(signatureHeader, "utf8");
  if (expected.length !== actual.length) return false;
  return timingSafeEqual(expected, actual);
}

/** GitHub の Webhook ペイロードを解釈する。フォークからの PR はここで弾く */
export function parseWebhookEvent(eventName: string | undefined, payload: unknown): WebhookEvent {
  if (eventName === "ping") return { kind: "ping" };
  const body = (payload ?? {}) as Record<string, unknown>;
  const repoObj = body.repository as { full_name?: string } | undefined;
  const repo = repoObj?.full_name;
  if (!repo) return { kind: "ignored", reason: "no-repository" };

  if (eventName === "pull_request") {
    const action = body.action as string | undefined;
    const pr = body.pull_request as {
      number?: number;
      title?: string;
      updated_at?: string;
      state?: string;
      head?: { ref?: string; sha?: string; repo?: { full_name?: string } | null };
      base?: { repo?: { full_name?: string } };
    } | undefined;
    if (!pr?.number) return { kind: "ignored", reason: "no-pr-number" };
    if (action === "closed" || pr.state === "closed") {
      return { kind: "pr_closed", repo, number: pr.number };
    }
    if (action === "opened" || action === "synchronize" || action === "reopened" || action === "edited") {
      if (!pr.head?.repo?.full_name || pr.head.repo.full_name !== pr.base?.repo?.full_name) {
        return { kind: "ignored", reason: "fork-pr" };
      }
      if (!pr.head.ref || !pr.head.sha) return { kind: "ignored", reason: "incomplete-pr" };
      return {
        kind: "pr_upsert",
        repo,
        pr: {
          number: pr.number,
          title: pr.title ?? `PR #${pr.number}`,
          branch: pr.head.ref,
          sha: pr.head.sha,
          updatedAt: pr.updated_at ?? new Date().toISOString(),
        },
      };
    }
    return { kind: "ignored", reason: `pr-action:${action ?? "unknown"}` };
  }

  if (eventName === "check_run") {
    const action = body.action as string | undefined;
    const checkRun = body.check_run as {
      head_sha?: string;
      pull_requests?: { number?: number }[];
    } | undefined;
    if (action === "rerequested" && checkRun?.head_sha) {
      const numbers = (checkRun.pull_requests ?? []).map((p) => p.number).filter((n): n is number => typeof n === "number");
      return { kind: "check_rerequested", repo, headSha: checkRun.head_sha, numbers };
    }
    return { kind: "ignored", reason: `check_run-action:${action ?? "unknown"}` };
  }

  return { kind: "ignored", reason: `event:${eventName ?? "unknown"}` };
}

export type GitHubAppStoreOptions = {
  filePath: string;
  publicUrl: () => string;
  envCredentials?: GitHubAppCredentials;
  /** GitHub Enterprise やテスト用モックサーバーに向けるときだけ変える */
  apiBaseUrl?: string;
  githubWebUrl?: string;
};

export class GitHubAppStore {
  private readonly filePath: string;
  private readonly publicUrl: () => string;
  private readonly envCredentials?: GitHubAppCredentials;
  private readonly apiBaseUrl: string;
  private readonly githubWebUrl: string;
  private readonly tokens = new Map<string, CachedToken>();
  private readonly pendingStates = new Map<string, PendingState>();
  private readonly listeners = new Set<() => void>();
  private cachedMeta?: { appId: number; slug?: string; name?: string; htmlUrl?: string };
  private cachedStatus?: { key: string; expiresAtMs: number; value: GitHubAppStatus };

  constructor(options: GitHubAppStoreOptions) {
    this.filePath = options.filePath;
    this.publicUrl = options.publicUrl;
    this.envCredentials = options.envCredentials;
    this.apiBaseUrl = (options.apiBaseUrl ?? "https://api.github.com").replace(/\/$/, "");
    this.githubWebUrl = (options.githubWebUrl ?? "https://github.com").replace(/\/$/, "");
  }

  onChange(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  /** 現在有効な資格情報。環境変数があればそれを優先し、無ければ保存済みファイルを読む */
  current(): { credentials: GitHubAppCredentials; source: "env" | "file" } | undefined {
    if (this.envCredentials) return { credentials: this.envCredentials, source: "env" };
    if (!existsSync(this.filePath)) return undefined;
    try {
      const parsed = JSON.parse(readFileSync(this.filePath, "utf8")) as GitHubAppCredentials;
      if (!parsed.appId || !parsed.privateKey || !parsed.webhookSecret) return undefined;
      return { credentials: parsed, source: "file" };
    } catch {
      return undefined;
    }
  }

  isConfigured(): boolean {
    return this.current() !== undefined;
  }

  save(credentials: GitHubAppCredentials): void {
    mkdirSync(dirname(this.filePath), { recursive: true });
    writeFileSync(this.filePath, JSON.stringify(credentials, null, 2), { mode: 0o600 });
    chmodSync(this.filePath, 0o600);
    this.tokens.clear();
    this.cachedMeta = undefined;
    this.cachedStatus = undefined;
    for (const listener of this.listeners) listener();
  }

  clear(): void {
    if (this.envCredentials) throw new HttpError(409, "環境変数で設定された GitHub App は画面から解除できません");
    rmSync(this.filePath, { force: true });
    this.tokens.clear();
    this.cachedMeta = undefined;
    this.cachedStatus = undefined;
    for (const listener of this.listeners) listener();
  }

  /** GitHub App Manifest フローを開始するためのフォーム送信先と JSON を作る */
  createManifest(org?: string): CreateGitHubManifestResponse {
    const trimmedOrg = org?.trim();
    if (trimmedOrg && !/^[a-zA-Z0-9-]+$/.test(trimmedOrg)) {
      throw new HttpError(400, "Organization 名は英数字とハイフンだけで指定してください");
    }
    this.pruneStates();
    const state = randomBytes(16).toString("base64url");
    this.pendingStates.set(state, { expiresAtMs: Date.now() + stateTtlMs });

    const base = this.publicUrl().replace(/\/$/, "");
    // GitHub App の名前は GitHub 全体で一意かつ 34 文字以内
    const suffix = randomBytes(3).toString("hex");
    const name = `Web iOS Sim (${suffix})`.slice(0, 34);
    const manifest = {
      name,
      url: base,
      hook_attributes: {
        url: `${base}/api/github/webhook`,
        active: true,
      },
      redirect_url: `${base}/api/github/manifest/callback`,
      public: false,
      default_permissions: {
        contents: "read",
        pull_requests: "write",
        checks: "write",
        metadata: "read",
      },
      default_events: ["pull_request", "check_run"],
    };
    const actionUrl = trimmedOrg
      ? `${this.githubWebUrl}/organizations/${encodeURIComponent(trimmedOrg)}/settings/apps/new?state=${encodeURIComponent(state)}`
      : `${this.githubWebUrl}/settings/apps/new?state=${encodeURIComponent(state)}`;
    return { actionUrl, manifest: JSON.stringify(manifest) };
  }

  /** GitHub からのリダイレクト（code と state）を検証し、秘密鍵と Webhook Secret に交換して保存する */
  async completeManifest(code: string, state: string): Promise<GitHubAppCredentials & { installUrl: string }> {
    this.pruneStates();
    const pending = this.pendingStates.get(state);
    this.pendingStates.delete(state);
    if (!pending || pending.expiresAtMs < Date.now()) {
      throw new HttpError(400, "セットアップの有効期限が切れているか、不正な state です。管理画面からもう一度お試しください");
    }
    if (!code) throw new HttpError(400, "GitHub から code が渡されませんでした");

    const response = await fetch(`${this.apiBaseUrl}/app-manifests/${encodeURIComponent(code)}/conversions`, {
      method: "POST",
      headers: githubHeaders(),
    });
    const data = (await response.json().catch(() => ({}))) as {
      id?: number;
      slug?: string;
      name?: string;
      html_url?: string;
      pem?: string;
      webhook_secret?: string;
      message?: string;
    };
    if (!response.ok || !data.id || !data.pem || !data.webhook_secret) {
      throw new HttpError(502, `GitHub App の作成結果を取得できませんでした: ${data.message ?? `HTTP ${response.status}`}`);
    }
    const credentials: GitHubAppCredentials = {
      appId: data.id,
      slug: data.slug,
      name: data.name,
      htmlUrl: data.html_url,
      privateKey: data.pem,
      webhookSecret: data.webhook_secret,
    };
    this.save(credentials);
    const htmlUrl = credentials.htmlUrl ?? `${this.githubWebUrl}/apps/${credentials.slug ?? ""}`;
    return { ...credentials, installUrl: `${htmlUrl}/installations/new` };
  }

  /** 管理画面用の状態（秘密鍵・Webhook Secret は一切返さない） */
  async status(repo?: string, forceRefresh = false): Promise<GitHubAppStatus> {
    const webhookUrl = `${this.publicUrl().replace(/\/$/, "")}/api/github/webhook`;
    const active = this.current();
    if (!active) return { configured: false, webhookUrl, repo };

    const cacheKey = `${active.credentials.appId}:${active.source}:${repo ?? ""}:${webhookUrl}`;
    if (!forceRefresh && this.cachedStatus && this.cachedStatus.key === cacheKey && this.cachedStatus.expiresAtMs > Date.now()) {
      return this.cachedStatus.value;
    }

    const { credentials, source } = active;
    let { slug, name, htmlUrl } = credentials;
    let error: string | undefined;

    if (!slug || !htmlUrl || !name) {
      if (this.cachedMeta?.appId === credentials.appId) {
        slug ??= this.cachedMeta.slug;
        name ??= this.cachedMeta.name;
        htmlUrl ??= this.cachedMeta.htmlUrl;
      } else {
        try {
          const appInfo = await this.appRequest<{ slug?: string; name?: string; html_url?: string }>(credentials, "GET", "/app");
          slug ??= appInfo.slug;
          name ??= appInfo.name;
          htmlUrl ??= appInfo.html_url;
          this.cachedMeta = { appId: credentials.appId, slug, name, htmlUrl };
        } catch (e) {
          error = e instanceof Error ? e.message : String(e);
        }
      }
    }

    const installUrl = htmlUrl ? `${htmlUrl}/installations/new` : slug ? `${this.githubWebUrl}/apps/${slug}/installations/new` : undefined;
    let installed: boolean | undefined;
    let installationAccount: string | undefined;

    if (repo && !error) {
      try {
        const inst = await this.appRequest<{ id: number; account?: { login?: string } }>(credentials, "GET", `/repos/${repo}/installation`);
        installed = Boolean(inst.id);
        installationAccount = inst.account?.login;
      } catch (e) {
        if (e instanceof HttpError && e.status === 404) {
          installed = false;
        } else {
          error = e instanceof Error ? e.message : String(e);
        }
      }
    }

    const value: GitHubAppStatus = {
      configured: true,
      source,
      appId: credentials.appId,
      slug,
      name,
      htmlUrl,
      installUrl,
      webhookUrl,
      repo,
      installed,
      installationAccount,
      error,
    };
    this.cachedStatus = { key: cacheKey, expiresAtMs: Date.now() + 30_000, value };
    return value;
  }

  /** 指定リポジトリに絞った短命の Installation Access Token を取得する（期限 5 分前まで再利用） */
  async installationToken(repo: string): Promise<string> {
    const active = this.current();
    if (!active) throw new Error("GitHub App が設定されていない");
    const key = `${active.credentials.appId}:${repo.toLowerCase()}`;
    const cached = this.tokens.get(key);
    if (cached && cached.expiresAtMs - Date.now() > tokenRefreshMarginMs) return cached.token;

    const { credentials } = active;
    let installation: { id: number };
    try {
      installation = await this.appRequest<{ id: number }>(credentials, "GET", `/repos/${repo}/installation`);
    } catch (e) {
      if (e instanceof HttpError && e.status === 404) {
        const hint = credentials.htmlUrl ? `${credentials.htmlUrl}/installations/new` : "GitHub App の設定画面";
        throw new Error(`GitHub App が ${repo} にまだインストールされていません（${hint} から許可してください）`);
      }
      throw e;
    }

    const repoName = repo.split("/")[1];
    const issued = await this.appRequest<{ token: string; expires_at: string }>(
      credentials,
      "POST",
      `/app/installations/${installation.id}/access_tokens`,
      repoName ? { repositories: [repoName] } : undefined,
    );
    this.tokens.set(key, { token: issued.token, expiresAtMs: Date.parse(issued.expires_at) });
    return issued.token;
  }

  /** Installation Access Token で GitHub REST API を呼ぶ */
  async repoRequest<T>(repo: string, method: string, path: string, body?: unknown): Promise<{ data: T; headers: Headers }> {
    const attempt = async (): Promise<Response> => {
      const token = await this.installationToken(repo);
      return fetch(this.resolveUrl(path), {
        method,
        headers: {
          ...githubHeaders(token),
          ...(body === undefined ? {} : { "content-type": "application/json" }),
        },
        body: body === undefined ? undefined : JSON.stringify(body),
      });
    };

    let response = await attempt();
    if (response.status === 401) {
      const active = this.current();
      if (active) this.tokens.delete(`${active.credentials.appId}:${repo.toLowerCase()}`);
      response = await attempt();
    }
    const text = await response.text();
    const parsed = text ? (JSON.parse(text) as unknown) : {};
    if (!response.ok) {
      const message = (parsed as { message?: string })?.message ?? `HTTP ${response.status}`;
      throw new HttpError(response.status, `GitHub API (${method} ${path}): ${message}`);
    }
    return { data: parsed as T, headers: response.headers };
  }

  /** Link ヘッダー（rel="next"）を辿って全ページ取得する */
  async repoPaginate<T>(repo: string, path: string): Promise<T[]> {
    const items: T[] = [];
    let nextUrl: string | undefined = path;
    while (nextUrl) {
      const { data, headers } = await this.repoRequest<T[]>(repo, "GET", nextUrl);
      items.push(...data);
      nextUrl = parseNextLink(headers.get("link"));
    }
    return items;
  }

  private async appRequest<T>(credentials: GitHubAppCredentials, method: string, path: string, body?: unknown): Promise<T> {
    const jwt = createAppJwt(credentials.appId, credentials.privateKey);
    const response = await fetch(this.resolveUrl(path), {
      method,
      headers: {
        ...githubHeaders(jwt),
        ...(body === undefined ? {} : { "content-type": "application/json" }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    const parsed = text ? (JSON.parse(text) as unknown) : {};
    if (!response.ok) {
      const message = (parsed as { message?: string })?.message ?? `HTTP ${response.status}`;
      throw new HttpError(response.status, `GitHub App API (${method} ${path}): ${message}`);
    }
    return parsed as T;
  }

  private resolveUrl(pathOrUrl: string): string {
    if (pathOrUrl.startsWith("http://") || pathOrUrl.startsWith("https://")) return pathOrUrl;
    return `${this.apiBaseUrl}${pathOrUrl.startsWith("/") ? "" : "/"}${pathOrUrl}`;
  }

  private pruneStates(): void {
    const now = Date.now();
    for (const [key, value] of this.pendingStates) {
      if (value.expiresAtMs < now) this.pendingStates.delete(key);
    }
  }
}

function githubHeaders(bearer?: string): Record<string, string> {
  return {
    accept: "application/vnd.github+json",
    "x-github-api-version": "2022-11-28",
    "user-agent": "web-ios-simulator",
    ...(bearer ? { authorization: `Bearer ${bearer}` } : {}),
  };
}

function parseNextLink(linkHeader: string | null): string | undefined {
  if (!linkHeader) return undefined;
  for (const part of linkHeader.split(",")) {
    const match = part.match(/<([^>]+)>;\s*rel="next"/);
    if (match?.[1]) return match[1];
  }
  return undefined;
}
