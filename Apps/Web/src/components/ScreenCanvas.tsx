import { useEffect, useRef } from "react";
import type { InputEvent } from "@wis/protocol";
import { latencyMeter } from "../rtc/latencyMeter";

type Props = {
  width: number;
  height: number;
  /** 最新の JPEG を渡すための登録口。古いフレームは捨てて、描画は常に最新だけ。 */
  registerFrameSink: (sink: (jpeg: Blob) => void) => void;
  send: (event: InputEvent) => void;
  onMouseDown: () => void;
};

/** Simulator の画面。ポインターの操作を 0〜1 の正規化座標に直して送る。 */
export function ScreenCanvas({ width, height, registerFrameSink, send, onMouseDown }: Props) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const pendingRef = useRef<Blob | null>(null);
  const decodingRef = useRef(false);
  const activeRef = useRef<{ id: number; x: number; y: number } | null>(null);
  const moveRef = useRef<{ x: number; y: number } | null>(null);

  useEffect(() => {
    registerFrameSink((jpeg) => {
      pendingRef.current = jpeg;
      void drain();
    });

    async function drain() {
      if (decodingRef.current) return;
      decodingRef.current = true;
      try {
        while (pendingRef.current) {
          const blob = pendingRef.current;
          pendingRef.current = null;
          const bitmap = await createImageBitmap(blob);
          const canvas = canvasRef.current;
          if (canvas) {
            if (canvas.width !== bitmap.width || canvas.height !== bitmap.height) {
              canvas.width = bitmap.width;
              canvas.height = bitmap.height;
            }
            canvas.getContext("2d")?.drawImage(bitmap, 0, 0);
            latencyMeter.markFrame();
          }
          bitmap.close();
        }
      } finally {
        decodingRef.current = false;
      }
    }
  }, [registerFrameSink]);

  // touchMove は描画のタイミングにそろえて、最新の位置だけを送る
  useEffect(() => {
    let raf = 0;
    const tick = () => {
      const move = moveRef.current;
      if (move) {
        moveRef.current = null;
        send({ type: "touch", action: "touchMove", x: move.x, y: move.y, timestamp: Date.now() });
      }
      raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [send]);

  function normalized(event: React.PointerEvent<HTMLCanvasElement>) {
    const rect = event.currentTarget.getBoundingClientRect();
    return {
      x: Math.min(Math.max((event.clientX - rect.left) / rect.width, 0), 1),
      y: Math.min(Math.max((event.clientY - rect.top) / rect.height, 0), 1),
    };
  }

  return (
    <canvas
      ref={canvasRef}
      className="screen"
      width={width}
      height={height}
      style={{ aspectRatio: `${width} / ${height}` }}
      onPointerDown={(event) => {
        if (activeRef.current) return;
        event.currentTarget.setPointerCapture(event.pointerId);
        const p = normalized(event);
        activeRef.current = { id: event.pointerId, ...p };
        if (event.pointerType === "mouse") onMouseDown();
        latencyMeter.markTap();
        send({ type: "touch", action: "touchStart", ...p, timestamp: Date.now() });
      }}
      onPointerMove={(event) => {
        if (activeRef.current?.id !== event.pointerId) return;
        moveRef.current = normalized(event);
      }}
      onPointerUp={(event) => {
        if (activeRef.current?.id !== event.pointerId) return;
        const p = normalized(event);
        activeRef.current = null;
        moveRef.current = null;
        send({ type: "touch", action: "touchEnd", ...p, timestamp: Date.now() });
      }}
      onPointerCancel={(event) => {
        if (activeRef.current?.id !== event.pointerId) return;
        const last = activeRef.current;
        activeRef.current = null;
        moveRef.current = null;
        send({ type: "touch", action: "touchEnd", x: last.x, y: last.y });
      }}
      onContextMenu={(event) => event.preventDefault()}
    />
  );
}
