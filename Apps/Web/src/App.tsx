import { useEffect, useState } from "react";
import { AdminPage } from "./pages/AdminPage";
import { JoinPage } from "./pages/JoinPage";
import { MacPage } from "./pages/MacPage";
import { PrListPage } from "./pages/PrListPage";
import { PrPage } from "./pages/PrPage";
import { SessionPage } from "./pages/SessionPage";
import { publicApi } from "./services/api";

/**
 * /s/<id> が参加者の画面。/pr/<番号> が PR プレビュー、/pr/<番号>/mac が Mac アプリで開くページ、/prs が PR 一覧。
 * それ以外は、管理トークンを持っている（#admin=… か保存済み）なら主催者の画面。
 * 持っていなくて、参加 URL または PR プレビューが有効ならそれぞれの画面を出す（ADR 0011、0028）。
 */
export function App() {
  const sessionMatch = window.location.pathname.match(/^\/s\/([\w-]+)/);
  const prMatch = window.location.pathname.match(/^\/pr\/(\d+)$/);
  const macMatch = window.location.pathname.match(/^\/pr\/(\d+)\/mac$/);
  const isPrList = window.location.pathname === "/prs";
  const [health, setHealth] = useState<{ join: boolean; previews: boolean } | undefined>(undefined);
  const hasToken = (() => {
    try {
      return window.location.hash.includes("admin=") || !!localStorage.getItem("wis-admin-token");
    } catch {
      return window.location.hash.includes("admin=");
    }
  })();

  useEffect(() => {
    if (sessionMatch || prMatch || macMatch || isPrList || hasToken) return;
    publicApi.health().then(
      (h) => setHealth({ join: !!h.join, previews: !!h.previews }),
      () => setHealth({ join: false, previews: false }),
    );
  }, [sessionMatch, prMatch, macMatch, isPrList, hasToken]);

  if (sessionMatch) return <SessionPage sessionId={sessionMatch[1]!} />;
  if (prMatch) return <PrPage number={Number(prMatch[1]!)} />;
  if (macMatch) return <MacPage number={Number(macMatch[1]!)} />;
  if (isPrList) return <PrListPage />;
  if (hasToken) return <AdminPage />;
  if (health === undefined) return null;
  if (health.previews && !health.join) return <PrListPage />;
  if (!health.join) return <AdminPage />;
  return <JoinPage />;
}
