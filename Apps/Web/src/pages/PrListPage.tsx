import { useEffect, useState } from "react";
import type { PrListResponse, PrPreviewState } from "@wis/protocol";
import { publicApi } from "../services/api";

const stateLabel: Record<PrPreviewState, string> = {
  ready: "試せます",
  building: "ビルド中",
  waiting: "順番待ち",
  failed: "ビルド失敗",
  asleep: "開くとビルド",
};

/** 開いている PR の一覧（/prs）。タップすると /pr/<番号> を開く。 */
export function PrListPage() {
  const [data, setData] = useState<PrListResponse | null>(null);
  const [error, setError] = useState("");

  useEffect(() => {
    let cancelled = false;
    const load = async () => {
      try {
        const res = await publicApi.prs();
        if (!cancelled) {
          setData(res);
          setError("");
        }
      } catch (e) {
        if (!cancelled) setError(e instanceof Error ? e.message : String(e));
      }
    };
    void load();
    const timer = setInterval(() => void load(), 5000);
    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, []);

  return (
    <div className="panel">
      <h1>PR プレビュー</h1>
      <p className="muted small">{data ? data.repo : "読み込み中…"}</p>
      {error && <p className="error">{error}</p>}
      {data && data.previews.length === 0 && <p className="muted">開いている PR はありません。</p>}
      <ul className="pr-list">
        {data?.previews.map((pr) => (
          <li key={pr.number}>
            <a className="pr-card" href={`/pr/${pr.number}`}>
              <div className="pr-card-head">
                <strong>#{pr.number} {pr.title}</strong>
                <span className={`badge pr-${pr.state}`}>{stateLabel[pr.state]}</span>
              </div>
              <div className="muted small">
                {pr.branch} · {pr.builtSha ?? pr.sha}
              </div>
            </a>
          </li>
        ))}
      </ul>
    </div>
  );
}
