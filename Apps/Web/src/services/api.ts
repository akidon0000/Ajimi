import type { CreateSessionRequest, SessionInfo } from "@wis/protocol";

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
  list: (token: string) => call<SessionInfo[]>(token, "GET", "/api/sessions"),
  create: (token: string, request: CreateSessionRequest) => call<SessionInfo>(token, "POST", "/api/sessions", request),
  end: (token: string, id: string) => call<{ ok: true }>(token, "DELETE", `/api/sessions/${id}`),
};
