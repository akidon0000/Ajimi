import type { ClientSignal, HostInfo, InputEvent, MachineStatus, RtcIceServer } from "@wis/protocol";
import { messageOf } from "../shared/errors.ts";
import type { AgentClient } from "./agent.ts";
import { defaultDeviceType, noHandlers, type DeviceHost, type Lease, type LeasePeer, type PeerHandlers } from "./lease.ts";
import { claimDevices } from "./deviceLocks.ts";
import { createViewerPeer, type PeerFactory, type ViewerPeerLike } from "./peer.ts";
import { SlotPool } from "./slots.ts";

/** 端末のスロットの名前。シミュレーターの一覧で、これ用の端末だと分かるようにする（例: WebIOSSim iPhone 17 Pro #1）。 */
export const slotDeviceName = (slot: number, deviceType: string) => `WebIOSSim ${deviceType} #${slot + 1}`;

const machineIntervalMs = 5_000;

export type LocalHostOptions = {
  id?: string;
  name?: string;
  size: number;
  createAgent: (slot: number) => AgentClient;
  deviceType?: string;
  /** 端末の名前の番号をずらす。同じ Mac で別のインスタンスを動かすとき、端末が衝突しないようにする */
  deviceSlotOffset?: number;
  /** 準備のときに入れるアプリ。watch は、変わるたびに呼ぶ。戻り値を呼ぶとやめる */
  app?: { path: () => string | undefined; watch?: (onChange: () => void) => () => void };
  /** 貸したときに起動するアプリ */
  bundleId?: string;
  createPeer?: PeerFactory;
  /** 1 回の準備を待つ上限 */
  prepareTimeoutMs?: number;
  /** 端末とポートを、この Mac でこのプロセスだけが使うようにする名前。省くと確かめない（テスト用） */
  exclusive?: (slot: number) => string;
  /** Mac の状態の読み取り。省くと、いつも空いていることにする（テスト用） */
  readMachine?: () => Promise<MachineStatus>;
};

/** このプロセスと同じ Mac の端末。sim-agent の起動、消去と準備、WebRTC の送信を受け持つ */
export class LocalHost implements DeviceHost {
  readonly id: string;
  onChange: () => void = () => {};
  paused = false;
  private readonly name: string;
  private readonly pool: SlotPool;
  private readonly options: LocalHostOptions;
  private readonly deviceType: string;
  private machine: MachineStatus = { cores: 1, memoryGB: 1, cpu: 0, memoryFree: 1 };
  private readonly unlock?: () => void;
  private readonly machineTimer?: NodeJS.Timeout;
  private readonly unwatchApp?: () => void;

  constructor(options: LocalHostOptions) {
    this.options = options;
    this.id = options.id ?? "local";
    this.name = options.name ?? this.id;
    this.deviceType = options.deviceType ?? defaultDeviceType;
    const slots = Array.from({ length: options.size }, (_, slot) => slot);
    const deviceName = (slot: number) => slotDeviceName(slot + (options.deviceSlotOffset ?? 0), this.deviceType);
    if (options.exclusive) this.unlock = claimDevices(slots.flatMap((slot) => [deviceName(slot), options.exclusive!(slot)]));
    this.pool = new SlotPool({
      size: options.size,
      createAgent: options.createAgent,
      deviceName,
      deviceType: this.deviceType,
      appPath: options.app?.path,
      prepareTimeoutMs: options.prepareTimeoutMs,
      onChange: () => this.onChange(),
    });
    this.unwatchApp = options.app?.watch?.(() => this.pool.appChanged());
    if (options.readMachine) {
      void this.refreshMachine();
      this.machineTimer = setInterval(() => void this.refreshMachine(), machineIntervalMs);
      this.machineTimer.unref();
    }
  }

  /** 端末の準備を始める */
  start(): this {
    this.pool.start();
    return this;
  }

  info(): HostInfo {
    return { id: this.id, name: this.name, local: true, connected: true, paused: this.paused, slots: this.pool.list(), machine: this.machine };
  }

  acquire(slot?: number): Lease | undefined {
    const borrowed = this.pool.acquire(slot);
    if (!borrowed) return undefined;
    return new LocalLease({
      agent: borrowed.agent,
      label: `${this.name} #${borrowed.slot + 1}`,
      deviceName: this.pool.list()[borrowed.slot]!.deviceName,
      deviceType: this.deviceType,
      appPath: borrowed.appPath,
      bundleId: this.options.bundleId,
      createPeer: this.options.createPeer ?? createViewerPeer,
      onRelease: () => this.pool.release(borrowed.slot),
    });
  }

  retry(slot: number): boolean {
    return this.pool.retry(slot);
  }

  shutdown(): void {
    clearInterval(this.machineTimer);
    this.unwatchApp?.();
    this.pool.shutdown();
    this.unlock?.();
  }

  private async refreshMachine(): Promise<void> {
    this.machine = await this.options.readMachine!();
    this.onChange();
  }
}

type LocalLeaseOptions = {
  agent: AgentClient;
  label: string;
  deviceName: string;
  deviceType: string;
  appPath?: string;
  bundleId?: string;
  createPeer: PeerFactory;
  onRelease: () => void;
};

class LocalLease implements Lease {
  readonly label: string;
  handlers = noHandlers();
  private readonly options: LocalLeaseOptions;
  private readonly peers = new Set<ViewerPeerLike>();
  private jpegEnabled = false;
  private lastJpeg?: Buffer;
  private released = false;

  constructor(options: LocalLeaseOptions) {
    this.options = options;
    this.label = options.label;
    options.agent.handlers = {
      onEvent: (event) => this.handlers.onEvent(event),
      onFrame: (frame) => {
        if (frame.kind === "h264") {
          for (const peer of this.peers) peer.sendFrame(frame);
          return;
        }
        this.lastJpeg = frame.jpeg;
        if (this.jpegEnabled) this.handlers.onJpeg(frame.jpeg);
      },
      onClose: () => this.handlers.onLost("Simulator Agent との接続が切れた"),
    };
  }

  start(app: { appPath?: string; bundleId?: string }): void {
    const { agent, deviceName, deviceType, appPath, bundleId } = this.options;
    // 別のアプリを指定されたら、いつもの bundleId は使わない（そのアプリの .app から読む）
    agent.send({ type: "start", deviceName, deviceType, appPath: app.appPath ?? appPath, bundleId: app.bundleId ?? (app.appPath ? undefined : bundleId) });
  }

  input(event: InputEvent): void {
    this.options.agent.send(event);
  }

  setJpeg(enabled: boolean): void {
    if (this.jpegEnabled === enabled) return;
    this.jpegEnabled = enabled;
    if (enabled && this.lastJpeg) this.handlers.onJpeg(this.lastJpeg);
  }

  openPeer(handlers: PeerHandlers, iceServers: RtcIceServer[]): LeasePeer {
    const { agent, createPeer } = this.options;
    const close = () => {
      if (!this.peers.delete(peer)) return;
      peer.close();
      this.updateVideo();
    };
    const fail = () => {
      close();
      handlers.onState("failed");
    };
    const peer = createPeer(
      {
        onSignal: (event) => handlers.onSignal(event),
        onOpen: () => agent.send({ type: "keyframe" }),
        onState: (state) => {
          if (state === "connected") handlers.onState("connected");
          else if (state === "failed") fail();
        },
      },
      iceServers,
    );
    this.peers.add(peer);
    this.updateVideo();
    peer.start();
    return {
      handleSignal: (signal: ClientSignal) => {
        if (!this.peers.has(peer)) return;
        try {
          peer.handleSignal(signal);
        } catch (error) {
          // peer が不正なシグナルで例外を投げても、プロセスを落とさず、この閲覧者だけ JPEG に戻す
          console.warn(`[webrtc] シグナルを処理できなかった: ${messageOf(error)}`);
          fail();
        }
      },
      isConnected: () => this.peers.has(peer) && peer.isConnected(),
      close,
    };
  }

  release(): void {
    if (this.released) return;
    this.released = true;
    this.handlers = noHandlers();
    for (const peer of this.peers) peer.close();
    this.peers.clear();
    this.options.onRelease();
  }

  /** peer が 1 つでもあれば Agent の H.264 を有効にし、無ければ止める。 */
  private updateVideo(): void {
    this.options.agent.send({ type: "video", enabled: this.peers.size > 0 });
  }
}
