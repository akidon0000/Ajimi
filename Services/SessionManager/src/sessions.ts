import { randomBytes } from "node:crypto";
import type WebSocket from "ws";
import type { AgentEvent, CreateSessionRequest, InputEvent, ServerEvent, SessionInfo, SessionState } from "@wis/protocol";
import type { AgentClient } from "./agent.ts";
import { HttpError } from "./http.ts";

type Session = {
  id: string;
  state: SessionState;
  message?: string;
  createdAt: Date;
  viewers: Set<WebSocket>;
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

/** セッションの作成・状態・終了を持つ。今は Mac 1 台で 1 セッション（設計書 6）。状態遷移は Docs/Overview.md。 */
export class SessionManager {
  private current?: Session;

  private readonly agent: AgentClient;
  private readonly publicUrl: () => string;
  private readonly idleSeconds: number;

  constructor(agent: AgentClient, publicUrl: () => string, options: { idleSeconds: number }) {
    this.agent = agent;
    this.publicUrl = publicUrl;
    this.idleSeconds = options.idleSeconds;
    agent.handlers = {
      onEvent: (event) => this.onAgentEvent(event),
      onFrame: (jpeg) => this.onFrame(jpeg),
      onClose: () => {
        const session = this.live();
        if (session) this.finish(session, "FAILED", "Simulator Agent との接続が切れた");
      },
    };
  }

  list(): SessionInfo[] {
    return this.current ? [this.info(this.current)] : [];
  }

  get(id: string): Session | undefined {
    return this.current?.id === id ? this.current : undefined;
  }

  async create(request: CreateSessionRequest): Promise<SessionInfo> {
    if (this.live()) throw new HttpError(409, "セッションが 1 つ動いている。終了してから作る");
    const session: Session = {
      id: randomBytes(16).toString("base64url"),
      state: "CREATED",
      createdAt: new Date(),
      viewers: new Set(),
    };
    this.current = session;
    try {
      await this.agent.connect();
    } catch (error) {
      this.finish(session, "FAILED", error instanceof Error ? error.message : String(error));
      throw error;
    }
    this.setState(session, "STARTING", "Simulator を起動している");
    this.agent.send({ type: "start", appPath: request.appPath, bundleId: request.bundleId, deviceType: request.deviceType });
    const ttl = request.ttlSeconds ?? 0;
    if (ttl > 0) session.ttlTimer = setTimeout(() => void this.terminate(session.id), ttl * 1000);
    return this.info(session);
  }

  async terminate(id: string): Promise<boolean> {
    const session = this.get(id);
    if (!session || this.finished(session)) return false;
    this.agent.send({ type: "stop", reset: true });
    this.finish(session, "TERMINATED", "セッションを終了した");
    return true;
  }

  /** プロセスを止めるとき。端末は消さずに残す（次の起動が速い）。 */
  shutdown(): void {
    this.agent.send({ type: "stop", reset: false });
    const session = this.live();
    if (session) this.finish(session, "TERMINATED", "サーバーを止めた");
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
        this.agent.send(JSON.parse(data.toString()) as InputEvent);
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

  private onAgentEvent(event: AgentEvent): void {
    const session = this.live();
    if (!session) return;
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

  private onFrame(jpeg: Buffer): void {
    const session = this.live();
    if (!session) return;
    session.lastFrame = jpeg;
    for (const viewer of session.viewers) {
      if (viewer.bufferedAmount < maxBufferedBytes) viewer.send(jpeg, { binary: true });
    }
  }

  // MARK: 状態

  private live(): Session | undefined {
    return this.current && !this.finished(this.current) ? this.current : undefined;
  }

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
