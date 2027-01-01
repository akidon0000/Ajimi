// Cloudflare Access のログインを確かめる（ADR 0030）。Access が付けたトークン（JWT）の署名、宛先、発行元、期限を見る。
import { createPublicKey, verify, type JsonWebKey, type KeyObject } from "node:crypto";
import type { IncomingMessage } from "node:http";
import { messageOf } from "../shared/errors.ts";

export type AccessConfig = {
  /** https://<チーム名>.cloudflareaccess.com */
  issuer: string;
  /** Access のアプリの Application Audience (AUD) Tag */
  audience: string;
};

type Jwk = JsonWebKey & { kid?: string };
type Claims = { iss?: unknown; aud?: unknown; exp?: unknown; nbf?: unknown; email?: unknown; common_name?: unknown };

/** 鍵を取り直す間隔の下限（ミリ秒）。知らない鍵のトークンを送り続けられても、問い合わせを増やさない */
const refetchIntervalMs = 60_000;
/** 取れなかったときに、もう一度試すまでの間隔（ミリ秒） */
const retryIntervalMs = 5_000;
/** 時計のずれの許容（秒） */
const leewaySeconds = 60;

/** ACCESS_TEAM_DOMAIN と ACCESS_AUD。片方だけなら、守られていないまま公開しないように止める */
export function loadAccessFromEnv(env: NodeJS.ProcessEnv = process.env): AccessConfig | undefined {
  const team = env.ACCESS_TEAM_DOMAIN?.trim();
  const audience = env.ACCESS_AUD?.trim();
  if (!team && !audience) return undefined;
  if (!audience) throw new Error("ACCESS_AUD（Access のアプリの AUD タグ）も指定する");
  const name = team?.match(/^(?:https:\/\/)?([a-z0-9-]+)(?:\.cloudflareaccess\.com\/?)?$/i)?.[1];
  if (!name) throw new Error("ACCESS_TEAM_DOMAIN は <チーム名>.cloudflareaccess.com の形で指定する");
  return { issuer: `https://${name.toLowerCase()}.cloudflareaccess.com`, audience };
}

export class AccessVerifier {
  private readonly issuer: string;
  private readonly audience: string;
  private readonly fetchKeys: () => Promise<Jwk[]>;
  private readonly now: () => number;
  private keys = new Map<string, KeyObject>();
  private fetchedAt = -Infinity;
  private fetching?: Promise<void>;

  constructor(options: AccessConfig & { /** テストで差し替える */ fetchKeys?: () => Promise<Jwk[]>; now?: () => number }) {
    this.issuer = options.issuer;
    this.audience = options.audience;
    this.fetchKeys = options.fetchKeys ?? (() => download(`${options.issuer}/cdn-cgi/access/certs`));
    this.now = options.now ?? Date.now;
  }

  /** ログインした人のメールアドレス（サービストークンなら、その名前）。通せなければ undefined */
  authenticate(request: IncomingMessage): Promise<string | undefined> {
    const header = request.headers["cf-access-jwt-assertion"];
    // WebSocket の接続にもヘッダーが付くとは書かれていないので、同じ中身の Cookie も見る
    const cookie = request.headers.cookie?.match(/(?:^|;\s*)CF_Authorization=([^;]+)/)?.[1];
    return this.verify(typeof header === "string" ? header : cookie);
  }

  async verify(token: string | undefined): Promise<string | undefined> {
    const parts = token?.split(".") ?? [];
    if (parts.length !== 3) return undefined;
    const [head, body, signature] = parts as [string, string, string];
    const header = decode<{ alg?: unknown; kid?: unknown }>(head);
    const claims = decode<Claims>(body);
    // 方式はこちらで決める。トークンの言うとおりにすると、署名なしのものを通してしまう
    if (!header || !claims || header.alg !== "RS256" || typeof header.kid !== "string") return undefined;
    const key = await this.key(header.kid);
    if (!key || !verify("RSA-SHA256", Buffer.from(`${head}.${body}`), key, Buffer.from(signature, "base64url"))) return undefined;

    const seconds = this.now() / 1000;
    if (claims.iss !== this.issuer) return undefined;
    if (!(Array.isArray(claims.aud) ? claims.aud : [claims.aud]).includes(this.audience)) return undefined;
    if (typeof claims.exp !== "number" || claims.exp + leewaySeconds < seconds) return undefined;
    if (typeof claims.nbf === "number" && claims.nbf - leewaySeconds > seconds) return undefined;
    return [claims.email, claims.common_name].find((name): name is string => typeof name === "string" && name !== "") ?? "名前の無い利用者";
  }

  private async key(kid: string): Promise<KeyObject | undefined> {
    if (!this.keys.has(kid) && this.now() - this.fetchedAt > refetchIntervalMs) this.fetching ??= this.refresh();
    if (!this.keys.has(kid)) await this.fetching;
    return this.keys.get(kid);
  }

  /** 取れなかったときは、手元の鍵を残す */
  private async refresh(): Promise<void> {
    this.fetchedAt = this.now();
    try {
      const keys = await this.fetchKeys();
      this.keys = new Map(keys.flatMap((jwk) => (jwk.kid ? [[jwk.kid, createPublicKey({ key: jwk, format: "jwk" })] as const] : [])));
    } catch (error) {
      this.fetchedAt = this.now() - refetchIntervalMs + retryIntervalMs;
      console.warn(`[access] Cloudflare Access の鍵を取れなかった: ${messageOf(error)}`);
    } finally {
      this.fetching = undefined;
    }
  }
}

function decode<T extends object>(part: string): T | undefined {
  try {
    const value: unknown = JSON.parse(Buffer.from(part, "base64url").toString("utf8"));
    return value && typeof value === "object" ? (value as T) : undefined;
  } catch {
    return undefined;
  }
}

async function download(url: string): Promise<Jwk[]> {
  const response = await fetch(url, { signal: AbortSignal.timeout(10_000) });
  if (!response.ok) throw new Error(`HTTP ${response.status}`);
  return ((await response.json()) as { keys: Jwk[] }).keys;
}
