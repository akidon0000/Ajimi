import { useCallback, useEffect, useRef, useState } from "react";
import type { MacOpenResult } from "@wis/protocol";
import { publicApi, reasonOf } from "../services/api";

const pollMs = 2000;

/** Mac の Simulator で開くページ（/pr/<番号>/mac）。Mac アプリを ajimi:// で起動する。端末は割り当てない（ADR 0032） */
export function MacPage({ number }: { number: number }) {
  const [result, setResult] = useState<MacOpenResult | null>(null);
  const [error, setError] = useState("");
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  const isMac = /Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints < 2;

  const open = useCallback(async () => {
    clearTimeout(timer.current);
    try {
      // リンクは 1 回しか使えないので、押すたびに新しくもらう
      const next = await publicApi.openPrOnMac(number);
      setResult(next);
      setError("");
      if (next.kind === "ready") window.location.href = next.url;
      if (next.kind === "building") timer.current = setTimeout(() => void open(), pollMs);
    } catch (e) {
      setError(reasonOf(e));
    }
  }, [number]);

  useEffect(() => {
    if (!isMac) return;
    // すぐに呼ばない。開発時に 2 回呼ばれても、Mac アプリを 2 回起動しないようにする
    timer.current = setTimeout(() => void open(), 0);
    return () => clearTimeout(timer.current);
  }, [isMac, open]);

  const preview = result?.preview;
  return (
    <div className="panel">
      <p className="small"><a href="/prs">← PR 一覧</a></p>
      <h1>Mac の Simulator で開く</h1>
      <p className="muted">#{number} {preview?.title ?? ""}</p>
      {!isMac && <p>このページは Mac で開いてください。この端末では、ブラウザで試せます。</p>}
      {isMac && !error && (
        <p>
          {result?.kind === "ready"
            ? "Ajimi アプリを開いています。確認が出たら「開く」を押してください。"
            : result?.kind === "building"
              ? "ビルドが終わるのを待っています。終わると自動で開きます。"
              : result?.kind === "failed"
                ? "この PR はビルドに失敗しました。"
                : result?.kind === "expired"
                  ? "ビルドの保存期限が切れました。ビルドし直すと、また開けます。"
                : "準備しています…"}
        </p>
      )}
      {result?.kind === "failed" && preview?.error && <pre className="pr-error">{preview.error}</pre>}
      {error && <p className="error">{error}</p>}
      <div className="row">
        {isMac && (result?.kind === "ready" || error) && <button onClick={() => void open()}>もう一度開く</button>}
        {(result?.kind === "failed" || result?.kind === "expired") && preview?.buildUrl && <a className="button" href={preview.buildUrl}>GitHub でビルドし直す</a>}
        <a className="button" href={`/pr/${number}`}>ブラウザで試す</a>
      </div>
      {isMac && <p className="muted small">何も起きないときは、この Mac に Ajimi アプリが入っていません。Xcode も要ります。</p>}
    </div>
  );
}
