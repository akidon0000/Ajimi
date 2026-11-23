import {
  H264RtpPacketizer,
  PeerConnection,
  RtcpNackResponder,
  RtcpSrReporter,
  RtpPacketizationConfig,
  Video,
  type IceServer,
  type Track,
} from "node-datachannel";
import type { ClientSignal, RtcIceServer, ServerEvent } from "@wis/protocol";

/** H.264 の 1 フレーム（Annex-B）。timestampMs は撮影した時刻。 */
export type VideoFrame = { data: Buffer; keyframe: boolean; timestampMs: number };

export type PeerEvents = {
  /** ブラウザへ送る取り決め（offer、candidate） */
  onSignal(event: ServerEvent): void;
  /** 映像のトラックが開いた。ここでキーフレームを要求する */
  onOpen(): void;
  onState(state: "connected" | "failed" | "closed"): void;
};

/** 閲覧者 1 人分の WebRTC。テストでは偽物に差し替える。 */
export interface ViewerPeerLike {
  start(): void;
  handleSignal(signal: ClientSignal): void;
  sendFrame(frame: VideoFrame): void;
  isConnected(): boolean;
  close(): void;
}

export type PeerFactory = (events: PeerEvents, iceServers: RtcIceServer[], options?: { bindAddress?: string }) => ViewerPeerLike;

const payloadType = 96;
const clockRate = 90_000;
const ssrc = 42;

/** ブラウザに渡す RtcIceServer を、node-datachannel の形に直す（"turn:host:port?transport=udp" など）。 */
export function toNativeIceServers(servers: RtcIceServer[]): (string | IceServer)[] {
  const result: (string | IceServer)[] = [];
  for (const server of servers) {
    for (const url of server.urls) {
      const match = url.match(/^(stun|turn|turns):([^:?]+)(?::(\d+))?(?:\?transport=(udp|tcp))?$/);
      if (!match) continue;
      const [, scheme, hostname, port, transport] = match;
      if (scheme === "stun") {
        result.push(`stun:${hostname}:${port ?? 3478}`);
      } else if (server.username && server.credential) {
        const relayType = scheme === "turns" ? "TurnTls" : transport === "tcp" ? "TurnTcp" : "TurnUdp";
        result.push({ hostname: hostname!, port: Number(port ?? (scheme === "turns" ? 5349 : 3478)), username: server.username, password: server.credential, relayType });
      }
    }
  }
  return result;
}

export const createViewerPeer: PeerFactory = (events, iceServers, options = {}) => {
  const pc = new PeerConnection("viewer", { iceServers: toNativeIceServers(iceServers), bindAddress: options.bindAddress });
  const video = new Video("video", "SendOnly");
  video.addH264Codec(payloadType);
  video.addSSRC(ssrc, "video-send");
  const track: Track = pc.addTrack(video);
  const rtp = new RtpPacketizationConfig(ssrc, "video-send", payloadType, clockRate);
  const packetizer = new H264RtpPacketizer("StartSequence", rtp);
  packetizer.addToChain(new RtcpSrReporter(rtp));
  packetizer.addToChain(new RtcpNackResponder());
  track.setMediaHandler(packetizer);

  let closed = false;
  let connected = false;
  /** 入ってきた直後は、キーフレームから始める（途中の差分だけでは復号できない） */
  let waitingForKeyframe = true;

  pc.onLocalDescription((sdp, type) => {
    if (type === "offer") events.onSignal({ type: "offer", sdp, iceServers });
  });
  pc.onLocalCandidate((candidate, mid) => events.onSignal({ type: "candidate", candidate, mid }));
  pc.onStateChange((state) => {
    if (closed) return;
    if (state === "connected") {
      connected = true;
      events.onState("connected");
    } else if (state === "failed" || state === "disconnected" || state === "closed") {
      connected = false;
      events.onState(state === "closed" ? "closed" : "failed");
    }
  });
  track.onOpen(() => {
    if (!closed) events.onOpen();
  });

  return {
    start() {
      pc.setLocalDescription();
    },
    handleSignal(signal) {
      if (closed) return;
      if (signal.type === "answer") pc.setRemoteDescription(signal.sdp, "answer");
      else if (signal.type === "candidate") pc.addRemoteCandidate(signal.candidate, signal.mid);
    },
    sendFrame(frame) {
      if (closed || !connected || !track.isOpen()) return;
      if (waitingForKeyframe) {
        if (!frame.keyframe) return;
        waitingForKeyframe = false;
      }
      // RTP の時刻は 90kHz。撮影した時刻から作る（32 ビットで一周する）
      rtp.timestamp = Math.floor(frame.timestampMs * (clockRate / 1000)) % 2 ** 32;
      track.sendMessageBinary(frame.data);
    },
    isConnected() {
      return connected && !closed;
    },
    close() {
      if (closed) return;
      closed = true;
      connected = false;
      try {
        track.close();
        pc.close();
      } catch {
        // すでに閉じている
      }
    },
  };
};
