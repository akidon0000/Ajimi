import { useCallback, useEffect, useRef, useState } from "react";
import type { InputEvent, ServerEvent, SessionState } from "@wis/protocol";

export type Connection = {
  state: SessionState | "CONNECTING" | "RECONNECTING";
  message: string;
  screen: { width: number; height: number } | null;
  send: (event: InputEvent) => void;
};

/**
 * セッションの WebSocket。画面（JPEG）は onFrame へ、状態は戻り値で返す。
 * 切れたら少しずつ間隔を空けてつなぎ直す。終了・失敗したセッションにはつなぎ直さない。
 */
export function useSimulatorSocket(sessionId: string, onFrame: (jpeg: Blob) => void): Connection {
  const [state, setState] = useState<Connection["state"]>("CONNECTING");
  const [message, setMessage] = useState("");
  const [screen, setScreen] = useState<Connection["screen"]>(null);
  const socketRef = useRef<WebSocket | null>(null);
  const frameRef = useRef(onFrame);
  frameRef.current = onFrame;

  useEffect(() => {
    let closed = false;
    let attempt = 0;
    let timer: ReturnType<typeof setTimeout> | undefined;

    const open = () => {
      const scheme = window.location.protocol === "https:" ? "wss" : "ws";
      const socket = new WebSocket(`${scheme}://${window.location.host}/ws/${sessionId}`);
      socket.binaryType = "blob";
      socketRef.current = socket;
      socket.onopen = () => {
        attempt = 0;
      };
      socket.onmessage = (event) => {
        if (typeof event.data !== "string") {
          frameRef.current(event.data as Blob);
          return;
        }
        const data = JSON.parse(event.data) as ServerEvent;
        if (data.type === "session") {
          setState(data.state);
          setMessage(data.message ?? "");
          if (data.state === "TERMINATED" || data.state === "FAILED") closed = true;
        } else if (data.type === "screen") {
          setScreen({ width: data.width, height: data.height });
        } else if (data.type === "error") {
          setMessage(data.message);
        }
      };
      socket.onclose = () => {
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
  }, [sessionId]);

  const send = useCallback((event: InputEvent) => {
    const socket = socketRef.current;
    if (socket?.readyState === WebSocket.OPEN) socket.send(JSON.stringify(event));
  }, []);

  return { state, message, screen, send };
}
