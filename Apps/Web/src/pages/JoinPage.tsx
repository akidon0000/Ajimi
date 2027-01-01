import { useEffect, useState } from "react";
import { publicApi, reasonOf } from "../services/api";
import { recall, remember } from "../services/storage";
import { waitForSession } from "../services/waitForSession";

/** 待機列の再確認の間隔（ミリ秒） */
const pollMs = 3000;

/**
 * トップ（/）。空いている端末があればそのセッションへ移る。
 * 空いていなければ待機列に入り、順番を見せながら、空いたら自動で移る（ADR 0014）。
 */
export function JoinPage() {
  const [message, setMessage] = useState("");
  const [ahead, setAhead] = useState<number | undefined>();
  const [failed, setFailed] = useState(false);

  useEffect(
    () =>
      waitForSession({
        start: () => publicApi.join({ resume: recall("session") }),
        status: publicApi.status,
        ticket: recall("ticket"),
        pollMs,
        onTicket: (ticket) => remember("ticket", ticket),
        onWaiting: setAhead,
        onSession: (sessionId) => {
          remember("session", sessionId);
          window.location.replace(`/s/${sessionId}`);
        },
        onError: (error) => {
          setFailed(true);
          setMessage(reasonOf(error));
        },
      }),
    [],
  );

  return (
    <div className="stage">
      <div className="placeholder">
        {!failed && <div className="spinner" aria-hidden="true" />}
        {ahead !== undefined ? (
          <>
            <p>順番待ち</p>
            <p>前に {ahead} 人います</p>
          </>
        ) : (
          <p>{failed ? "接続に失敗" : "接続中…"}</p>
        )}
        {message && <p className="muted small">{message}</p>}
        {failed && <button onClick={() => window.location.reload()}>再試行</button>}
      </div>
    </div>
  );
}
