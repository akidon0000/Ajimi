import { useCallback, useEffect, useRef, useState } from "react";
import type { ClientSignal, RtcIceServer, ServerEvent } from "@wis/protocol";

/** つながらないとき、JPEG のままで使い続けるまでの時間（ミリ秒） */
const connectTimeoutMs = 10_000;

/**
 * WebRTC の映像を受ける。Session Manager から offer が来たら answer を返す。
 * 10 秒以内に映像が流れない、または途中で失敗したら、何も出さず JPEG のままにする（ADR 0020）。
 */
export function useWebRtcVideo(sendSignal: (signal: ClientSignal) => void) {
  const [stream, setStream] = useState<MediaStream | null>(null);
  /** 映像のフレームが流れ始めた（サーバーが `rtc connected` を知らせた）。それまでは JPEG を見せる */
  const [live, setLive] = useState(false);
  const pcRef = useRef<RTCPeerConnection | null>(null);
  const timerRef = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const sendRef = useRef(sendSignal);
  sendRef.current = sendSignal;

  const stop = useCallback((tellServer: boolean) => {
    clearTimeout(timerRef.current);
    pcRef.current?.close();
    pcRef.current = null;
    setStream(null);
    setLive(false);
    if (tellServer) sendRef.current({ type: "rtcStop" });
  }, []);

  /** WebSocket がつながったときに呼ぶ。WebRTC が使えないブラウザでは何もしない（JPEG のまま）。 */
  const start = useCallback(() => {
    if (typeof RTCPeerConnection === "undefined") return;
    // ?rtc=0 で WebRTC を使わず JPEG のままにする（遅延の比較と切り分け用）
    if (new URLSearchParams(window.location.search).get("rtc") === "0") return;
    stop(false);
    sendRef.current({ type: "rtcStart" });
    timerRef.current = setTimeout(() => stop(true), connectTimeoutMs);
  }, [stop]);

  /** WebSocket のメッセージのうち WebRTC のものを処理する。処理したら true。 */
  const handle = useCallback(
    async (event: ServerEvent): Promise<boolean> => {
      if (event.type === "offer") {
        const pc = new RTCPeerConnection({ iceServers: event.iceServers as RtcIceServer[] });
        pcRef.current = pc;
        pc.onicecandidate = (e) => {
          if (e.candidate) sendRef.current({ type: "candidate", candidate: e.candidate.candidate, mid: e.candidate.sdpMid ?? "0" });
        };
        pc.ontrack = (e) => {
          // 再生の遅れを最小にする（対応しているブラウザだけ。Chrome は jitterBufferTarget）
          const receiver = e.receiver as RTCRtpReceiver & { jitterBufferTarget?: number | null; playoutDelayHint?: number };
          try {
            receiver.jitterBufferTarget = 0;
            receiver.playoutDelayHint = 0;
          } catch {
            // 未対応のブラウザは、そのまま
          }
          setStream(e.streams[0] ?? new MediaStream([e.track]));
        };
        pc.onconnectionstatechange = () => {
          if (pc.connectionState === "failed" || pc.connectionState === "disconnected") stop(true);
        };
        await pc.setRemoteDescription({ type: "offer", sdp: event.sdp });
        const answer = await pc.createAnswer();
        await pc.setLocalDescription(answer);
        sendRef.current({ type: "answer", sdp: answer.sdp ?? "" });
        return true;
      }
      if (event.type === "candidate") {
        await pcRef.current?.addIceCandidate({ candidate: event.candidate, sdpMid: event.mid });
        return true;
      }
      if (event.type === "rtc") {
        // connected: 最初の映像のフレームをサーバーが送った。タイマーは止め、映像を見せる。failed: JPEG に戻る
        clearTimeout(timerRef.current);
        if (event.state === "connected") setLive(true);
        else stop(false);
        return true;
      }
      return false;
    },
    [stop],
  );

  useEffect(() => () => stop(false), [stop]);

  return { stream: live ? stream : null, start, handle, stop };
}
