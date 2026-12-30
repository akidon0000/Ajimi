import type { IncomingMessage } from "node:http";
import type { Duplex } from "node:stream";
import { WebSocketServer, type WebSocket } from "ws";
import type { Fleet } from "./fleet.ts";
import { closeCodes, hostProtocolVersion, isHello, joinTokenHeader } from "./hostProtocol.ts";
import type { HostRegistry } from "./hostRegistry.ts";
import { RemoteHost } from "./remoteHost.ts";

const helloTimeoutMs = 10_000;
const aliveIntervalMs = 5_000;
const staleMs = 15_000;

/** 端末を載せる Mac からの接続を受け、確かめてから Fleet に入れる（ADR 0025） */
export class HostGateway {
  private readonly fleet: Fleet;
  private readonly registry: HostRegistry;
  private readonly deviceType: string;
  private readonly graceMs: number;
  private readonly hosts = new Map<string, RemoteHost>();
  private readonly sockets = new WebSocketServer({ noServer: true, maxPayload: 8 * 1024 * 1024 });

  constructor(options: { fleet: Fleet; registry: HostRegistry; deviceType: string; graceMs?: number }) {
    this.fleet = options.fleet;
    this.registry = options.registry;
    this.deviceType = options.deviceType;
    this.graceMs = options.graceMs ?? 60_000;
    // 登録済みの Mac は、つながる前から「切断中」として一覧に出す
    for (const { id, name } of this.registry.list()) this.add(id, name);
    setInterval(() => {
      for (const host of this.hosts.values()) host.checkAlive(staleMs);
    }, aliveIntervalMs).unref();
  }

  handleUpgrade(req: IncomingMessage, socket: Duplex, head: Buffer): void {
    const key = req.headers.authorization?.match(/^Bearer (.+)$/)?.[1] ?? "";
    const token = req.headers[joinTokenHeader];
    const known = this.registry.authenticate(key, typeof token === "string" ? token : undefined);
    if (!known) {
      socket.end("HTTP/1.1 401 Unauthorized\r\n\r\n");
      return;
    }
    this.sockets.handleUpgrade(req, socket, head, (ws) => this.greet(known.id, ws));
  }

  setPaused(id: string, paused: boolean): boolean {
    const host = this.fleet.get(id);
    if (!host) return false;
    host.paused = paused;
    this.registry.setPaused(id, paused);
    this.fleet.onChange();
    return true;
  }

  /** 登録を取り消す。使用中のセッションは終わり、同じ鍵ではつながらなくなる */
  revoke(id: string): boolean {
    if (!this.registry.remove(id)) return false;
    this.hosts.get(id)?.revoke();
    this.hosts.delete(id);
    this.fleet.remove(id);
    return true;
  }

  /** 最初のメッセージ（hello）を待って、合う Mac だけを入れる */
  private greet(id: string, ws: WebSocket): void {
    const timer = setTimeout(() => ws.terminate(), helloTimeoutMs);
    ws.on("error", () => {}); // 続けて close が来る
    ws.once("close", () => clearTimeout(timer));
    ws.once("message", (data, isBinary) => {
      clearTimeout(timer);
      let hello: unknown;
      try {
        hello = isBinary ? undefined : JSON.parse(data.toString());
      } catch {
        hello = undefined;
      }
      const version = (hello as { version?: unknown } | null | undefined)?.version;
      if (typeof version === "number" && version !== hostProtocolVersion) {
        ws.close(closeCodes.incompatible, "受付と版が違う。両方を同じ版に更新してください");
      } else if (!isHello(hello)) {
        ws.terminate();
      } else if (hello.deviceType !== this.deviceType) {
        ws.close(closeCodes.incompatible, `機種を ${this.deviceType} にそろえてください`);
      } else if (this.registry.list().some((h) => h.id === id)) {
        this.registry.rename(id, hello.name);
        (this.hosts.get(id) ?? this.add(id, hello.name)).attach(ws, hello);
      } else {
        ws.close(closeCodes.revoked, "この Mac の登録は取り消された");
      }
    });
  }

  private add(id: string, name: string): RemoteHost {
    const host = new RemoteHost({ id, name, paused: this.registry.isPaused(id), graceMs: this.graceMs });
    this.hosts.set(id, host);
    this.fleet.add(host);
    return host;
  }
}
