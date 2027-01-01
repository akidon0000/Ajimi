// GitHub の REST API。GitHub App の JWT と、リポジトリに絞ったトークンで呼ぶ（ADR 0029）。
import { createSign } from "node:crypto";
import { createWriteStream } from "node:fs";
import { pipeline } from "node:stream/promises";
import type { GitHubAppCredentials, GitHubCredentialStore } from "./credentials.ts";

const tokenRefreshMarginMs = 5 * 60_000;

/** GitHub が断った。status は GitHub の返した状態コードで、利用者にそのまま返すものではない */
export class GitHubApiError extends Error {
  readonly status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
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

export class GitHubApi {
  private readonly credentials: GitHubCredentialStore;
  private readonly baseUrl: string;
  private readonly tokens = new Map<string, { token: string; expiresAtMs: number }>();

  constructor(credentials: GitHubCredentialStore, baseUrl = "https://api.github.com") {
    this.credentials = credentials;
    this.baseUrl = baseUrl.replace(/\/$/, "");
    credentials.onChange(() => this.tokens.clear());
  }

  /** 指定リポジトリに絞った短命の Installation Access Token を取得する（期限 5 分前まで再利用） */
  async installationToken(repo: string): Promise<string> {
    const active = this.credentials.current();
    if (!active) throw new Error("GitHub App が設定されていない");
    const key = `${active.credentials.appId}:${repo.toLowerCase()}`;
    const cached = this.tokens.get(key);
    if (cached && cached.expiresAtMs - Date.now() > tokenRefreshMarginMs) return cached.token;

    const { credentials } = active;
    let installation: { id: number };
    try {
      installation = await this.appRequest<{ id: number }>(credentials, "GET", `/repos/${repo}/installation`);
    } catch (e) {
      if (e instanceof GitHubApiError && e.status === 404) {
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
    let response = await this.send(method, path, await this.installationToken(repo), body);
    if (response.status === 401) {
      const active = this.credentials.current();
      if (active) this.tokens.delete(`${active.credentials.appId}:${repo.toLowerCase()}`);
      response = await this.send(method, path, await this.installationToken(repo), body);
    }
    return { data: await parse<T>(response, `GitHub API (${method} ${path})`), headers: response.headers };
  }

  /** ファイルに受け取る。GitHub は別の置き場所へ転送する（fetch は、転送先にトークンを送らない） */
  async repoDownload(repo: string, path: string, file: string): Promise<void> {
    const response = await this.send("GET", path, await this.installationToken(repo));
    if (!response.ok || !response.body) throw new GitHubApiError(response.status, `GitHub API (GET ${path}): HTTP ${response.status}`);
    await pipeline(response.body, createWriteStream(file));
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

  /** GitHub App 自身として呼ぶ */
  async appRequest<T>(credentials: GitHubAppCredentials, method: string, path: string, body?: unknown): Promise<T> {
    const response = await this.send(method, path, createAppJwt(credentials.appId, credentials.privateKey), body);
    return parse<T>(response, `GitHub App API (${method} ${path})`);
  }

  /** Manifest から作った App の資格情報を受け取る。まだ App が無いので、認証なしで呼ぶ */
  convertManifest(code: string): Promise<Response> {
    return this.send("POST", `/app-manifests/${encodeURIComponent(code)}/conversions`);
  }

  private send(method: string, path: string, bearer?: string, body?: unknown): Promise<Response> {
    return fetch(this.resolveUrl(path), {
      method,
      headers: { ...githubHeaders(bearer), ...(body === undefined ? {} : { "content-type": "application/json" }) },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  }

  private resolveUrl(pathOrUrl: string): string {
    if (pathOrUrl.startsWith("http://") || pathOrUrl.startsWith("https://")) return pathOrUrl;
    return `${this.baseUrl}${pathOrUrl.startsWith("/") ? "" : "/"}${pathOrUrl}`;
  }
}

async function parse<T>(response: Response, label: string): Promise<T> {
  const text = await response.text();
  const parsed = text ? (JSON.parse(text) as unknown) : {};
  if (!response.ok) throw new GitHubApiError(response.status, `${label}: ${(parsed as { message?: string })?.message ?? `HTTP ${response.status}`}`);
  return parsed as T;
}

function githubHeaders(bearer?: string): Record<string, string> {
  return {
    accept: "application/vnd.github+json",
    "x-github-api-version": "2022-11-28",
    "user-agent": "ajimi",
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
