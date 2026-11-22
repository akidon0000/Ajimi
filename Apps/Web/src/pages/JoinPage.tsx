import { useEffect, useState } from "react";
import { publicApi } from "../services/api";

const KEY = "wis-session";

/** トップ（/）。開いた人に端末を 1 台割り当てて、そのセッションの画面へ移る（ADR 0011）。 */
export function JoinPage() {
  const [message, setMessage] = useState("端末を用意している…");
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      let resume: string | undefined;
      try {
        resume = localStorage.getItem(KEY) ?? undefined;
      } catch {
        // 覚えられなくても使える。再読み込みで別の端末を取ることになる
      }
      try {
        const session = await publicApi.join({ resume });
        if (cancelled) return;
        try {
          localStorage.setItem(KEY, session.id);
        } catch {
          // 同上
        }
        window.location.replace(`/s/${session.id}`);
      } catch (e) {
        if (cancelled) return;
        setFailed(true);
        setMessage(e instanceof Error ? e.message : String(e));
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  return (
    <div className="stage">
      <div className="placeholder">
        <p>{failed ? "入れなかった" : "つないでいる…"}</p>
        <p className="muted small">{message}</p>
        {failed && <button onClick={() => window.location.reload()}>もう一度</button>}
      </div>
    </div>
  );
}
