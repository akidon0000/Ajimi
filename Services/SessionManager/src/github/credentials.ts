// GitHub App の資格情報の読み込みと保存（ADR 0029）。
import { existsSync, readFileSync, rmSync } from "node:fs";
import { HttpError } from "../shared/errors.ts";
import { writeJson } from "../shared/files.ts";

export type GitHubAppCredentials = {
  appId: number;
  slug?: string;
  name?: string;
  htmlUrl?: string;
  privateKey: string;
  webhookSecret: string;
};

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

/** 環境変数か、管理画面から作って保存したファイルの資格情報 */
export class GitHubCredentialStore {
  private readonly filePath: string;
  private readonly fromEnv?: GitHubAppCredentials;
  private readonly listeners = new Set<() => void>();

  constructor(filePath: string, fromEnv?: GitHubAppCredentials) {
    this.filePath = filePath;
    this.fromEnv = fromEnv;
  }

  onChange(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  /** 現在有効な資格情報。環境変数があればそれを優先し、無ければ保存済みファイルを読む */
  current(): { credentials: GitHubAppCredentials; source: "env" | "file" } | undefined {
    if (this.fromEnv) return { credentials: this.fromEnv, source: "env" };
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
    writeJson(this.filePath, credentials, { secret: true });
    this.changed();
  }

  clear(): void {
    if (this.fromEnv) throw new HttpError(409, "環境変数で設定された GitHub App は画面から解除できません");
    rmSync(this.filePath, { force: true });
    this.changed();
  }

  private changed(): void {
    for (const listener of this.listeners) listener();
  }
}
