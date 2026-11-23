import { useCallback, useEffect, useRef, useState } from "react";
import { DeviceButtonBar } from "../components/DeviceButtonBar";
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

  // 画面のキーボードが出たとき、見えている部分だけに収めて、端末をキーボードの上に出す。
  // キーボードが出ていないときは、通常のレイアウトのまま。
  const [visible, setVisible] = useState<{ top: number; height: number } | null>(null);
  useEffect(() => {
    const vv = window.visualViewport;
    if (!vv) return;
    const update = () => {
      const keyboardOpen = window.innerHeight - vv.height > 120;
      setVisible(keyboardOpen ? { top: vv.offsetTop, height: vv.height } : null);
    };
    update();
    vv.addEventListener("resize", update);
    vv.addEventListener("scroll", update);
    return () => {
      vv.removeEventListener("resize", update);
      vv.removeEventListener("scroll", update);
    };
  }, []);

  return (
    <div
      className="stage"
      style={visible ? { position: "fixed", left: 0, right: 0, top: visible.top, height: visible.height } : undefined}
    >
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
        <div className="controls">
          <DeviceButtonBar
            send={send}
            disabled={!live}
            onKeyboard={() => keyboardRef.current?.focus()}
            onPaste={async () => {
              try {
                const text = await navigator.clipboard.readText();
                if (text) sendText(send, text);
              } catch {
                // 読む許可が無いときは、キーボード欄に Cmd+V / Ctrl+V で貼ってもらう
                keyboardRef.current?.focus();
              }
            }}
          />
          <span className={`dot ${state}`} title={label[state] ?? state} />
        </div>
      )}
      <KeyboardCatcher ref={keyboardRef} send={send} />
    </div>
  );
}
