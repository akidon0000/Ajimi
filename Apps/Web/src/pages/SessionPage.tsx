import { useCallback, useRef } from "react";
import { KeyboardCatcher } from "../components/KeyboardCatcher";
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
  const sinkRef = useRef<(jpeg: Blob) => void>(() => {});
  const registerFrameSink = useCallback((sink: (jpeg: Blob) => void) => {
    sinkRef.current = sink;
  }, []);
  const { state, message, screen, send } = useSimulatorSocket(sessionId, (jpeg) => sinkRef.current(jpeg));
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
          <span className={`dot ${state}`} title={label[state] ?? state} />
        </nav>
      )}
      <KeyboardCatcher ref={keyboardRef} send={send} />
    </div>
  );
}
