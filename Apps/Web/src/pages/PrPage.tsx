import { useEffect, useState } from "react";
import type { PrPreviewInfo } from "@wis/protocol";
import { publicApi, reasonOf } from "../services/api";
import { recall, remember } from "../services/storage";
import { waitForSession } from "../services/waitForSession";
import { SessionPage } from "./SessionPage";

const pollMs = 2000;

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
    const fail = (reason: string) => {
      setFailed(true);
      setError(reason);
    };
    return waitForSession({
      start: async () => {
        const result = await publicApi.openPr(number, { resume: recall("session") });
        setPreview(result.preview);
        if (result.kind === "session" || result.kind === "waiting") return result;
        if (result.kind === "expired") {
          fail("ビルドの保存期限が切れました。ビルドし直すと、また開けます。");
          return { kind: "stop" };
        }
        if (result.kind === "failed") {
          fail(result.preview.error ?? "ビルドに失敗しました");
          return { kind: "stop" };
        }
        // ビルド中。終わるまで待つ
        return { kind: "retry" };
      },
      status: publicApi.status,
      pollMs,
      onWaiting: setAhead,
      onSession: (id) => {
        remember("session", id);
        setSessionId(id);
      },
      onError: (e) => fail(reasonOf(e)),
    });
  }, [number]);

  const header = (
    <div className="pr-bar">
      <a href="/prs">← PR 一覧</a>
      <span className="pr-bar-title">
        #{number} {preview?.title ?? ""}
      </span>
      {preview?.builtSha && (
        <span className="muted small">
          {preview.branch} · {preview.builtSha}
        </span>
      )}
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
                <button onClick={() => window.location.reload()}>再試行</button>
                {preview?.buildUrl && <a className="button" href={preview.buildUrl}>GitHub でビルドし直す</a>}
                <a className="button" href="/prs">PR 一覧へ</a>
              </div>
            </>
          ) : (
            <>
              <p>{preview?.state === "building" ? "ビルド中…" : preview?.state === "waiting" ? "GitHub Actions のビルドが始まるのを待っています…" : "開いています…"}</p>
              {preview && <p className="muted small">{preview.branch} · {preview.sha}</p>}
            </>
          )}
        </div>
      </div>
    </div>
  );
}
