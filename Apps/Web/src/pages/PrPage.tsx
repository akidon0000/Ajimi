import { useEffect, useState } from "react";
import type { PrPreviewInfo } from "@wis/protocol";
import { publicApi } from "../services/api";
import { SessionPage } from "./SessionPage";

const SESSION_KEY = "wis-session";
const pollMs = 2000;

function readSession(): string | undefined {
  try {
    return localStorage.getItem(SESSION_KEY) ?? undefined;
  } catch {
    return undefined;
  }
}

function writeSession(id: string | undefined): void {
  try {
    if (id === undefined) localStorage.removeItem(SESSION_KEY);
    else localStorage.setItem(SESSION_KEY, id);
  } catch {
    // 覚えられなくても動作する
  }
}

/**
 * PR プレビュー画面（/pr/<番号>）。
 * ビルド済みならそのまま端末を割り当てて本番の操作画面を表示し、ビルド中・空き待ちなら自動でポーリングする。
 */
export function PrPage({ number }: { number: number }) {
  const [sessionId, setSessionId] = useState<string | null>(null);
  const [preview, setPreview] = useState<PrPreviewInfo | null>(null);
  const [ahead, setAhead] = useState<number | undefined>();
  const [error, setError] = useState("");
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    let cancelled = false;
    let timer: ReturnType<typeof setTimeout> | undefined;

    const waitTicket = async (ticket: string) => {
      try {
        const result = await publicApi.status(ticket);
        if (cancelled) return;
        if (result.kind === "session") {
          writeSession(result.session.id);
          setAhead(undefined);
          setSessionId(result.session.id);
          return;
        }
        setAhead(result.ahead);
        timer = setTimeout(() => void waitTicket(result.ticket), pollMs);
      } catch {
        if (!cancelled) timer = setTimeout(() => void open(), pollMs);
      }
    };

    const open = async () => {
      try {
        const result = await publicApi.openPr(number, { resume: readSession() });
        if (cancelled) return;
        setPreview(result.preview);
        setError("");
        setFailed(false);
        if (result.kind === "session") {
          writeSession(result.session.id);
          setAhead(undefined);
          setSessionId(result.session.id);
          return;
        }
        if (result.kind === "waiting") {
          setAhead(result.ahead);
          timer = setTimeout(() => void waitTicket(result.ticket), pollMs);
          return;
        }
        if (result.kind === "failed") {
          setFailed(true);
          setError(result.preview.error ?? "ビルドに失敗しました");
          return;
        }
        // building / waiting / asleep: ビルドが終わるまで待つ
        timer = setTimeout(() => void open(), pollMs);
      } catch (e) {
        if (cancelled) return;
        setFailed(true);
        setError(e instanceof Error ? e.message : String(e));
      }
    };

    void open();
    return () => {
      cancelled = true;
      if (timer) clearTimeout(timer);
    };
  }, [number]);

  const header = (
    <div className="pr-bar">
      <a href="/prs">← PR 一覧</a>
      <span className="pr-bar-title">
        #{number} {preview?.title ?? ""}
      </span>
      {preview?.builtSha && <span className="muted small">{preview.builtSha}</span>}
      <a href={`/pr/${number}/mac`}>Mac で開く</a>
    </div>
  );

  if (sessionId) return <SessionPage sessionId={sessionId} header={header} />;

  return (
    <div className="stage">
      {header}
      <div className="device">
        <div className="placeholder pr-status">
          {!failed && <div className="spinner" aria-hidden="true" />}
          {ahead !== undefined ? (
            <>
              <p>端末の空きを待っています</p>
              <p className="muted small">前に {ahead} 人います</p>
            </>
          ) : failed ? (
            <>
              <p>開けませんでした</p>
              {error && <pre className="pr-error">{error}</pre>}
              <div className="row" style={{ justifyContent: "center" }}>
                <button
                  onClick={() => {
                    void publicApi.retryPr(number).finally(() => window.location.reload());
                  }}
                >
                  再試行
                </button>
                <a className="button" href="/prs">PR 一覧へ</a>
              </div>
            </>
          ) : (
            <>
              <p>{preview?.state === "building" ? "ビルド中…" : preview?.state === "waiting" ? "ビルドの順番を待っています…" : "開いています…"}</p>
              {preview && <p className="muted small">{preview.branch} · {preview.sha}</p>}
            </>
          )}
        </div>
      </div>
    </div>
  );
}
