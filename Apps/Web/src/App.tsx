import { useEffect, useState } from "react";
import { AdminPage } from "./pages/AdminPage";
import { JoinPage } from "./pages/JoinPage";
import { SessionPage } from "./pages/SessionPage";
import { publicApi } from "./services/api";

/**
 * /s/<id> が参加者の画面。
 * それ以外は、管理トークンを持っている（#admin=… か保存済み）なら主催者の画面。
 * 持っていなくて、サーバーが参加 URL を有効にしていれば、端末を割り当てる参加画面（ADR 0011）。
 */
export function App() {
  const match = window.location.pathname.match(/^\/s\/([\w-]+)/);
  const [join, setJoin] = useState<boolean | undefined>(undefined);
  const hasToken = (() => {
    try {
      return window.location.hash.includes("admin=") || !!localStorage.getItem("wis-admin-token");
    } catch {
      return window.location.hash.includes("admin=");
    }
  })();

  useEffect(() => {
    if (match || hasToken) return;
    publicApi.health().then((h) => setJoin(!!h.join), () => setJoin(false));
  }, [match, hasToken]);

  if (match) return <SessionPage sessionId={match[1]!} />;
  if (hasToken || join === false) return <AdminPage />;
  if (join === undefined) return null;
  return <JoinPage />;
}
