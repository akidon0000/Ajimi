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
} from "@wis/protocol";

const KEY = "wis-admin-token";

/** 管理トークン。URL の #admin=… から受け取り、localStorage に覚える。 */
export function adminToken(): string {
  const fromHash = new URLSearchParams(window.location.hash.slice(1)).get("admin");
  try {
    if (fromHash) {
      localStorage.setItem(KEY, fromHash);
      history.replaceState(null, "", window.location.pathname);
      return fromHash;
    }
    return localStorage.getItem(KEY) ?? "";
  } catch {
    return fromHash ?? "";
  }
}

async function call<T>(token: string, method: string, path: string, body?: unknown): Promise<T> {
  const response = await fetch(path, {
    method,
    headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = (await response.json().catch(() => ({}))) as { error?: string };
  if (!response.ok) throw new Error(data.error ?? `HTTP ${response.status}`);
  return data as T;
}

export const api = {
  stats: (token: string) => call<StatsResponse>(token, "GET", "/api/stats"),
  list: (token: string) => call<SessionInfo[]>(token, "GET", "/api/sessions"),
  hosts: (token: string) => call<HostInfo[]>(token, "GET", "/api/hosts"),
  pauseHost: (token: string, id: string, paused: boolean) => call<{ ok: true }>(token, "POST", `/api/hosts/${id}/${paused ? "pause" : "resume"}`),
  revokeHost: (token: string, id: string) => call<{ ok: true }>(token, "DELETE", `/api/hosts/${id}`),
  retrySlot: (token: string, id: string, slot: number) => call<{ ok: true }>(token, "POST", `/api/hosts/${id}/slots/${slot}/retry`),
  create: (token: string, request: CreateSessionRequest) => call<SessionInfo>(token, "POST", "/api/sessions", request),
  end: (token: string, id: string) => call<{ ok: true }>(token, "DELETE", `/api/sessions/${id}`),
  githubApp: (token: string, refresh = false) => call<GitHubAppStatus>(token, "GET", `/api/github/app${refresh ? "?refresh=1" : ""}`),
  createGitHubManifest: (token: string, request: CreateGitHubManifestRequest) => call<CreateGitHubManifestResponse>(token, "POST", "/api/github/manifest", request),
  clearGitHubApp: (token: string) => call<{ ok: true }>(token, "DELETE", "/api/github/app"),
};

/** 認証の要らない API（参加者用）。 */
export const publicApi = {
  health: async (): Promise<{ ok: boolean; join?: boolean; previews?: boolean }> => {
    const response = await fetch("/api/health");
    return response.json();
  },
  prs: async (): Promise<PrListResponse> => {
    const response = await fetch("/api/prs");
    const data = (await response.json().catch(() => ({}))) as { error?: string };
    if (!response.ok) throw new Error(data.error ?? `HTTP ${response.status}`);
    return data as PrListResponse;
  },
  pr: async (number: number): Promise<PrPreviewInfo> => {
    const response = await fetch(`/api/prs/${number}`);
    const data = (await response.json().catch(() => ({}))) as { error?: string };
    if (!response.ok) throw new Error(data.error ?? `HTTP ${response.status}`);
    return data as PrPreviewInfo;
  },
  openPr: async (number: number, request: PrOpenRequest): Promise<PrOpenResult> => {
    const response = await fetch(`/api/prs/${number}/open`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(request),
    });
    const data = (await response.json().catch(() => ({}))) as { error?: string };
    if (!response.ok) throw new Error(data.error ?? `HTTP ${response.status}`);
    return data as PrOpenResult;
  },
  openPrOnMac: async (number: number): Promise<MacOpenResult> => {
    const response = await fetch(`/api/prs/${number}/mac`, { method: "POST" });
    const data = (await response.json().catch(() => ({}))) as { error?: string };
    if (!response.ok) throw new Error(data.error ?? `HTTP ${response.status}`);
    return data as MacOpenResult;
  },
  retryPr: async (number: number): Promise<PrPreviewInfo> => {
    const response = await fetch(`/api/prs/${number}/retry`, { method: "POST" });
    const data = (await response.json().catch(() => ({}))) as { error?: string };
    if (!response.ok) throw new Error(data.error ?? `HTTP ${response.status}`);
    return data as PrPreviewInfo;
  },
  join: async (request: JoinRequest): Promise<JoinResult> => {
    const response = await fetch("/api/join", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(request),
    });
    const data = (await response.json().catch(() => ({}))) as { error?: string };
    if (!response.ok) throw new Error(data.error ?? `HTTP ${response.status}`);
    return data as JoinResult;
  },
  /** 待機列の再確認。時間切れ（404）のときは、もう一度 join から始める。 */
  status: async (ticket: string): Promise<JoinResult> => {
    const response = await fetch(`/api/join/${ticket}`);
    const data = (await response.json().catch(() => ({}))) as { error?: string };
    if (!response.ok) throw new Error(data.error ?? `HTTP ${response.status}`);
    return data as JoinResult;
  },
};
