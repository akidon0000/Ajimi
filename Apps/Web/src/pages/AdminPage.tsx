import { useCallback, useEffect, useState } from "react";
import type { GitHubAppStatus, HostInfo, SessionInfo, StatsResponse } from "@wis/protocol";
import { HostList } from "../components/HostList";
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
  const [hosts, setHosts] = useState<HostInfo[]>([]);
  const [stats, setStats] = useState<StatsResponse>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [copied, setCopied] = useState(false);
  const [bundleId, setBundleId] = useState("");
  const [appPath, setAppPath] = useState("");
  const [githubApp, setGithubApp] = useState<GitHubAppStatus>();
  const [githubOrg, setGithubOrg] = useState("");

  const refreshGitHubApp = useCallback(
    async (force = false) => {
      if (!token) return;
      try {
        setGithubApp(await api.githubApp(token, force));
      } catch {
        // セッション一覧のポーリングは止めない
      }
    },
    [token],
  );

  const refresh = useCallback(async () => {
    if (!token) return;
    try {
      setSessions(await api.list(token));
      setHosts(await api.hosts(token));
      setStats(await api.stats(token));
      setError("");
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    }
  }, [token]);

  useEffect(() => {
    void refresh();
    void refreshGitHubApp();
    const timer = setInterval(() => void refresh(), 2000);
    return () => clearInterval(timer);
  }, [refresh, refreshGitHubApp]);

  const actives = sessions.filter((s) => s.state !== "TERMINATED" && s.state !== "FAILED");
  const last = sessions[0];

  const create = () => act(() => api.create(token, { appPath: appPath || undefined, bundleId: bundleId || undefined }));

  /** 操作して、一覧を取り直す。失敗したら理由を出す */
  async function act(action: () => Promise<unknown>) {
    setBusy(true);
    try {
      await action();
      await refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  }

  const end = (id: string) => act(() => api.end(token, id));

  function revoke(host: HostInfo) {
    if (window.confirm(`${host.name} の登録を取り消します。使用中の人の画面も終わります。よろしいですか？`)) void act(() => api.revokeHost(token, host.id));
  }

  async function setupGitHubApp() {
    setBusy(true);
    try {
      const { actionUrl, manifest } = await api.createGitHubManifest(token, { org: githubOrg.trim() || undefined });
      const form = document.createElement("form");
      form.method = "POST";
      form.action = actionUrl;
      const input = document.createElement("input");
      input.type = "hidden";
      input.name = "manifest";
      input.value = manifest;
      form.appendChild(input);
      document.body.appendChild(form);
      form.submit();
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
      setBusy(false);
    }
  }

  function disconnectGitHubApp() {
    if (!window.confirm("この Mac に保存した GitHub App の秘密鍵と設定を削除します。よろしいですか？")) return;
    void act(async () => {
      await api.clearGitHubApp(token);
      await refreshGitHubApp(true);
    });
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

      <HostList
        hosts={hosts}
        busy={busy}
        onPause={(id, paused) => void act(() => api.pauseHost(token, id, paused))}
        onRevoke={revoke}
        onRetry={(id, slot) => void act(() => api.retrySlot(token, id, slot))}
      />

      {githubApp && (
        <section>
          <h2>GitHub App（PR プレビュー連携）</h2>
          {githubApp.configured ? (
            <>
              <p className="muted">
                <strong>{githubApp.name ?? githubApp.slug ?? `App #${githubApp.appId}`}</strong>（ID: {githubApp.appId} /{" "}
                {githubApp.source === "env" ? "環境変数で設定" : "ファイルに保存"}）
              </p>
              {githubApp.repo && (
                <p className="muted">
                  対象リポジトリ <code>{githubApp.repo}</code>:{" "}
                  {githubApp.installed ? "インストール済み（Webhook・Check Run・Bot コメント有効）" : "未インストール — 下のボタンから対象リポジトリを許可してください"}
                </p>
              )}
              {githubApp.error && <p className="error">{githubApp.error}</p>}
              <div className="urlbox">
                <code>Webhook: {githubApp.webhookUrl}</code>
                <button onClick={() => copy(githubApp.webhookUrl)}>{copied ? "コピーした" : "コピー"}</button>
              </div>
              <div className="row">
                {githubApp.installUrl && (
                  <a className="button" href={githubApp.installUrl} target="_blank" rel="noreferrer">
                    リポジトリにインストール / 設定
                  </a>
                )}
                <button disabled={busy} onClick={() => void refreshGitHubApp(true)}>
                  状態を再確認
                </button>
                {githubApp.source === "file" && (
                  <button className="danger" disabled={busy} onClick={disconnectGitHubApp}>
                    連携を解除
                  </button>
                )}
              </div>
            </>
          ) : (
            <>
              <p className="muted">
                PR の自動検知（Webhook）・Check Run・Bot 名義コメントを使うための自前 GitHub App を数クリックで作成します（公開 URL で動かしてから作成してください）。
              </p>
              <label>
                Organization 名（任意。個人アカウントに作る場合は空欄）
                <input value={githubOrg} onChange={(e) => setGithubOrg(e.target.value)} placeholder="my-org" />
              </label>
              <button className="primary" disabled={busy} onClick={() => void setupGitHubApp()}>
                GitHub App を自動作成する
              </button>
            </>
          )}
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
          {active.user && <p className="muted">使っている人: {active.user}</p>}
          {active.device && <p className="muted">端末: {active.device}</p>}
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
