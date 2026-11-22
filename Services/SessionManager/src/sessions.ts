import { randomBytes } from "node:crypto";
import type WebSocket from "ws";
import type { AgentEvent, CreateSessionRequest, InputEvent, JoinRequest, ServerEvent, SessionInfo, SessionState } from "@wis/protocol";
import type { AgentClient } from "./agent.ts";
import { HttpError } from "./http.ts";

type Session = {
  id: string;
  state: SessionState;
  message?: string;
  createdAt: Date;
  viewers: Set<WebSocket>;
  /** 使っている端末のスロット（0 から）。スロットごとに Agent と端末が 1 つ（ADR 0011） */
  slot: number;
  agent: AgentClient;
  screen?: { width: number; height: number };
  lastFrame?: Buffer;
  /** 作ってからの上限（ttlSeconds） */
  ttlTimer?: NodeJS.Timeout;
  /** 参加者が全員抜けてからの上限（idleSeconds） */
  idleTimer?: NodeJS.Timeout;
};

/** 遅いブラウザにはこれ以上ためない。超えたらフレームを捨てる（遅延をためない）。 */
const maxBufferedBytes = 1_000_000;

const send = (viewer: WebSocket, event: ServerEvent) => viewer.send(JSON.stringify(event));

/** 端末の機種。全部この機種にそろえる（ADR 0011）。DEVICE_TYPE で変えられる。 */
export const defaultDeviceType = "iPhone 17 Pro";

/** 端末のスロットの名前。シミュレーターの一覧で、これ用の端末だと分かるようにする（例: WebIOSSim iPhone 17 Pro #1）。 */
export const slotDeviceName = (slot: number, deviceType: string) => `WebIOSSim ${deviceType} #${slot + 1}`;

/** 終わったセッションを覚えておく数（再読み込みで「終了した」と出せるように） */
const keepFinished = 20;

/** セッションの作成・状態・終了を持つ。同時に動かせるのは maxSessions 個で、1 セッションに 1 台の端末を割り当てる（ADR 0011）。状態遷移は Docs/Overview.md。 */
export class SessionManager {
  private readonly sessions = new Map<string, Session>();
  private readonly agents = new Map<number, AgentClient>();

  private readonly createAgent: (slot: number) => AgentClient;
  private readonly publicUrl: () => string;
  private readonly idleSeconds: number;
  private readonly maxSessions: number;
  private readonly joinDefaults: CreateSessionRequest;

  constructor(
    createAgent: (slot: number) => AgentClient,
    publicUrl: () => string,
    options: { idleSeconds: number; maxSessions: number; joinDefaults?: CreateSessionRequest },
  ) {
    this.createAgent = createAgent;
    this.publicUrl = publicUrl;
    this.idleSeconds = options.idleSeconds;
    this.maxSessions = options.maxSessions;
    this.joinDefaults = options.joinDefaults ?? {};
  }

  list(): SessionInfo[] {
    return [...this.sessions.values()].reverse().map((session) => this.info(session));
  }

  get(id: string): Session | undefined {
    return this.sessions.get(id);
  }

  /** 参加者用。前のセッションがまだ生きていればそれを返し、なければ空いている端末で新しく作る。 */
  async join(request: JoinRequest): Promise<SessionInfo> {
    const previous = request.resume ? this.sessions.get(request.resume) : undefined;
    if (previous && !this.finished(previous)) return this.info(previous);
    return this.create(this.joinDefaults, { idleFromStart: true });
  }

  async create(request: CreateSessionRequest, options: { idleFromStart?: boolean } = {}): Promise<SessionInfo> {
    const slot = this.freeSlot();
    if (slot === undefined) throw new HttpError(503, `満員（同時に ${this.maxSessions} 台まで）。しばらくしてからもう一度開く`);
    const agent = this.agentFor(slot);
    const session: Session = {
      id: randomBytes(16).toString("base64url"),
      state: "CREATED",
      createdAt: new Date(),
      viewers: new Set(),
      slot,
      agent,
    };
    this.sessions.set(session.id, session);
    this.prune();
    agent.handlers = {
      onEvent: (event) => this.onAgentEvent(session, event),
      onFrame: (jpeg) => this.onFrame(session, jpeg),
      onClose: () => {
        if (!this.finished(session)) this.finish(session, "FAILED", "Simulator Agent との接続が切れた");
      },
    };
    try {
      await agent.connect();
    } catch (error) {
      this.finish(session, "FAILED", error instanceof Error ? error.message : String(error));
      throw error;
    }
    this.setState(session, "STARTING", "Simulator を起動している");
    const deviceType = request.deviceType ?? defaultDeviceType;
    agent.send({
      type: "start",
      deviceName: slotDeviceName(slot, deviceType),
      appPath: request.appPath,
      bundleId: request.bundleId,
      deviceType,
    });
    const ttl = request.ttlSeconds ?? 0;
    if (ttl > 0) session.ttlTimer = setTimeout(() => void this.terminate(session.id), ttl * 1000);
    // 参加 URL から作ったセッションは、誰も入ってこなければ端末を返す（端末は数に限りがある）
    if (options.idleFromStart) session.idleTimer = setTimeout(() => void this.terminate(session.id), this.idleSeconds * 1000);
    return this.info(session);
  }

  async terminate(id: string): Promise<boolean> {
    const session = this.get(id);
    if (!session || this.finished(session)) return false;
    session.agent.send({ type: "stop", reset: true });
    this.finish(session, "TERMINATED", "セッションを終了した");
    return true;
  }

  /** プロセスを止めるとき。端末は消さずに残す（次の起動が速い）。 */
  shutdown(): void {
    for (const session of this.sessions.values()) {
      if (this.finished(session)) continue;
      session.agent.send({ type: "stop", reset: false });
      this.finish(session, "TERMINATED", "サーバーを止めた");
    }
    for (const agent of this.agents.values()) agent.close();
  }

  private freeSlot(): number | undefined {
    const used = new Set([...this.sessions.values()].filter((s) => !this.finished(s)).map((s) => s.slot));
    for (let slot = 0; slot < this.maxSessions; slot++) if (!used.has(slot)) return slot;
    return undefined;
  }

  private agentFor(slot: number): AgentClient {
    let agent = this.agents.get(slot);
    if (!agent) {
      agent = this.createAgent(slot);
      this.agents.set(slot, agent);
    }
    return agent;
  }

  /** 終わったセッションは新しいものから keepFinished 個だけ残す */
  private prune(): void {
    const finished = [...this.sessions.values()].filter((s) => this.finished(s));
    for (const session of finished.slice(0, Math.max(0, finished.length - keepFinished))) this.sessions.delete(session.id);
  }

  // MARK: ブラウザ

  attach(session: Session, viewer: WebSocket): void {
    send(viewer, { type: "session", state: session.state, message: session.message });
    if (this.finished(session)) {
      viewer.close(1000, "finished");
      return;
    }
    session.viewers.add(viewer);
    clearTimeout(session.idleTimer);
    if (session.screen) send(viewer, { type: "screen", ...session.screen });
    if (session.lastFrame) viewer.send(session.lastFrame, { binary: true });
    if (session.state === "READY" || session.state === "DISCONNECTED") this.setState(session, "CONNECTED");

    viewer.on("message", (data, isBinary) => {
      if (isBinary || session.state !== "CONNECTED") return;
      try {
        session.agent.send(JSON.parse(data.toString()) as InputEvent);
      } catch {
        // 壊れたメッセージは捨てる
      }
    });
    viewer.on("close", () => {
      session.viewers.delete(viewer);
      if (session.viewers.size > 0 || session.state !== "CONNECTED") return;
      this.setState(session, "DISCONNECTED");
      session.idleTimer = setTimeout(() => void this.terminate(session.id), this.idleSeconds * 1000);
    });
  }

  // MARK: Agent

  private onAgentEvent(session: Session, event: AgentEvent): void {
    if (this.finished(session)) return;
    switch (event.type) {
      case "status":
        session.message = event.message;
        this.broadcast(session, { type: "session", state: session.state, message: event.message });
        break;
      case "ready":
        this.setState(session, session.viewers.size > 0 ? "CONNECTED" : "READY", "接続できる");
        break;
      case "screen":
        session.screen = { width: event.width, height: event.height };
        this.broadcast(session, { type: "screen", ...session.screen });
        break;
      case "error":
        if (event.fatal) this.finish(session, "FAILED", event.message);
        else this.broadcast(session, { type: "error", message: event.message });
        break;
      default:
        break;
    }
  }

  private onFrame(session: Session, jpeg: Buffer): void {
    if (this.finished(session)) return;
    session.lastFrame = jpeg;
    for (const viewer of session.viewers) {
      if (viewer.bufferedAmount < maxBufferedBytes) viewer.send(jpeg, { binary: true });
    }
  }

  // MARK: 状態

  private finished(session: Session): boolean {
    return session.state === "TERMINATED" || session.state === "FAILED";
  }

  private info(session: Session): SessionInfo {
    return {
      id: session.id,
      state: session.state,
      url: `${this.publicUrl()}/s/${session.id}`,
      createdAt: session.createdAt.toISOString(),
      message: session.message,
    };
  }

  /** 終わりの状態にして、タイマーと参加者の接続を片付ける */
  private finish(session: Session, state: "TERMINATED" | "FAILED", message: string): void {
    clearTimeout(session.ttlTimer);
    clearTimeout(session.idleTimer);
    this.setState(session, state, message);
    for (const viewer of session.viewers) viewer.close(1000, state.toLowerCase());
    session.viewers.clear();
    session.lastFrame = undefined;
  }

  private setState(session: Session, state: SessionState, message?: string): void {
    session.state = state;
    session.message = message;
    this.broadcast(session, { type: "session", state, message });
    console.log(`[session ${session.id.slice(0, 6)}] ${state}${message ? ` — ${message}` : ""}`);
  }

  private broadcast(session: Session, event: ServerEvent): void {
    for (const viewer of session.viewers) send(viewer, event);
  }
}
