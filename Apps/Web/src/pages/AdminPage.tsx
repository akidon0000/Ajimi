import { useCallback, useEffect, useState } from "react";
import type { SessionInfo, StatsResponse } from "@wis/protocol";
import { adminToken, api } from "../services/api";

const stateLabel: Record<string, string> = {
  CREATED: "作成済み",
  STARTING: "起動中",
  READY: "接続待ち",
  CONNECTED: "接続中",
  DISCONNECTED: "切断中",
  TERMINATED: "終了",
  FAILED: "失敗",
};

export function AdminPage() {
  const [token, setToken] = useState(adminToken);
  const [sessions, setSessions] = useState<SessionInfo[]>([]);
  const [stats, setStats] = useState<StatsResponse>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [copied, setCopied] = useState(false);
  const [bundleId, setBundleId] = useState("");
  const [appPath, setAppPath] = useState("");

  const refresh = useCallback(async () => {
    if (!token) return;
    try {
      setSessions(await api.list(token));
      setStats(await api.stats(token));
      setError("");
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    }
  }, [token]);

  useEffect(() => {
    void refresh();
    const timer = setInterval(() => void refresh(), 2000);
    return () => clearInterval(timer);
  }, [refresh]);

  const actives = sessions.filter((s) => s.state !== "TERMINATED" && s.state !== "FAILED");
  const last = sessions[0];

  async function create() {
    setBusy(true);
    try {
      await api.create(token, { appPath: appPath || undefined, bundleId: bundleId || undefined });
      await refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  }

  async function end(id: string) {
    setBusy(true);
    try {
      await api.end(token, id);
      await refresh();
    } finally {
      setBusy(false);
    }
  }

  async function copy(url: string) {
    try {
      await navigator.clipboard.writeText(url);
      setCopied(true);
      setTimeout(() => setCopied(false), 1500);
    } catch {
      window.prompt("URL をコピーしてください", url);
    }
  }

  if (!token) {
    return (
      <main className="panel">
        <h1>Web iOS Simulator</h1>
        <p className="muted">管理トークンを入力してください。起動したときに端末へ出る「管理画面」の URL を開けば自動で入ります。</p>
        <form
          onSubmit={(e) => {
            e.preventDefault();
            const value = new FormData(e.currentTarget).get("token");
            if (typeof value === "string" && value) {
              try {
                localStorage.setItem("wis-admin-token", value);
              } catch {
                // 保存できなくても、この画面の間は使える
              }
              setToken(value);
            }
          }}
        >
          <input name="token" type="password" placeholder="管理トークン" autoFocus />
          <button type="submit">開く</button>
        </form>
      </main>
    );
  }

  return (
    <main className="panel">
      <h1>Web iOS Simulator</h1>
      <p className="muted">デモセッションを作って、URL を相手に送ります。相手はブラウザで開くだけです。</p>

      {error && <p className="error">{error}</p>}

      {stats && (
        <section>
          <h2>アクセス数</h2>
          <p className="muted">
            訪問 {stats.total.visits} 回（人数 {stats.total.uniqueVisitors}）／ 利用 {stats.total.sessions} 回（人数 {stats.total.uniqueUsers}）。人数は日ごとの重複を除いた合計です。
          </p>
          <table>
            <thead>
              <tr>
                <th>日付</th>
                <th>訪問</th>
                <th>訪問人数</th>
                <th>利用</th>
                <th>利用人数</th>
              </tr>
            </thead>
            <tbody>
              {stats.days.slice(0, 14).map((d) => (
                <tr key={d.date}>
                  <td>{d.date}</td>
                  <td>{d.visits}</td>
                  <td>{d.uniqueVisitors}</td>
                  <td>{d.sessions}</td>
                  <td>{d.uniqueUsers}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      )}

      <section>
          <h2>新しいセッション</h2>
          <label>
            バンドル ID（任意）
            <input value={bundleId} onChange={(e) => setBundleId(e.target.value)} placeholder="com.example.app" />
          </label>
          <label>
            .app のパス（任意。Simulator 向けビルド）
            <input value={appPath} onChange={(e) => setAppPath(e.target.value)} placeholder="/path/to/MyApp.app" />
          </label>
          <button className="primary" disabled={busy} onClick={create}>
            セッションを作る
          </button>
        </section>

      {actives.map((active) => (
        <section key={active.id}>
          <h2>
            セッション <span className={`badge ${active.state}`}>{stateLabel[active.state] ?? active.state}</span>
          </h2>
          {active.message && <p className="muted">{active.message}</p>}
          <div className="urlbox">
            <code>{active.url}</code>
            <button onClick={() => copy(active.url)}>{copied ? "コピーした" : "コピー"}</button>
          </div>
          <div className="row">
            <a className="button" href={active.url} target="_blank" rel="noreferrer">
              自分で開く
            </a>
            <a className="button" href={`${active.url}?watch=1`} target="_blank" rel="noreferrer" title="入力は送らない。操作している人に影響しない">
              見るだけ
            </a>
            <button className="danger" disabled={busy} onClick={() => end(active.id)}>
              終了する
            </button>
          </div>
        </section>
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
