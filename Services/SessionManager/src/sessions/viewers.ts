import type WebSocket from "ws";
import type { ClientSignal, InputEvent, RtcIceServer, ServerEvent } from "@wis/protocol";
import { messageOf } from "../shared/errors.ts";
import type { IceServersProvider } from "./ice.ts";
import { LatestFrameSender } from "../shared/latestFrame.ts";
import type { Lease, LeasePeer } from "../hosts/lease.ts";
import { parseViewerMessage } from "./viewerMessages.ts";

type Viewer = {
  /** 見るだけの人（ADR 0022） */
  watch: boolean;
  /** JPEG の送信 */
  frames?: LatestFrameSender;
  /** WebRTC の接続（ADR 0020） */
  peer?: LeasePeer;
};

export type ViewersHandlers = {
  /** 操作する人からの入力 */
  onInput(event: InputEvent): void;
  /** 操作する人が抜けた（見るだけの人では呼ばない） */
  onLeave(): void;
};

export const sendEvent = (socket: WebSocket, event: ServerEvent) => socket.send(JSON.stringify(event));

/**
 * 1 つのセッションを見ている人たち。画面を JPEG か WebRTC で届け、入力を受け取る。
 * セッションの状態や終わらせる時刻は知らない（それは SessionManager が持つ）。
 */
export class Viewers {
  private readonly viewers = new Map<WebSocket, Viewer>();
  private readonly lease: Lease;
  private readonly iceServers: IceServersProvider;
  private readonly handlers: ViewersHandlers;
  private jpeg = false;
  private screen?: { width: number; height: number };
  private lastFrame?: Buffer;
  private closed = false;

  constructor(lease: Lease, iceServers: IceServersProvider, handlers: ViewersHandlers) {
    this.lease = lease;
    this.iceServers = iceServers;
    this.handlers = handlers;
  }

  get size(): number {
    return this.viewers.size;
  }

  /** つないで操作する人の数（見るだけの人を除く） */
  get participants(): number {
    return [...this.viewers.values()].filter((viewer) => !viewer.watch).length;
  }

  /** 最新の画面を持っているか */
  get hasFrame(): boolean {
    return this.lastFrame !== undefined;
  }

  /** JPEG を受け取っている最中か。WebRTC の映像が全員に流れている間は止める */
  get receivesJpeg(): boolean {
    return this.jpeg;
  }

  /**
   * 見る人を加える。watch の人には画面と状態だけを届け、入力は捨てる（ADR 0022）。
   * WebRTC も使わせない（キーフレームの要求などで、操作している人に影響しないため）。
   */
  add(socket: WebSocket, watch: boolean): void {
    this.viewers.set(socket, { watch });
    if (this.screen) sendEvent(socket, { type: "screen", ...this.screen });
    this.showLatest(socket);
    socket.on("message", (data, isBinary) => {
      if (!watch && !isBinary) this.onMessage(socket, data.toString());
    });
    socket.on("close", () => {
      this.stopPeer(socket);
      this.stopJpeg(socket);
      this.viewers.delete(socket);
      this.updateJpeg();
      if (!watch) this.handlers.onLeave();
    });
  }

  broadcast(event: ServerEvent): void {
    for (const socket of this.viewers.keys()) sendEvent(socket, event);
  }

  setScreen(screen: { width: number; height: number }): void {
    this.screen = screen;
    this.broadcast({ type: "screen", ...screen });
  }

  pushFrame(jpeg: Buffer): void {
    if (this.closed) return;
    this.lastFrame = jpeg;
    for (const [socket, viewer] of this.viewers) {
      // WebRTC で映像が流れている人には、JPEG を送らない
      if (!viewer.peer?.isConnected()) this.sendJpeg(socket, jpeg);
    }
  }

  /** 全員の接続を切る */
  close(reason: string): void {
    this.closed = true;
    for (const socket of this.viewers.keys()) {
      this.stopPeer(socket);
      this.stopJpeg(socket);
    }
    for (const socket of this.viewers.keys()) socket.close(1000, reason);
    this.viewers.clear();
    this.lastFrame = undefined;
  }

  private onMessage(socket: WebSocket, text: string): void {
    const message = parseViewerMessage(text);
    if (message?.kind === "input") this.handlers.onInput(message.event);
    if (message?.kind === "signal") {
      this.onSignal(socket, message.signal).catch((error: unknown) => {
        console.warn(`[webrtc] シグナルの処理に失敗した: ${messageOf(error)}`);
      });
    }
  }

  // MARK: JPEG

  private sendJpeg(socket: WebSocket, jpeg: Buffer): void {
    const viewer = this.viewers.get(socket);
    if (!viewer) return;
    viewer.frames ??= new LatestFrameSender({ buffered: () => socket.bufferedAmount, send: (frame) => socket.send(frame, { binary: true }) });
    viewer.frames.push(jpeg);
  }

  private stopJpeg(socket: WebSocket): void {
    const viewer = this.viewers.get(socket);
    viewer?.frames?.cancel();
    if (viewer) viewer.frames = undefined;
  }

  /** JPEG で見る人へ、最新の画面を送る（止まった画面で、古い画面や黒い画面が残らないように） */
  private showLatest(socket: WebSocket): void {
    if (!this.viewers.has(socket)) return;
    // 止めていたときは、再開すると最新の 1 枚が届く
    if (!this.jpeg) this.updateJpeg();
    else if (this.lastFrame) this.sendJpeg(socket, this.lastFrame);
  }

  /** WebRTC の映像が流れていない人がいる間だけ、JPEG を受け取る */
  private updateJpeg(): void {
    if (this.closed) return;
    this.jpeg = [...this.viewers.values()].some((viewer) => !viewer.peer?.isConnected());
    this.lease.setJpeg(this.jpeg);
  }

  // MARK: WebRTC

  private async onSignal(socket: WebSocket, signal: ClientSignal): Promise<void> {
    if (this.closed) return;
    if (signal.type === "rtcStart") return this.startPeer(socket);
    if (signal.type === "rtcStop") {
      this.stopPeer(socket);
      this.showLatest(socket);
    } else {
      this.viewers.get(socket)?.peer?.handleSignal(signal);
    }
  }

  private async startPeer(socket: WebSocket): Promise<void> {
    this.stopPeer(socket);
    let servers: RtcIceServer[];
    try {
      servers = await this.iceServers();
    } catch (error) {
      console.warn(`[webrtc] ICE サーバーを取れなかった: ${messageOf(error)}`);
      sendEvent(socket, { type: "rtc", state: "failed" });
      return;
    }
    const viewer = this.viewers.get(socket);
    if (this.closed || !viewer) return;
    viewer.peer = this.lease.openPeer(
      {
        onSignal: (event) => sendEvent(socket, event),
        onState: (state) => {
          if (state === "failed") viewer.peer = undefined;
          sendEvent(socket, { type: "rtc", state });
          if (state === "failed") this.showLatest(socket);
          else {
            this.stopJpeg(socket);
            this.updateJpeg();
          }
        },
      },
      servers,
    );
  }

  private stopPeer(socket: WebSocket): void {
    const viewer = this.viewers.get(socket);
    const peer = viewer?.peer;
    if (!viewer || !peer) return;
    viewer.peer = undefined;
    peer.close();
  }
}
