import type {
  CreateGitHubManifestRequest,
  CreateGitHubManifestResponse,
  CreateSessionRequest,
  GitHubAppStatus,
  HostInfo,
  JoinRequest,
  JoinResult,
  MacOpenResult,
  PrListResponse,
  PrOpenRequest,
  PrOpenResult,
  PrPreviewInfo,
  SessionInfo,
  StatsResponse,
  UsageResponse,
} from "@wis/protocol";

/** API を呼ぶ。失敗したら、サーバーの理由を持った例外にする */
async function call<T>(method: string, path: string, options: { token?: string; body?: unknown } = {}): Promise<T> {
  const headers: Record<string, string> = {};
  if (options.token !== undefined) headers.authorization = `Bearer ${options.token}`;
  if (options.body !== undefined) headers["content-type"] = "application/json";
  const response = await fetch(path, { method, headers, body: options.body === undefined ? undefined : JSON.stringify(options.body) });
  const data = (await response.json().catch(() => ({}))) as { error?: string };
  if (!response.ok) throw new Error(data.error ?? `HTTP ${response.status}`);
  return data as T;
}

/** 管理者の API。管理トークンが要る */
export const api = {
  stats: (token: string) => call<StatsResponse>("GET", "/api/stats", { token }),
  usage: (token: string) => call<UsageResponse>("GET", "/api/usage", { token }),
  list: (token: string) => call<SessionInfo[]>("GET", "/api/sessions", { token }),
  hosts: (token: string) => call<HostInfo[]>("GET", "/api/hosts", { token }),
  pauseHost: (token: string, id: string, paused: boolean) => call<{ ok: true }>("POST", `/api/hosts/${id}/${paused ? "pause" : "resume"}`, { token }),
  revokeHost: (token: string, id: string) => call<{ ok: true }>("DELETE", `/api/hosts/${id}`, { token }),
  retrySlot: (token: string, id: string, slot: number) => call<{ ok: true }>("POST", `/api/hosts/${id}/slots/${slot}/retry`, { token }),
  create: (token: string, body: CreateSessionRequest) => call<SessionInfo>("POST", "/api/sessions", { token, body }),
  end: (token: string, id: string) => call<{ ok: true }>("DELETE", `/api/sessions/${id}`, { token }),
  githubApp: (token: string, refresh = false) => call<GitHubAppStatus>("GET", `/api/github/app${refresh ? "?refresh=1" : ""}`, { token }),
  createGitHubManifest: (token: string, body: CreateGitHubManifestRequest) => call<CreateGitHubManifestResponse>("POST", "/api/github/manifest", { token, body }),
  clearGitHubApp: (token: string) => call<{ ok: true }>("DELETE", "/api/github/app", { token }),
};

/** 管理トークンの要らない API（参加者用）。 */
export const publicApi = {
  health: () => call<{ ok: boolean; join?: boolean; previews?: boolean }>("GET", "/api/health"),
  prs: () => call<PrListResponse>("GET", "/api/prs"),
  openPr: (number: number, body: PrOpenRequest) => call<PrOpenResult>("POST", `/api/prs/${number}/open`, { body }),
  openPrOnMac: (number: number) => call<MacOpenResult>("POST", `/api/prs/${number}/mac`),
  join: (body: JoinRequest) => call<JoinResult>("POST", "/api/join", { body }),
  /** 待機列の再確認。時間切れ（404）のときは、もう一度 join から始める。 */
  status: (ticket: string) => call<JoinResult>("GET", `/api/join/${ticket}`),
};

/** 理由を画面に出せる文字列にする */
export const reasonOf = (error: unknown): string => (error instanceof Error ? error.message : String(error));
