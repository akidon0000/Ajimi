import { useEffect, useState } from "react";
import { publicApi } from "../services/api";

const SESSION_KEY = "wis-session";
const TICKET_KEY = "wis-ticket";
/** 待機列の再確認の間隔（ミリ秒） */
const pollMs = 3000;

function read(key: string): string | undefined {
  try {
    return localStorage.getItem(key) ?? undefined;
  } catch {
    // 覚えられなくても使える。再読み込みで順番が変わることがある
    return undefined;
  }
}

function write(key: string, value: string | undefined): void {
  try {
    if (value === undefined) localStorage.removeItem(key);
    else localStorage.setItem(key, value);
  } catch {
    // 同上
  }
}

/**
 * トップ（/）。空いている端末があればそのセッションへ移る。
 * 空いていなければ待機列に入り、順番を見せながら、空いたら自動で移る（ADR 0014）。
 */
export function JoinPage() {
  const [message, setMessage] = useState("");
  const [position, setPosition] = useState<number | undefined>();
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    let cancelled = false;
    let timer: ReturnType<typeof setTimeout> | undefined;

    const go = (sessionId: string) => {
      write(TICKET_KEY, undefined);
      write(SESSION_KEY, sessionId);
      window.location.replace(`/s/${sessionId}`);
    };

    // 順番を待つ。ticket が時間切れなら、最初から入り直す。
    const wait = async (ticket: string) => {
      try {
        const result = await publicApi.status(ticket);
        if (cancelled) return;
        handle(result);
      } catch {
        if (cancelled) return;
        write(TICKET_KEY, undefined);
        enter();
      }
    };

    const handle = (result: Awaited<ReturnType<typeof publicApi.join>>) => {
      if (result.kind === "session") {
        go(result.session.id);
        return;
      }
      write(TICKET_KEY, result.ticket);
      setPosition(result.position);
      timer = setTimeout(() => void wait(result.ticket), pollMs);
    };

    const enter = async () => {
      const ticket = read(TICKET_KEY);
      if (ticket) return wait(ticket);
      try {
        const result = await publicApi.join({ resume: read(SESSION_KEY) });
        if (cancelled) return;
        handle(result);
      } catch (e) {
        if (cancelled) return;
        setFailed(true);
        setMessage(e instanceof Error ? e.message : String(e));
      }
    };

    void enter();
    return () => {
      cancelled = true;
      if (timer) clearTimeout(timer);
    };
  }, []);

  return (
    <div className="stage">
      <div className="placeholder">
        {!failed && <div className="spinner" aria-hidden="true" />}
        {position !== undefined ? (
          <>
            <p>順番待ち</p>
            <p>前に {position - 1} 人います</p>
            {position === 1 && <p>次はあなたです</p>}
          </>
        ) : (
          <p>{failed ? "入れなかった" : "つないでいる…"}</p>
        )}
        {message && <p className="muted small">{message}</p>}
        {failed && <button onClick={() => window.location.reload()}>もう一度</button>}
      </div>
    </div>
  );
}
