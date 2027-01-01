import type { AgentEvent, ClientSignal, HostInfo, InputEvent, RtcIceServer, ServerEvent } from "@wis/protocol";

/** 端末の機種。全部の Mac でこの機種にそろえる（ADR 0011）。DEVICE_TYPE で変えられる。 */
export const defaultDeviceType = "iPhone 17 Pro";

export type LeaseHandlers = {
  onEvent(event: AgentEvent): void;
  onJpeg(jpeg: Buffer): void;
  /** 端末を使えなくなった（sim-agent が落ちた、Mac との接続が切れた） */
  onLost(message: string): void;
};

export type PeerHandlers = {
  onSignal(event: ServerEvent): void;
  onState(state: "connected" | "failed"): void;
};

/** 閲覧者 1 人への WebRTC の映像。送るのは、端末のある Mac */
export interface LeasePeer {
  handleSignal(signal: ClientSignal): void;
  /** 映像が流れている */
  isConnected(): boolean;
  close(): void;
}

/** 借りた端末 1 台。同じ Mac の端末でも、別の Mac の端末でも、セッションは同じように使う */
export interface Lease {
  /** 管理者に見せる名前（例: mac-mini #1） */
  readonly label: string;
  handlers: LeaseHandlers;
  start(app: { appPath?: string; bundleId?: string }): void;
  input(event: InputEvent): void;
  /** JPEG を受け取るか。false から true にすると、最新の 1 枚がすぐ届く */
  setJpeg(enabled: boolean): void;
  openPeer(handlers: PeerHandlers, iceServers: RtcIceServer[]): LeasePeer;
  /** 返す。端末は消去される。このあと handlers は呼ばれない */
  release(): void;
}

/** 端末を載せる Mac */
export interface DeviceHost {
  readonly id: string;
  /** 状態が変わったときに呼ぶ */
  onChange: () => void;
  paused: boolean;
  info(): HostInfo;
  acquire(): Lease | undefined;
  /** 故障した端末をやり直す。故障していなければ false */
  retry(slot: number): boolean;
  shutdown(): void;
}

export const noHandlers = (): LeaseHandlers => ({ onEvent() {}, onJpeg() {}, onLost() {} });
