import { useCallback, useRef } from "react";
import { KeyboardCatcher, sendText } from "../components/KeyboardCatcher";
import { ScreenCanvas } from "../components/ScreenCanvas";
import { useSimulatorSocket } from "../rtc/useSimulatorSocket";

const label: Record<string, string> = {
  CONNECTING: "つないでいる…",
  RECONNECTING: "つなぎ直している…",
  CREATED: "準備している…",
  STARTING: "Simulator を起動している…",
  READY: "接続できる",
  CONNECTED: "接続中",
  DISCONNECTED: "切れた",
  TERMINATED: "セッションは終了した",
  FAILED: "セッションを始められなかった",
};

export function SessionPage({ sessionId }: { sessionId: string }) {
  const sinkRef = useRef<((jpeg: Blob) => void) | null>(null);
  // canvas ができる前に届いたフレーム（つないだ直後に再送される最後の 1 枚）を、sink の登録まで持っておく。
  // 画面が止まっていると次のフレームが来ないので、捨てると黒いままになる。
  const lastFrameRef = useRef<Blob | null>(null);
  const registerFrameSink = useCallback((sink: (jpeg: Blob) => void) => {
    sinkRef.current = sink;
    if (lastFrameRef.current) sink(lastFrameRef.current);
  }, []);
  const { state, message, screen, send } = useSimulatorSocket(sessionId, (jpeg) => {
    lastFrameRef.current = jpeg;
    sinkRef.current?.(jpeg);
  });
  const keyboardRef = useRef<HTMLTextAreaElement>(null);

  const finished = state === "TERMINATED" || state === "FAILED";
  const live = state === "CONNECTED" && screen;

  return (
    <div className="stage">
      <div className="device">
        {screen && !finished ? (
          <ScreenCanvas
            width={screen.width}
            height={screen.height}
            registerFrameSink={registerFrameSink}
            send={send}
            onMouseDown={() => keyboardRef.current?.focus({ preventScroll: true })}
          />
        ) : (
          <div className="placeholder">
            <p>{label[state] ?? state}</p>
            {message && <p className="muted small">{message}</p>}
          </div>
        )}
      </div>

      {!finished && (
        <nav className="controls" aria-label="端末の操作">
          <button disabled={!live} onClick={() => send({ type: "button", name: "home" })}>
            ホーム
          </button>
          <button disabled={!live} onClick={() => send({ type: "button", name: "lock" })}>
            ロック
          </button>
          <button disabled={!live} onClick={() => keyboardRef.current?.focus()}>
            キーボード
          </button>
          <button
            disabled={!live}
            title="PC のクリップボードの文字を端末へ送る"
            onClick={async () => {
              try {
                const text = await navigator.clipboard.readText();
                if (text) sendText(send, text);
              } catch {
                // 読む許可が無いときは、キーボード欄に Cmd+V / Ctrl+V で貼ってもらう
                keyboardRef.current?.focus();
              }
            }}
          >
            貼り付け
          </button>
          <span className={`dot ${state}`} title={label[state] ?? state} />
        </nav>
      )}
      <KeyboardCatcher ref={keyboardRef} send={send} />
    </div>
  );
}
