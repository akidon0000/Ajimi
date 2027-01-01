// 管理画面から GitHub App を作り、その状態を見せる（ADR 0029）。
import { randomBytes } from "node:crypto";
import type { CreateGitHubManifestResponse, GitHubAppStatus } from "@wis/protocol";
import { HttpError, publicMessageOf } from "../shared/errors.ts";
import { GitHubApi, GitHubApiError } from "./api.ts";
import { GitHubCredentialStore, type GitHubAppCredentials } from "./credentials.ts";

const stateTtlMs = 15 * 60_000;

export type GitHubAppOptions = {
  filePath: string;
  publicUrl: () => string;
  envCredentials?: GitHubAppCredentials;
  /** GitHub Enterprise やテスト用モックサーバーに向けるときだけ変える */
  apiBaseUrl?: string;
  githubWebUrl?: string;
};

export class GitHubApp {
  readonly credentials: GitHubCredentialStore;
  readonly api: GitHubApi;
  private readonly publicUrl: () => string;
  private readonly githubWebUrl: string;
  private readonly pendingStates = new Map<string, { expiresAtMs: number }>();
  private cachedMeta?: { appId: number; slug?: string; name?: string; htmlUrl?: string };
  private cachedStatus?: { key: string; expiresAtMs: number; value: GitHubAppStatus };

  constructor(options: GitHubAppOptions) {
    this.credentials = new GitHubCredentialStore(options.filePath, options.envCredentials);
    this.api = new GitHubApi(this.credentials, options.apiBaseUrl);
    this.publicUrl = options.publicUrl;
    this.githubWebUrl = (options.githubWebUrl ?? "https://github.com").replace(/\/$/, "");
    this.credentials.onChange(() => {
      this.cachedMeta = undefined;
      this.cachedStatus = undefined;
    });
  }

  isConfigured(): boolean {
    return this.credentials.current() !== undefined;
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
    const name = `Ajimi (${suffix})`.slice(0, 34);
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
        actions: "read",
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

    const response = await this.api.convertManifest(code);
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
    this.credentials.save(credentials);
    const htmlUrl = credentials.htmlUrl ?? `${this.githubWebUrl}/apps/${credentials.slug ?? ""}`;
    return { ...credentials, installUrl: `${htmlUrl}/installations/new` };
  }

  /** 管理画面用の状態（秘密鍵・Webhook Secret は一切返さない） */
  async status(repo?: string, forceRefresh = false): Promise<GitHubAppStatus> {
    const webhookUrl = `${this.publicUrl().replace(/\/$/, "")}/api/github/webhook`;
    const active = this.credentials.current();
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
          const appInfo = await this.api.appRequest<{ slug?: string; name?: string; html_url?: string }>(credentials, "GET", "/app");
          slug ??= appInfo.slug;
          name ??= appInfo.name;
          htmlUrl ??= appInfo.html_url;
          this.cachedMeta = { appId: credentials.appId, slug, name, htmlUrl };
        } catch (e) {
          error = e instanceof GitHubApiError ? e.message : publicMessageOf(e, "GitHub App");
        }
      }
    }

    const installUrl = htmlUrl ? `${htmlUrl}/installations/new` : slug ? `${this.githubWebUrl}/apps/${slug}/installations/new` : undefined;
    let installed: boolean | undefined;
    let installationAccount: string | undefined;

    if (repo && !error) {
      try {
        const inst = await this.api.appRequest<{ id: number; account?: { login?: string } }>(credentials, "GET", `/repos/${repo}/installation`);
        installed = Boolean(inst.id);
        installationAccount = inst.account?.login;
      } catch (e) {
        if (e instanceof GitHubApiError && e.status === 404) {
          installed = false;
        } else {
          error = e instanceof GitHubApiError ? e.message : publicMessageOf(e, "GitHub App");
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

  private pruneStates(): void {
    const now = Date.now();
    for (const [key, value] of this.pendingStates) {
      if (value.expiresAtMs < now) this.pendingStates.delete(key);
    }
  }
}
