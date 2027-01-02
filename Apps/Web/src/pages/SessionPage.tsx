import { useCallback, useEffect, useRef, useState, useSyncExternalStore, type ReactNode } from "react";
import { latencyMeter } from "../rtc/latencyMeter";
import { DeviceButtonBar } from "../components/DeviceButtonBar";
import { KeyboardCatcher, sendText } from "../components/KeyboardCatcher";
import { ScreenCanvas } from "../components/ScreenCanvas";
import { useSimulatorSocket } from "../rtc/useSimulatorSocket";

const label: Record<string, string> = {
  CONNECTING: "接続中",
  RECONNECTING: "再接続中",
  CREATED: "端末を準備中",
  STARTING: "Simulator を準備中",
  READY: "接続準備完了",
  CONNECTED: "接続中",
  DISCONNECTED: "切断",
  TERMINATED: "セッション終了",
  FAILED: "開始に失敗",
};

/** ?stats=1 のときだけ出す。タップから表示までの遅延と fps（Docs/server/Architecture.md の「遅延を測る」） */
function StatsOverlay() {
  const stats = useSyncExternalStore(latencyMeter.subscribe, () => JSON.stringify(latencyMeter.snapshot()));
  const s = JSON.parse(stats) as ReturnType<typeof latencyMeter.snapshot>;
  return (
    <div className="stats" aria-live="off">
      <div>
        タップ→表示 {s.lastMs === null ? "–" : `${Math.round(s.lastMs)} ms`}（中央値 {s.medianMs === null ? "–" : `${Math.round(s.medianMs)} ms`}、{s.count} 回）
      </div>
      <div>表示 {s.fps} fps</div>
    </div>
  );
}

export function SessionPage({ sessionId, header }: { sessionId: string; header?: ReactNode }) {
  const sinkRef = useRef<((jpeg: Blob) => void) | null>(null);
  // canvas ができる前に届いたフレーム（つないだ直後に再送される最後の 1 枚）を、sink の登録まで持っておく。
  // 画面が止まっていると次のフレームが来ないので、捨てると黒いままになる。
  const lastFrameRef = useRef<Blob | null>(null);
  const registerFrameSink = useCallback((sink: (jpeg: Blob) => void) => {
    sinkRef.current = sink;
    if (lastFrameRef.current) sink(lastFrameRef.current);
  }, []);
  // ?watch=1 は見るだけ。入力もキーボードも出さない（ADR 0022）
  const watch = new URLSearchParams(window.location.search).get("watch") === "1";
  const { state, message, screen, remaining, send, video } = useSimulatorSocket(
    sessionId,
    (jpeg) => {
      lastFrameRef.current = jpeg;
      sinkRef.current?.(jpeg);
    },
    watch,
  );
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
      {header}
      {new URLSearchParams(window.location.search).has("stats") && <StatsOverlay />}
      <div className="device">
        {screen && !finished ? (
          <div className="screen-box">
            <ScreenCanvas
              width={screen.width}
              height={screen.height}
              registerFrameSink={registerFrameSink}
              send={send}
              onMouseDown={() => keyboardRef.current?.focus({ preventScroll: true })}
            />
            {video && <LiveVideo stream={video} />}
          </div>
        ) : (
          <div className="placeholder">
            {/* 「〜中」の状態は回る印を出す */}
            {!["READY", "DISCONNECTED", "TERMINATED", "FAILED"].includes(state) && <div className="spinner" aria-hidden="true" />}
            {/* 終わったときだけ、サーバーの理由（例: 無操作状態のためセッション終了）をタイトルにする。サブタイトルは出さない */}
            <p>{state === "TERMINATED" && message ? message : (label[state] ?? state)}</p>
          </div>
        )}
      </div>

      {!watch && !finished && remaining !== null && <p className="muted small">今月の利用時間は、あと {Math.ceil(remaining / 60)} 分です</p>}
      {watch && !finished && <div className="controls"><span className="muted">見るだけ</span><span className={`dot ${state}`} title={label[state] ?? state} /></div>}
      {!watch && !finished && (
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
      {!watch && <KeyboardCatcher ref={keyboardRef} send={send} />}
    </div>
  );
}

/** WebRTC の映像。入力は下の Canvas が受けるので、ここは見せるだけ（pointer-events: none）。 */
function LiveVideo({ stream }: { stream: MediaStream }) {
  const ref = useRef<HTMLVideoElement>(null);
  useEffect(() => {
    const element = ref.current;
    if (!element) return;
    element.srcObject = stream;
    void element.play().catch(() => {});
    // フレームごとに計測する（対応しているブラウザだけ）
    const withCallback = element as HTMLVideoElement & { requestVideoFrameCallback?: (cb: () => void) => number };
    let cancelled = false;
    const loop = () => {
      if (cancelled) return;
      latencyMeter.markFrame();
      withCallback.requestVideoFrameCallback?.(loop);
    };
    withCallback.requestVideoFrameCallback?.(loop);
    return () => {
      cancelled = true;
    };
  }, [stream]);
  return <video ref={ref} className="live" muted playsInline autoPlay />;
}
