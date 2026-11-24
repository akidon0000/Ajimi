import { randomBytes } from "node:crypto";
import type WebSocket from "ws";
import type { AgentEvent, ClientSignal, CreateSessionRequest, InputEvent, JoinRequest, JoinResult, RtcIceServer, ServerEvent, SessionInfo, SessionState } from "@wis/protocol";
import type { AgentClient } from "./agent.ts";
import type { AgentFrame } from "./frames.ts";
import { HttpError } from "./http.ts";
import type { Stats } from "./stats.ts";
import { stunOnly, type IceServersProvider } from "./ice.ts";
import { createViewerPeer, type PeerFactory, type ViewerPeerLike } from "./peer.ts";

/** 待機列に入っている人。端末が空いたら、順番に session を割り当てる（ADR 0014）。 */
type Waiter = {
  id: string;
  lastSeen: number;
  /** 割り当て中（端末を起動している最中）。二重に割り当てないための印 */
  assigning: boolean;
  sessionId?: string;
  /** 割り当ての結果。失敗したら error が入り、列からも外す */
  assignment?: Promise<void>;
  error?: string;
  /** 集計用の匿名 ID（Stats.visit が返したもの） */
  visitor?: string;
};

/** 待っている人が、ページを開いたままで再確認に来なくなったら、この時間で列から外す（ミリ秒） */
const waiterTimeoutMs = 30_000;

/** 終わった端末が初期化を終えるのを待つ上限（ミリ秒）。初期化の合図が来なくてもここで枠を空ける。 */
const cleaningTimeoutMs = 180_000;

/** 誰もつないでいなくなってから、端末を空けるまでの猶予（ミリ秒）。再読み込みで戻れる時間。 */
const leaveGraceMs = 60_000;
/** 誰もつないでいなくなって終わるときの理由 */
const leaveReason = "参加者がいないためセッション終了";

/** 待機列と空き枠を確かめる間隔（ミリ秒） */
const scheduleIntervalMs = 5_000;

type Session = {
  id: string;
  state: SessionState;
  message?: string;
  createdAt: Date;
  viewers: Set<WebSocket>;
  /** viewers のうち、見るだけの人（ADR 0022）。端末の状態・操作時刻・終了の判断には数えない */
  watchers: Set<WebSocket>;
  /** WebRTC の閲覧者ごとの接続（閲覧者の WebSocket が鍵。ADR 0021） */
  peers: Map<WebSocket, ViewerPeerLike>;
  /** 使っている端末のスロット（0 から）。スロットごとに Agent と端末が 1 つ（ADR 0011） */
  slot: number;
  agent: AgentClient;
  screen?: { width: number; height: number };
  lastFrame?: Buffer;
  /** 作ってからの上限（ttlSeconds） */
  ttlTimer?: NodeJS.Timeout;
  /** 参加者が全員抜けてからの上限（idleSeconds） */
  idleTimer?: NodeJS.Timeout;
  /** 最後に操作があった時刻（ミリ秒）。作った、つないだ、操作したときに更新する */
  lastActivity: number;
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
  /** 待機列。先に来た人から順に並ぶ */
  private readonly waiters: Waiter[] = [];
  /** 初期化の最中のスロット。終わるまで次の人に渡さない（スロット → 上限タイマー） */
  private readonly cleaning = new Map<number, NodeJS.Timeout>();
  private scheduler?: NodeJS.Timeout;

  private readonly createAgent: (slot: number) => AgentClient;
  private readonly publicUrl: () => string;
  private readonly idleSeconds: number;
  private readonly maxSessions: number;
  private readonly joinDefaults: CreateSessionRequest;
  private readonly stats?: Stats;
  private readonly createPeer: PeerFactory;
  /** 端末の名前の番号をずらす。同じ Mac で別のインスタンスを動かすとき、端末が衝突しないようにする */
  private readonly deviceSlotOffset: number;
  private readonly iceServers: IceServersProvider;

  constructor(
    createAgent: (slot: number) => AgentClient,
    publicUrl: () => string,
    options: { idleSeconds: number; maxSessions: number; joinDefaults?: CreateSessionRequest; createPeer?: PeerFactory; iceServers?: IceServersProvider; deviceSlotOffset?: number; stats?: Stats },
  ) {
    this.createAgent = createAgent;
    this.publicUrl = publicUrl;
    this.idleSeconds = options.idleSeconds;
    this.maxSessions = options.maxSessions;
    this.joinDefaults = options.joinDefaults ?? {};
    this.stats = options.stats;
    this.createPeer = options.createPeer ?? createViewerPeer;
    this.deviceSlotOffset = options.deviceSlotOffset ?? 0;
    this.iceServers = options.iceServers ?? stunOnly;
    // 定期的に、待機列と空き枠を確かめる（終わった直後の確認は finish で別に行う）
    this.scheduler = setInterval(() => {
      this.expireIdle();
      this.pump();
    }, scheduleIntervalMs);
    this.scheduler.unref();
  }

  list(): SessionInfo[] {
    return [...this.sessions.values()].reverse().map((session) => this.info(session));
  }

  get(id: string): Session | undefined {
    return this.sessions.get(id);
  }

  /**
   * 参加者用。前のセッションがまだ生きていればそれを返す。空いている端末があり、待っている人がいなければすぐ作る。
   * そうでなければ待機列の最後に入れる（ADR 0014）。
   */
  async join(request: JoinRequest, ip = ""): Promise<JoinResult> {
    const previous = request.resume ? this.sessions.get(request.resume) : undefined;
    if (previous && !this.finished(previous)) return { kind: "session", session: this.info(previous) };

    const waiter: Waiter = { id: randomBytes(12).toString("base64url"), lastSeen: Date.now(), assigning: false, visitor: this.stats?.visit(ip) };
    this.waiters.push(waiter);
    this.pump();
    // 空いていてすぐ割り当てられるときは、起動を待ってからセッションを返す（待ち時間を見せない）
    if (waiter.assignment) await waiter.assignment;
    if (waiter.error) throw new HttpError(503, waiter.error);
    return this.resultFor(waiter);
  }

  /** 待機列の人が、自分の順番や割り当てを再確認する。 */
  status(ticket: string): JoinResult {
    this.expireWaiters();
    const waiter = this.waiters.find((w) => w.id === ticket);
    if (!waiter) throw new HttpError(404, "待機列に居ない（時間切れ）。もう一度開く");
    waiter.lastSeen = Date.now();
    return this.resultFor(waiter);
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
      watchers: new Set(),
      peers: new Map(),
      slot,
      agent,
      lastActivity: Date.now(),
    };
    this.sessions.set(session.id, session);
    this.prune();
    agent.handlers = {
      onEvent: (event) => this.onAgentEvent(session, event),
      onFrame: (frame) => {
        if (frame.kind === "jpeg") this.onFrame(session, frame.jpeg);
        else this.onVideo(session, frame);
      },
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
      deviceName: slotDeviceName(slot + this.deviceSlotOffset, deviceType),
      appPath: request.appPath,
      bundleId: request.bundleId,
      deviceType,
    });
    const ttl = request.ttlSeconds ?? 0;
    if (ttl > 0) session.ttlTimer = setTimeout(() => void this.terminate(session.id), ttl * 1000);
    // 参加 URL から作ったセッションは、誰も入ってこなければ端末を返す（端末は数に限りがある）
    if (options.idleFromStart) session.idleTimer = setTimeout(() => void this.terminate(session.id, leaveReason), leaveGraceMs);
    return this.info(session);
  }

  /** 終わらせる。reason は画面のサブタイトルに出る理由（省略可）。 */
  async terminate(id: string, reason?: string): Promise<boolean> {
    const session = this.get(id);
    if (!session || this.finished(session)) return false;
    // 端末は消去せず、起動したまま次の人に渡す（ADR 0019）。サンプル運用で Mac mini の負荷を抑えるため。
    session.agent.send({ type: "stop", reset: false });
    this.finish(session, "TERMINATED", reason);
    this.releaseSlot(session.slot);
    return true;
  }

  /** プロセスを止めるとき。端末は消さずに残す（次の起動が速い）。 */
  shutdown(): void {
    if (this.scheduler) clearInterval(this.scheduler);
    for (const session of this.sessions.values()) {
      if (this.finished(session)) continue;
      session.agent.send({ type: "stop", reset: false });
      this.finish(session, "TERMINATED", "サーバー停止のためセッション終了");
    }
    for (const agent of this.agents.values()) agent.close();
  }

  /**
   * つないでいる人の操作が idleSeconds 止まったら、終了して端末を初期化する（ADR 0015、0016）。
   * 人がいなくなった場合は、leaveGraceMs の猶予のあと、attach の時点で終了する（ここでは見ない）。
   */
  private expireIdle(): void {
    const limit = this.idleSeconds * 1000;
    const now = Date.now();
    for (const session of this.sessions.values()) {
      if (session.state !== "CONNECTED") continue;
      if (now - session.lastActivity > limit) void this.terminate(session.id, "無操作状態のためセッション終了");
    }
  }

  /** 使っていないスロットのうち、一番若い番号。初期化の最中のスロットは数えない。 */
  private freeSlot(): number | undefined {
    const used = new Set([...this.sessions.values()].filter((s) => !this.finished(s)).map((s) => s.slot));
    for (let slot = 0; slot < this.maxSessions; slot++) if (!used.has(slot) && !this.cleaning.has(slot)) return slot;
    return undefined;
  }

  /** 待機列を確かめて、空いている端末を順番に割り当てる。 */
  private pump(): void {
    this.expireWaiters();
    for (const waiter of this.waiters) {
      if (waiter.assigning || waiter.sessionId) continue;
      if (this.freeSlot() === undefined) break;
      waiter.assigning = true;
      waiter.assignment = this.create(this.joinDefaults, { idleFromStart: true }).then(
        (info) => {
          waiter.sessionId = info.id;
          this.stats?.use(waiter.visitor);
          waiter.assigning = false;
        },
        (error: unknown) => {
          // 起動できなかったら、この人は列から外す（次の人の割り当てを止めないため）
          waiter.error = error instanceof Error ? error.message : String(error);
          waiter.assigning = false;
          const index = this.waiters.indexOf(waiter);
          if (index >= 0) this.waiters.splice(index, 1);
          console.warn(`[待機] 割り当てられなかった: ${waiter.error}`);
        },
      );
    }
  }

  private resultFor(waiter: Waiter): JoinResult {
    if (waiter.sessionId) {
      const session = this.sessions.get(waiter.sessionId);
      if (session) return { kind: "session", session: this.info(session) };
    }
    const ahead = this.waiters.filter((w) => !w.sessionId && !w.assigning).indexOf(waiter);
    // 前の人数は、使用中の端末（初期化の最中も含む）と、待ち列で前にいる人の合計
    const busy = [...this.sessions.values()].filter((s) => !this.finished(s)).length + this.cleaning.size;
    return { kind: "waiting", ticket: waiter.id, ahead: busy + Math.max(0, ahead) };
  }

  /** 再確認に来なくなった人を外す。割り当て済みの人は、受け取るまで残す。 */
  private expireWaiters(): void {
    const now = Date.now();
    for (let i = this.waiters.length - 1; i >= 0; i--) {
      const waiter = this.waiters[i]!;
      if (!waiter.assigning && now - waiter.lastSeen > waiterTimeoutMs) this.waiters.splice(i, 1);
    }
  }

  /** 初期化の合図を待つ。来ないときも、上限の時間で枠を空ける。 */
  private startCleaning(slot: number): void {
    const timer = setTimeout(() => this.releaseSlot(slot), cleaningTimeoutMs);
    this.cleaning.set(slot, timer);
  }

  private releaseSlot(slot: number): void {
    const timer = this.cleaning.get(slot);
    if (timer) clearTimeout(timer);
    this.cleaning.delete(slot);
    console.log(`[slot ${slot + 1}] 空いた`);
    this.pump();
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

  attach(session: Session, viewer: WebSocket, watch = false): void {
    send(viewer, { type: "session", state: session.state, message: session.message });
    if (this.finished(session)) {
      viewer.close(1000, "finished");
      return;
    }
    if (watch) {
      this.attachWatcher(session, viewer);
      return;
    }
    session.viewers.add(viewer);
    session.lastActivity = Date.now();
    clearTimeout(session.idleTimer);
    if (session.screen) send(viewer, { type: "screen", ...session.screen });
    if (session.lastFrame) viewer.send(session.lastFrame, { binary: true });
    if (session.state === "READY" || session.state === "DISCONNECTED") this.setState(session, "CONNECTED");

    const signalTypes = new Set(["rtcStart", "rtcStop", "answer", "candidate"]);
    viewer.on("message", (data, isBinary) => {
      if (isBinary) return;
      let message: { type?: string };
      try {
        message = JSON.parse(data.toString()) as { type?: string };
      } catch {
        return; // 壊れたメッセージは捨てる
      }
      // WebRTC の取り決めは、入力とは別に扱う（Agent には渡さない）
      if (message.type && signalTypes.has(message.type)) {
        const signal = message as Record<string, unknown>;
        // 型が合わないものは捨てる（公開 URL からは誰でも送れる。ライブラリは不正な値で例外を投げる）
        const valid =
          (message.type === "answer" && typeof signal.sdp === "string") ||
          (message.type === "candidate" && typeof signal.candidate === "string" && typeof signal.mid === "string") ||
          message.type === "rtcStart" ||
          message.type === "rtcStop";
        if (!valid) return;
        this.onSignal(session, viewer, message as ClientSignal).catch((error: unknown) => {
          console.warn(`[webrtc] シグナルの処理に失敗した: ${error instanceof Error ? error.message : error}`);
        });
        return;
      }
      if (session.state !== "CONNECTED") return;
      session.lastActivity = Date.now();
      session.agent.send(message as InputEvent);
    });
    viewer.on("close", () => {
      this.stopPeer(session, viewer);
      session.viewers.delete(viewer);
      if (this.participants(session) > 0 || session.state !== "CONNECTED") return;
      this.setState(session, "DISCONNECTED");
      // タブを閉じた人の端末は、すぐ空けて待っている人に回す（再読み込みの猶予だけ残す）
      session.idleTimer = setTimeout(() => void this.terminate(session.id, leaveReason), leaveGraceMs);
    });
  }

  /** つないで操作する人の数（見るだけの人を除く） */
  private participants(session: Session): number {
    return session.viewers.size - session.watchers.size;
  }

  /**
   * 見るだけの人（ADR 0022）。画面（JPEG）と状態は受け取るが、入力は捨てる。
   * 操作時刻・状態・終了のタイマーには触らない。WebRTC も使わない（キーフレームの要求などで操作している人に影響しないため）。
   */
  private attachWatcher(session: Session, viewer: WebSocket): void {
    session.viewers.add(viewer);
    session.watchers.add(viewer);
    if (session.screen) send(viewer, { type: "screen", ...session.screen });
    if (session.lastFrame) viewer.send(session.lastFrame, { binary: true });
    viewer.on("message", () => {}); // 何が来ても無視する
    viewer.on("close", () => {
      session.viewers.delete(viewer);
      session.watchers.delete(viewer);
    });
  }

  // MARK: Agent

  private onAgentEvent(session: Session, event: AgentEvent): void {
    // 初期化が終わった合図。終わったセッションの端末でも、ここで枠を空ける（ADR 0014）
    if (event.type === "stopped") {
      this.releaseSlot(session.slot);
      return;
    }
    if (this.finished(session)) return;
    switch (event.type) {
      case "status":
        session.message = event.message;
        this.broadcast(session, { type: "session", state: session.state, message: event.message });
        break;
      case "ready":
        this.setState(session, this.participants(session) > 0 ? "CONNECTED" : "READY", "接続できる");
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
      // WebRTC で映像が流れている閲覧者には、JPEG を送らない
      if (session.peers.get(viewer)?.isConnected()) continue;
      if (viewer.bufferedAmount < maxBufferedBytes) viewer.send(jpeg, { binary: true });
    }
  }

  /** H.264 のフレームを、全部の peer へ流す。 */
  private onVideo(session: Session, frame: Extract<AgentFrame, { kind: "h264" }>): void {
    if (this.finished(session)) return;
    for (const peer of session.peers.values()) peer.sendFrame(frame);
  }

  // MARK: WebRTC

  private async onSignal(session: Session, viewer: WebSocket, signal: ClientSignal): Promise<void> {
    if (this.finished(session)) return;
    if (signal.type === "rtcStart") {
      this.stopPeer(session, viewer);
      let servers: RtcIceServer[];
      try {
        servers = await this.iceServers();
      } catch (error) {
        console.warn(`[webrtc] ICE サーバーを取れなかった: ${error instanceof Error ? error.message : error}`);
        send(viewer, { type: "rtc", state: "failed" });
        return;
      }
      if (this.finished(session) || !session.viewers.has(viewer)) return;
      const peer = this.createPeer(
        {
          onSignal: (event) => send(viewer, event),
          onOpen: () => session.agent.send({ type: "keyframe" }),
          onState: (state) => {
            if (state === "connected") {
              send(viewer, { type: "rtc", state: "connected" });
            } else if (state === "failed") {
              this.stopPeer(session, viewer);
              send(viewer, { type: "rtc", state: "failed" });
              this.resendLastFrame(session, viewer);
            }
          },
        },
        servers,
      );
      session.peers.set(viewer, peer);
      this.updateVideo(session);
      peer.start();
    } else if (signal.type === "rtcStop") {
      this.stopPeer(session, viewer);
      this.resendLastFrame(session, viewer);
    } else {
      try {
        session.peers.get(viewer)?.handleSignal(signal);
      } catch (error) {
        // peer が不正なシグナルで例外を投げても、プロセスを落とさず、この閲覧者だけ JPEG に戻す
        console.warn(`[webrtc] シグナルを処理できなかった: ${error instanceof Error ? error.message : error}`);
        this.stopPeer(session, viewer);
        send(viewer, { type: "rtc", state: "failed" });
        this.resendLastFrame(session, viewer);
      }
    }
  }

  /** JPEG に戻る閲覧者へ、WebRTC の間に更新された最新の画面を送り直す（止まった画面で古い画面が残らないように） */
  private resendLastFrame(session: Session, viewer: WebSocket): void {
    if (session.lastFrame && session.viewers.has(viewer)) viewer.send(session.lastFrame, { binary: true });
  }

  private stopPeer(session: Session, viewer: WebSocket): void {
    const peer = session.peers.get(viewer);
    if (!peer) return;
    session.peers.delete(viewer);
    peer.close();
    this.updateVideo(session);
  }

  /** peer が 1 つでもあれば Agent の H.264 を有効にし、無ければ止める。 */
  private updateVideo(session: Session): void {
    session.agent.send({ type: "video", enabled: session.peers.size > 0 });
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
  private finish(session: Session, state: "TERMINATED" | "FAILED", message?: string): void {
    clearTimeout(session.ttlTimer);
    clearTimeout(session.idleTimer);
    this.setState(session, state, message);
    for (const peer of session.peers.values()) peer.close();
    session.peers.clear();
    for (const viewer of session.viewers) viewer.close(1000, state.toLowerCase());
    session.viewers.clear();
    session.watchers.clear();
    session.lastFrame = undefined;
    // 待っている人がいれば、すぐ確かめる（定期確認を待たない）
    setTimeout(() => this.pump(), 0);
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
