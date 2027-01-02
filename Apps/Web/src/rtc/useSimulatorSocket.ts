import { useCallback, useEffect, useRef, useState } from "react";
import type { ClientSignal, InputEvent, ServerEvent, SessionState } from "@wis/protocol";
import { useWebRtcVideo } from "./useWebRtcVideo";

export type Connection = {
  state: SessionState | "CONNECTING" | "RECONNECTING";
  message: string;
  screen: { width: number; height: number } | null;
  send: (event: InputEvent) => void;
  /** 今月の利用時間の残り（秒）。少なくなるまでは null */
  remaining: number | null;
  /** WebRTC の映像。null の間は JPEG（Canvas）を見せる */
  video: MediaStream | null;
};

/**
 * セッションの WebSocket。画面（JPEG）は onFrame へ、状態は戻り値で返す。
 * 切れたら少しずつ間隔を空けてつなぎ直す。終了・失敗したセッションにはつなぎ直さない。
 */
export function useSimulatorSocket(sessionId: string, onFrame: (jpeg: Blob) => void, watch = false): Connection {
  const [state, setState] = useState<Connection["state"]>("CONNECTING");
  const [message, setMessage] = useState("");
  const [screen, setScreen] = useState<Connection["screen"]>(null);
  const [remaining, setRemaining] = useState<number | null>(null);
  const socketRef = useRef<WebSocket | null>(null);
  const frameRef = useRef(onFrame);
  frameRef.current = onFrame;
  const rawSend = useCallback((signal: ClientSignal) => {
    const socket = socketRef.current;
    if (socket?.readyState === WebSocket.OPEN) socket.send(JSON.stringify(signal));
  }, []);
  const rtc = useWebRtcVideo(rawSend);
  const rtcRef = useRef(rtc);
  rtcRef.current = rtc;

  useEffect(() => {
    let closed = false;
    let attempt = 0;
    let timer: ReturnType<typeof setTimeout> | undefined;

    const open = () => {
      const scheme = window.location.protocol === "https:" ? "wss" : "ws";
      const socket = new WebSocket(`${scheme}://${window.location.host}/ws/${sessionId}${watch ? "?watch=1" : ""}`);
      socket.binaryType = "blob";
      socketRef.current = socket;
      socket.onopen = () => {
        attempt = 0;
        // 見るだけのときは WebRTC を使わず、JPEG だけ受ける
        if (!watch) rtcRef.current.start();
      };
      socket.onmessage = (event) => {
        if (typeof event.data !== "string") {
          frameRef.current(event.data as Blob);
          return;
        }
        const data = JSON.parse(event.data) as ServerEvent;
        if (data.type === "offer" || data.type === "candidate" || data.type === "rtc") {
          void rtcRef.current.handle(data);
          return;
        }
        if (data.type === "session") {
          setState(data.state);
          setMessage(data.message ?? "");
          if (data.state === "TERMINATED" || data.state === "FAILED") closed = true;
        } else if (data.type === "screen") {
          setScreen({ width: data.width, height: data.height });
        } else if (data.type === "remaining") {
          setRemaining(data.seconds);
        } else if (data.type === "error") {
          setMessage(data.message);
        }
      };
      socket.onclose = () => {
        rtcRef.current.stop(false);
        if (closed) return;
        setState("RECONNECTING");
        attempt += 1;
        timer = setTimeout(open, Math.min(500 * 2 ** attempt, 8000));
      };
    };
    open();
    return () => {
      closed = true;
      clearTimeout(timer);
      socketRef.current?.close();
    };
  }, [sessionId, watch]);

  const send = useCallback((event: InputEvent) => {
    if (watch) return;
    const socket = socketRef.current;
    if (socket?.readyState === WebSocket.OPEN) socket.send(JSON.stringify(event));
  }, [watch]);

  return { state, message, screen, remaining, send, video: rtc.stream };
}
