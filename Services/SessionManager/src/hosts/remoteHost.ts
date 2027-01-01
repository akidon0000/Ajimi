import { randomBytes } from "node:crypto";
import type WebSocket from "ws";
import type { ClientSignal, HostInfo, InputEvent, MachineStatus, RtcIceServer, SlotInfo } from "@wis/protocol";
import { messageOf } from "../shared/errors.ts";
import { closeCodes, decodeJpeg, isStatus, type HostCommand, type HostMessage } from "./hostProtocol.ts";
import { noHandlers, type DeviceHost, type Lease, type LeasePeer, type PeerHandlers } from "./lease.ts";

const newId = () => randomBytes(12).toString("base64url");

/** 受付から見た、別の Mac。命令を送り、報告を受けて、端末の状態の写しを持つ（ADR 0025） */
export class RemoteHost implements DeviceHost {
  readonly id: string;
  onChange: () => void = () => {};
  paused: boolean;
  private name: string;
  private readonly graceMs: number;
  private socket?: WebSocket;
  private lastSeen = 0;
  private slots: SlotInfo[] = [];
  private machine: MachineStatus = { cores: 0, memoryGB: 0, cpu: 0, memoryFree: 1 };
  private readonly leases = new Map<string, RemoteLease>();
  /** 送った命令の番号と、Mac が処理したと知らせてきた番号 */
  private seq = 0;
  private ack = 0;
  /** 端末ごとの、最後に送った命令の番号。Mac の報告がこれより古い間は、「空き」と言われても信じない */
  private readonly slotSeq = new Map<number, number>();
  private graceTimer?: NodeJS.Timeout;

  constructor(options: { id: string; name: string; paused: boolean; graceMs: number }) {
    this.id = options.id;
    this.name = options.name;
    this.paused = options.paused;
    this.graceMs = options.graceMs;
  }

  info(): HostInfo {
    const leased = new Set([...this.leases.values()].map((l) => l.slot));
    const slots = this.slots.map((s) => {
      if (leased.has(s.slot)) return { ...s, state: "IN_USE" as const };
      if ((this.slotSeq.get(s.slot) ?? 0) > this.ack) return { ...s, state: "RESETTING" as const };
      return s;
    });
    return { id: this.id, name: this.name, local: false, connected: this.socket !== undefined, paused: this.paused, slots, machine: this.machine };
  }

  /** Mac がつないできた。続いていた貸し出しを突き合わせる */
  attach(socket: WebSocket, hello: Extract<HostMessage, { type: "hello" }>): void {
    // 同じ Mac の古い接続は捨てる
    const old = this.socket;
    this.socket = undefined;
    old?.terminate();
    clearTimeout(this.graceTimer);
    this.socket = socket;
    this.name = hello.name;
    this.slots = hello.slots;
    this.machine = hello.machine;
    this.seq = 0;
    this.ack = 0;
    this.slotSeq.clear();
    this.lastSeen = Date.now();
    this.send({ type: "welcome" });

    const alive = new Map(hello.leases.map((l) => [l.lease, l.slot]));
    // 受付が知らない貸し出しは、終わったもの。返させて消去する
    for (const [id, slot] of alive) if (!this.leases.has(id)) this.sendRelease(id, slot);
    for (const [id, lease] of [...this.leases]) {
      if (alive.has(id)) lease.resync();
      else this.lose(id, "端末のある Mac が再起動した");
    }

    socket.on("message", (data, isBinary) => {
      if (this.socket !== socket) return;
      this.lastSeen = Date.now();
      try {
        if (isBinary) this.onJpeg(data as Buffer);
        else this.onMessage(JSON.parse(data.toString()) as HostMessage);
      } catch (error) {
        console.warn(`[host ${this.name}] 読めないメッセージなので切る: ${messageOf(error)}`);
        socket.terminate();
      }
    });
    socket.on("pong", () => (this.lastSeen = Date.now()));
    socket.on("close", () => {
      if (this.socket !== socket) return;
      this.socket = undefined;
      console.warn(`[host ${this.name}] 接続が切れた`);
      // 新しい割り当てはすぐ止める。使用中のセッションは、少しの間だけ戻るのを待つ
      this.graceTimer = setTimeout(() => this.loseAll("端末のある Mac との接続が切れた"), this.graceMs);
      this.graceTimer.unref();
      this.onChange();
    });
    console.log(`[host ${this.name}] つながった（端末 ${this.slots.length} 台）`);
    this.onChange();
  }

  /** 生きているかを確かめる。返事が staleMs 途切れたら切る */
  checkAlive(staleMs: number): void {
    if (!this.socket) return;
    if (Date.now() - this.lastSeen > staleMs) this.socket.terminate();
    else this.socket.ping();
  }

  acquire(): Lease | undefined {
    const slot = this.socket && this.info().slots.find((s) => s.state === "AVAILABLE")?.slot;
    if (slot === undefined) return undefined;
    const id = newId();
    const lease = new RemoteLease({
      id,
      slot,
      label: `${this.name} #${slot + 1}`,
      send: (command) => this.send(command),
      onRelease: () => {
        if (this.leases.delete(id)) this.sendRelease(id, slot);
      },
    });
    this.leases.set(id, lease);
    this.slotSeq.set(slot, ++this.seq);
    this.send({ type: "lease", seq: this.seq, lease: id, slot });
    return lease;
  }

  retry(slot: number): boolean {
    if (!this.socket || this.slots[slot]?.state !== "BROKEN") return false;
    this.send({ type: "retry", slot });
    return true;
  }

  shutdown(): void {
    for (const [id, lease] of this.leases) this.sendRelease(id, lease.slot);
    this.close(1001, "受付が止まった");
  }

  /** 登録を取り消す。使用中のセッションも終える */
  revoke(): void {
    for (const [id, lease] of this.leases) this.sendRelease(id, lease.slot);
    this.loseAll("管理者が、この Mac を外した");
    this.close(closeCodes.revoked, "管理者が、この Mac の登録を取り消した");
  }

  private close(code: number, reason: string): void {
    clearTimeout(this.graceTimer);
    const socket = this.socket;
    this.socket = undefined;
    socket?.close(code, reason);
  }

  private onMessage(message: HostMessage): void {
    switch (message.type) {
      case "status":
        if (!isStatus(message) || typeof message.ack !== "number") throw new Error("状態の形が違う");
        this.slots = message.slots;
        this.machine = message.machine;
        this.ack = message.ack;
        this.onChange();
        break;
      case "event":
        this.leases.get(message.lease)?.handlers.onEvent(message.event);
        break;
      case "lost":
        this.lose(message.lease, message.message);
        break;
      case "peerEvent":
        this.leases.get(message.lease)?.peers.get(message.peer)?.handlers.onSignal(message.event);
        break;
      case "peerState":
        this.leases.get(message.lease)?.onPeerState(message.peer, message.state);
        break;
      default:
        break;
    }
  }

  private onJpeg(data: Buffer): void {
    const { lease, jpeg } = decodeJpeg(data);
    this.leases.get(lease)?.receiveJpeg(jpeg);
  }

  private send(command: HostCommand): void {
    this.socket?.send(JSON.stringify(command));
  }

  private sendRelease(lease: string, slot: number): void {
    this.slotSeq.set(slot, ++this.seq);
    this.send({ type: "release", seq: this.seq, lease });
  }

  /** 端末を使えなくなったことを伝える。借りている側が release を呼ぶ */
  private lose(id: string, message: string): void {
    this.leases.get(id)?.handlers.onLost(message);
  }

  private loseAll(message: string): void {
    for (const id of [...this.leases.keys()]) this.lose(id, message);
  }
}

type RemoteLeaseOptions = { id: string; slot: number; label: string; send: (command: HostCommand) => void; onRelease: () => void };

class RemoteLease implements Lease {
  readonly label: string;
  readonly slot: number;
  handlers = noHandlers();
  readonly peers = new Map<string, { handlers: PeerHandlers; connected: boolean }>();
  private readonly options: RemoteLeaseOptions;
  private jpegEnabled = false;

  constructor(options: RemoteLeaseOptions) {
    this.options = options;
    this.label = options.label;
    this.slot = options.slot;
  }

  start(app: { appPath?: string; bundleId?: string }): void {
    this.options.send({ type: "start", lease: this.options.id, bundleId: app.bundleId });
  }

  input(event: InputEvent): void {
    this.options.send({ type: "input", lease: this.options.id, event });
  }

  setJpeg(enabled: boolean): void {
    if (this.jpegEnabled === enabled) return;
    this.jpegEnabled = enabled;
    this.options.send({ type: "jpeg", lease: this.options.id, enabled });
  }

  /** つなぎ直したあと。切れている間に変わった画面を、もう一度もらう */
  resync(): void {
    this.options.send({ type: "jpeg", lease: this.options.id, enabled: false });
    if (this.jpegEnabled) this.options.send({ type: "jpeg", lease: this.options.id, enabled: true });
  }

  receiveJpeg(jpeg: Buffer): void {
    // 止めるように頼んだあとに届いた分は捨てる
    if (this.jpegEnabled) this.handlers.onJpeg(jpeg);
  }

  openPeer(handlers: PeerHandlers, iceServers: RtcIceServer[]): LeasePeer {
    const lease = this.options.id;
    const id = newId();
    const peer = { handlers, connected: false };
    this.peers.set(id, peer);
    this.options.send({ type: "peerOpen", lease, peer: id, iceServers });
    return {
      handleSignal: (signal: ClientSignal) => this.options.send({ type: "peerSignal", lease, peer: id, signal }),
      isConnected: () => this.peers.has(id) && peer.connected,
      close: () => {
        if (this.peers.delete(id)) this.options.send({ type: "peerClose", lease, peer: id });
      },
    };
  }

  onPeerState(id: string, state: "connected" | "failed"): void {
    const peer = this.peers.get(id);
    if (!peer) return;
    peer.connected = state === "connected";
    if (state === "failed") this.peers.delete(id);
    peer.handlers.onState(state);
  }

  release(): void {
    this.handlers = noHandlers();
    this.peers.clear();
    this.options.onRelease();
  }
}
