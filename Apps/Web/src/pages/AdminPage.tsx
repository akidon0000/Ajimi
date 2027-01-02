import { useCallback, useEffect, useState } from "react";
import type { HostInfo, SessionInfo, StatsResponse, UsageResponse } from "@wis/protocol";
import { GitHubAppSection } from "../components/admin/GitHubAppSection";
import { NewSessionSection } from "../components/admin/NewSessionSection";
import { SessionSection, stateLabel } from "../components/admin/SessionSection";
import { StatsSection } from "../components/admin/StatsSection";
import { TokenForm } from "../components/admin/TokenForm";
import { UsageSection } from "../components/admin/UsageSection";
import { HostList } from "../components/HostList";
import { api, reasonOf } from "../services/api";
import { recall, remember } from "../services/storage";

/** 管理トークン。URL の #admin=… から受け取り、覚えておく。 */
function initialToken(): string {
  const fromHash = new URLSearchParams(window.location.hash.slice(1)).get("admin");
  if (!fromHash) return recall("adminToken") ?? "";
  remember("adminToken", fromHash);
  history.replaceState(null, "", window.location.pathname);
  return fromHash;
}

export function AdminPage() {
  const [token, setToken] = useState(initialToken);
  return token ? <Dashboard token={token} /> : <TokenForm onSubmit={setToken} />;
}

function Dashboard({ token }: { token: string }) {
  const [sessions, setSessions] = useState<SessionInfo[]>([]);
  const [hosts, setHosts] = useState<HostInfo[]>([]);
  const [stats, setStats] = useState<StatsResponse>();
  const [usage, setUsage] = useState<UsageResponse>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  const refresh = useCallback(async () => {
    try {
      setSessions(await api.list(token));
      setHosts(await api.hosts(token));
      setStats(await api.stats(token));
      setUsage(await api.usage(token));
      setError("");
    } catch (e) {
      setError(reasonOf(e));
    }
  }, [token]);

  useEffect(() => {
    void refresh();
    const timer = setInterval(() => void refresh(), 2000);
    return () => clearInterval(timer);
  }, [refresh]);

  /** 操作して、一覧を取り直す。失敗したら理由を出す */
  async function act(action: () => Promise<unknown>) {
    setBusy(true);
    try {
      await action();
      await refresh();
    } catch (e) {
      setError(reasonOf(e));
    } finally {
      setBusy(false);
    }
  }

  function revoke(host: HostInfo) {
    if (window.confirm(`${host.name} の登録を取り消します。使用中の人の画面も終わります。よろしいですか？`)) void act(() => api.revokeHost(token, host.id));
  }

  const actives = sessions.filter((s) => s.state !== "TERMINATED" && s.state !== "FAILED");
  const last = sessions[0];

  return (
    <main className="panel">
      <h1>Ajimi</h1>
      <p className="muted">デモセッションを作って、URL を相手に送ります。相手はブラウザで開くだけです。</p>

      {error && <p className="error">{error}</p>}

      {stats && <StatsSection stats={stats} />}
      {usage && <UsageSection usage={usage} />}
      <HostList
        hosts={hosts}
        busy={busy}
        onPause={(id, paused) => void act(() => api.pauseHost(token, id, paused))}
        onRevoke={revoke}
        onRetry={(id, slot) => void act(() => api.retrySlot(token, id, slot))}
      />
      <GitHubAppSection token={token} busy={busy} act={act} />
      <NewSessionSection busy={busy} onCreate={(request) => void act(() => api.create(token, request))} />
      {actives.map((session) => (
        <SessionSection key={session.id} session={session} busy={busy} onEnd={() => void act(() => api.end(token, session.id))} />
      ))}

      {actives.length === 0 && last && (
        <p className="muted">
          前のセッション: {stateLabel[last.state] ?? last.state}
          {last.message ? `（${last.message}）` : ""}
        </p>
      )}
    </main>
  );
}
