import WebSocket from "ws";
import { messageOf } from "../shared/errors.ts";
import { closeCodes, encodeJpeg, hostPath, hostProtocolVersion, joinTokenHeader, type HostCommand, type HostMessage } from "./hostProtocol.ts";
import { LatestFrameSender } from "../shared/latestFrame.ts";
import type { Lease, LeasePeer } from "./lease.ts";
import type { LocalHost } from "./localHost.ts";

const aliveIntervalMs = 5_000;
const staleMs = 15_000;
const maxRetryMs = 10_000;

/** 受付の URL から、つなぐ先を作る。別の Mac とは、暗号化した接続でしかつながない */
export function hostUrl(base: string): string {
  const url = new URL(hostPath, base);
  const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
  if (url.protocol !== "https:" && !(url.protocol === "http:" && loopback)) {
    throw new Error(`受付の URL は https:// で始まるものにしてください: ${base}`);
  }
  url.protocol = url.protocol.replace("http", "ws");
  return url.href;
}

export type HostLinkOptions = {
  url: string;
  /** この Mac の鍵 */
  key: string;
  /** 初めて登録するときだけ要る */
  joinToken?: string;
  host: LocalHost;
  deviceType: string;
  /** つなぎ直しても直らない理由で断られた */
  onFatal: (message: string) => void;
  /** 受付と切れてから、使用中の端末を自分で消去するまでの時間 */
  releaseAfterMs?: number;
  retryMs?: number;
};

type Held = {
  slot: number;
  lease: Lease;
  peers: Map<string, LeasePeer>;
  /** 受付が必ず知るべき出来事（種類ごとの最新）。切れる直前に送った分は届いたか分からないので、つなぎ直したら送り直す */
  latest: Map<string, HostMessage>;
  frames: LatestFrameSender;
};

/** 端末を載せる Mac の側。受付へつなぎ、命令どおりに手元の端末を貸す（ADR 0025） */
export class HostLink {
  private readonly options: HostLinkOptions;
  /** 登録が済んだら捨てる。持ち続けると、登録を取り消されても自分で登録し直してしまう */
  private joinToken?: string;
  private readonly held = new Map<string, Held>();
  private socket?: WebSocket;
  /** welcome を受けた。これまでは、hello のほかは送らない */
  private ready = false;
  private ack = 0;
  private lastSeen = 0;
  private stopped = false;
  private failures = 0;
  private retryTimer?: NodeJS.Timeout;
  private releaseTimer?: NodeJS.Timeout;
  private aliveTimer?: NodeJS.Timeout;

  constructor(options: HostLinkOptions) {
    this.options = options;
    this.joinToken = options.joinToken;
  }

  start(): void {
    this.options.host.onChange = () => this.sendStatus();
    this.aliveTimer = setInterval(() => {
      if (!this.socket) return;
      if (Date.now() - this.lastSeen > staleMs) this.socket.terminate();
      else if (this.ready) this.socket.ping();
    }, aliveIntervalMs);
    this.connect();
  }

  stop(): void {
    this.stopped = true;
    clearInterval(this.aliveTimer);
    clearTimeout(this.retryTimer);
    clearTimeout(this.releaseTimer);
    this.options.host.shutdown();
    this.socket?.close();
  }

  /** 接続だけを切る。すぐつなぎ直す */
  disconnect(): void {
    this.socket?.terminate();
  }

  private connect(): void {
    const { url, key, onFatal } = this.options;
    const headers: Record<string, string> = { authorization: `Bearer ${key}` };
    if (this.joinToken) headers[joinTokenHeader] = this.joinToken;
    const socket = new WebSocket(hostUrl(url), { headers, handshakeTimeout: 10_000 });
    this.socket = socket;
    this.lastSeen = Date.now();
    const fatal = (message: string) => {
      if (this.stopped) return;
      this.stop();
      onFatal(message);
    };
    socket.on("open", () => this.send(this.hello()));
    socket.on("message", (data) => {
      this.lastSeen = Date.now();
      try {
        this.onCommand(JSON.parse(data.toString()) as HostCommand);
      } catch (error) {
        console.warn(`[受付] 命令を処理できなかった: ${messageOf(error)}`);
      }
    });
    socket.on("ping", () => (this.lastSeen = Date.now()));
    socket.on("pong", () => (this.lastSeen = Date.now()));
    socket.on("unexpected-response", (_, response) => {
      if (response.statusCode === 401) fatal("受付に断られた。参加用トークンが違うか、この Mac の登録が取り消されている");
      socket.terminate();
    });
    socket.on("error", (error) => {
      if (this.failures === 0 && !this.stopped) console.warn(`[受付] つながらない: ${error.message}`);
    });
    socket.on("close", (code, reason) => {
      if (this.socket !== socket) return;
      this.socket = undefined;
      const wasReady = this.ready;
      this.ready = false;
      if (code === closeCodes.incompatible || code === closeCodes.revoked) return fatal(reason.toString());
      if (this.stopped) return;
      if (wasReady) {
        console.warn("[受付] 接続が切れた。つなぎ直す");
        this.releaseTimer = setTimeout(() => this.releaseAll(), this.options.releaseAfterMs ?? 60_000);
      }
      const delay = Math.min(maxRetryMs, (this.options.retryMs ?? 1_000) * 2 ** this.failures++);
      this.retryTimer = setTimeout(() => this.connect(), delay);
    });
  }

  private hello(): HostMessage {
    const { name, slots, machine } = this.options.host.info();
    const leases = [...this.held].map(([lease, { slot }]) => ({ lease, slot }));
    return { type: "hello", version: hostProtocolVersion, name, deviceType: this.options.deviceType, leases, slots, machine };
  }

  private onCommand(command: HostCommand): void {
    switch (command.type) {
      case "welcome":
        clearTimeout(this.releaseTimer);
        this.ready = true;
        this.joinToken = undefined;
        this.failures = 0;
        this.ack = 0;
        console.log("[受付] つながった");
        for (const { latest } of this.held.values()) for (const message of latest.values()) this.send(message);
        this.sendStatus();
        return;
      case "lease":
        this.lend(command.lease, command.slot);
        this.ack = command.seq;
        this.sendStatus();
        return;
      case "release":
        this.release(command.lease);
        this.ack = command.seq;
        this.sendStatus();
        return;
      case "retry":
        this.options.host.retry(command.slot);
        return;
      default:
        break;
    }
    const held = this.held.get(command.lease);
    if (!held) return;
    switch (command.type) {
      case "start":
        return held.lease.start({ bundleId: command.bundleId });
      case "input":
        return held.lease.input(command.event);
      case "jpeg":
        if (!command.enabled) held.frames.cancel();
        return held.lease.setJpeg(command.enabled);
      case "peerOpen":
        return this.openPeer(command, held);
      case "peerSignal":
        return held.peers.get(command.peer)?.handleSignal(command.signal);
      case "peerClose":
        held.peers.get(command.peer)?.close();
        held.peers.delete(command.peer);
        return;
      default:
        return;
    }
  }

  private lend(id: string, slot: number): void {
    const lease = this.options.host.acquire(slot);
    if (!lease) return this.push({ type: "lost", lease: id, message: "端末が使えなくなっていた" });
    const frames = new LatestFrameSender({
      buffered: () => this.socket?.bufferedAmount ?? 0,
      send: (jpeg) => {
        if (this.ready) this.socket!.send(encodeJpeg(id, jpeg));
      },
    });
    const latest: Held["latest"] = new Map();
    const remember = (kind: string, message: HostMessage) => {
      latest.set(kind, message);
      this.push(message);
    };
    this.held.set(id, { slot, lease, peers: new Map(), latest, frames });
    lease.handlers = {
      onEvent: (event) => {
        const message: HostMessage = { type: "event", lease: id, event };
        if (event.type === "ready" || event.type === "screen" || (event.type === "error" && event.fatal)) remember(event.type, message);
        else this.push(message);
      },
      onLost: (message) => remember("lost", { type: "lost", lease: id, message }),
      onJpeg: (jpeg) => frames.push(jpeg),
    };
  }

  private openPeer({ lease, peer, iceServers }: Extract<HostCommand, { type: "peerOpen" }>, held: Held): void {
    held.peers.set(
      peer,
      held.lease.openPeer(
        {
          onSignal: (event) => this.push({ type: "peerEvent", lease, peer, event }),
          onState: (state) => {
            if (state === "failed") held.peers.delete(peer);
            this.push({ type: "peerState", lease, peer, state });
          },
        },
        iceServers,
      ),
    );
  }

  private release(id: string): void {
    const held = this.held.get(id);
    this.held.delete(id);
    held?.frames.cancel();
    held?.lease.release();
  }

  private releaseAll(): void {
    if (this.held.size > 0) console.warn("[受付] 戻らないので、使用中の端末を消去する");
    for (const id of [...this.held.keys()]) this.release(id);
  }

  private sendStatus(): void {
    if (!this.ready) return;
    const { slots, machine } = this.options.host.info();
    this.send({ type: "status", slots, machine, ack: this.ack });
  }

  private push(message: HostMessage): void {
    if (this.ready) this.send(message);
  }

  private send(message: HostMessage): void {
    this.socket?.send(JSON.stringify(message));
  }
}
