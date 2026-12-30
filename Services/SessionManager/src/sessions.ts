import { randomBytes } from "node:crypto";
import type WebSocket from "ws";
import type { AgentEvent, ClientSignal, CreateSessionRequest, InputEvent, JoinRequest, JoinResult, RtcIceServer, ServerEvent, SessionInfo, SessionState } from "@wis/protocol";
import type { Fleet } from "./fleet.ts";
import { HttpError } from "./http.ts";
import type { Stats } from "./stats.ts";
import { stunOnly, type IceServersProvider } from "./ice.ts";
import { LatestFrameSender } from "./latestFrame.ts";
import type { Lease, LeasePeer } from "./lease.ts";
import { defaultDeviceType } from "./localHost.ts";

/** 待機列に入っている人。端末が空いたら、順番に session を割り当てる（ADR 0014）。 */
type Waiter = {
  id: string;
  lastSeen: number;
  /** 割り当て中（端末を起動している最中）。二重に割り当てないための印 */
  assigning: boolean;
  /** PR プレビューなど、特定の .app を起動するときのパス */
  appPath?: string;
  sessionId?: string;
  /** 割り当ての結果。失敗したら error が入り、列からも外す */
  assignment?: Promise<void>;
  error?: string;
  /** 集計用の匿名 ID（Stats.visit が返したもの） */
  visitor?: string;
  user?: string;
};

/** 待っている人が、ページを開いたままで再確認に来なくなったら、この時間で列から外す（ミリ秒） */
const waiterTimeoutMs = 30_000;

/** 誰もつないでいなくなってから、端末を空けるまでの猶予（ミリ秒）。再読み込みで戻れる時間。 */
const leaveGraceMs = 60_000;
/** 起動が終わるのを待つ上限（ミリ秒）。別の Mac への命令が、接続の切れ目で届かなかったときもここで終わる */
const startTimeoutMs = 90_000;
/** 誰もつないでいなくなって終わるときの理由 */
const leaveReason = "参加者がいないためセッション終了";

/** 待機列と空き枠を確かめる間隔（ミリ秒） */
const scheduleIntervalMs = 5_000;

type Session = {
  id: string;
  state: SessionState;
  message?: string;
  /** 起動時に指定された .app のパス（PR プレビューの再接続や自動終了に使う） */
  appPath?: string;
  /** Cloudflare Access でログインした人（ADR 0030） */
  user?: string;
  createdAt: Date;
  viewers: Set<WebSocket>;
  /** 閲覧者ごとの JPEG の送信 */
  frames: Map<WebSocket, LatestFrameSender>;
  /** viewers のうち、見るだけの人（ADR 0022）。端末の状態・操作時刻・終了の判断には数えない */
  watchers: Set<WebSocket>;
  /** WebRTC の閲覧者ごとの接続（閲覧者の WebSocket が鍵。ADR 0021） */
  peers: Map<WebSocket, LeasePeer>;
  /** 借りている端末 */
  lease: Lease;
  /** JPEG を受け取っている最中か。WebRTC の映像が全員に流れている間は止める */
  jpeg: boolean;
  screen?: { width: number; height: number };
  lastFrame?: Buffer;
  /** 作ってからの上限（ttlSeconds） */
  ttlTimer?: NodeJS.Timeout;
  /** 起動が終わるのを待つ上限 */
  startTimer?: NodeJS.Timeout;
  /** 参加者が全員抜けてからの上限（idleSeconds） */
  idleTimer?: NodeJS.Timeout;
  /** 最後に操作があった時刻（ミリ秒）。作った、つないだ、操作したときに更新する */
  lastActivity: number;
};

/** 参加者のブラウザから、Agent に渡してよい種類 */
const inputTypes = new Set<string>(["touch", "keyDown", "keyUp", "textInput", "button"] satisfies InputEvent["type"][]);

const send = (viewer: WebSocket, event: ServerEvent) => viewer.send(JSON.stringify(event));

/** 終わったセッションを覚えておく数（再読み込みで「終了した」と出せるように） */
const keepFinished = 20;

/** セッションの作成・状態・終了を持つ。1 セッションに 1 台の端末を、Fleet から借りる（ADR 0011、0024）。状態遷移は Docs/Overview.md。 */
export class SessionManager {
  private readonly sessions = new Map<string, Session>();
  private readonly fleet: Fleet;
  /** whenAvailable で待っている人 */
  private availableWaiters: { localOnly: boolean; resolve: () => void }[] = [];
  /** 待機列。先に来た人から順に並ぶ */
  private readonly waiters: Waiter[] = [];
  private scheduler?: NodeJS.Timeout;

  private readonly publicUrl: () => string;
  private readonly idleSeconds: number;
  private readonly stats?: Stats;
  private readonly deviceType: string;
  private readonly iceServers: IceServersProvider;

  constructor(
    fleet: Fleet,
    publicUrl: () => string,
    options: { idleSeconds: number; deviceType?: string; iceServers?: IceServersProvider; stats?: Stats },
  ) {
    this.publicUrl = publicUrl;
    this.idleSeconds = options.idleSeconds;
    this.fleet = fleet;
    this.stats = options.stats;
    this.deviceType = options.deviceType ?? defaultDeviceType;
    this.iceServers = options.iceServers ?? stunOnly;
    // 定期的に、待機列と空き枠を確かめる（終わった直後の確認は finish で別に行う）
    this.scheduler = setInterval(() => {
      this.expireIdle();
      this.pump();
    }, scheduleIntervalMs);
    this.scheduler.unref();
    // 状態を変えている途中で割り当てが割り込まないよう、あとで確かめる
    fleet.onChange = () => setImmediate(() => this.onFleetChanged());
  }

  /** 貸せる端末ができたら解決する。localOnly なら、この Mac の端末だけを待つ */
  whenAvailable(localOnly = false): Promise<void> {
    if (this.fleet.hasFree(localOnly)) return Promise.resolve();
    return new Promise((resolve) => this.availableWaiters.push({ localOnly, resolve }));
  }

  private onFleetChanged(): void {
    this.pump();
    this.availableWaiters = this.availableWaiters.filter(({ localOnly, resolve }) => {
      if (!this.fleet.hasFree(localOnly)) return true;
      resolve();
      return false;
    });
  }

  list(): SessionInfo[] {
    return [...this.sessions.values()].reverse().map((session) => ({ ...this.info(session), device: session.lease.label, user: session.user }));
  }

  get(id: string): Session | undefined {
    return this.sessions.get(id);
  }

  /**
   * 参加者用。前のセッションがまだ生きていればそれを返す。空いている端末があり、待っている人がいなければすぐ作る。
   * そうでなければ待機列の最後に入れる（ADR 0014）。
   */
  async join(request: JoinRequest & { appPath?: string; user?: string }, ip = ""): Promise<JoinResult> {
    const previous = request.resume ? this.sessions.get(request.resume) : undefined;
    if (previous && !this.finished(previous)) {
      if (request.appPath === undefined || previous.appPath === request.appPath) {
        return { kind: "session", session: this.info(previous) };
      }
      // 自分の前のセッションと別の PR に切り替えたときは、前の端末をすぐ空ける
      void this.terminate(previous.id, "別の PR へ切り替え");
    }

    const waiter: Waiter = {
      id: randomBytes(12).toString("base64url"),
      lastSeen: Date.now(),
      assigning: false,
      appPath: request.appPath,
      visitor: this.stats?.visit(ip),
      user: request.user,
    };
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

  async create(request: CreateSessionRequest, options: { idleFromStart?: boolean; user?: string } = {}): Promise<SessionInfo> {
    // 端末は前もって準備してあるので、違う機種は渡せない
    if (request.deviceType && request.deviceType !== this.deviceType) throw new HttpError(400, `機種は ${this.deviceType} だけ使える`);
    // .app のパスはこの Mac のものなので、ほかの Mac には渡さない
    const lease = this.fleet.acquire(request.appPath !== undefined);
    if (!lease) throw new HttpError(503, "空いている端末がない（使用中か準備中）。しばらくしてからもう一度開く");
    const session: Session = {
      id: randomBytes(16).toString("base64url"),
      state: "CREATED",
      appPath: request.appPath,
      user: options.user,
      createdAt: new Date(),
      viewers: new Set(),
      frames: new Map(),
      watchers: new Set(),
      peers: new Map(),
      lease,
      jpeg: false,
      lastActivity: Date.now(),
    };
    this.sessions.set(session.id, session);
    this.prune();
    lease.handlers = {
      onEvent: (event) => this.onAgentEvent(session, event),
      onJpeg: (jpeg) => this.onFrame(session, jpeg),
      onLost: (message) => {
        if (!this.finished(session)) this.finish(session, "FAILED", message);
      },
    };
    this.setState(session, "STARTING", "アプリを起動している");
    lease.start({ appPath: request.appPath, bundleId: request.bundleId });
    session.startTimer = setTimeout(() => this.finish(session, "FAILED", "起動が時間内に終わらなかった"), startTimeoutMs);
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
    this.finish(session, "TERMINATED", reason);
    return true;
  }

  /** 指定した .app を使っているセッションをすべて終わらせる（PR が閉じたときなど）。 */
  terminateByAppPath(appPath: string, reason?: string): number {
    let ended = 0;
    for (const session of this.sessions.values()) {
      if (!this.finished(session) && session.appPath === appPath) {
        this.finish(session, "TERMINATED", reason);
        ended++;
      }
    }
    return ended;
  }

  /** プロセスを止めるとき。端末はそのまま残す。次に起動したときに消去する。 */
  shutdown(): void {
    if (this.scheduler) clearInterval(this.scheduler);
    // 先に止めて、返却された端末の準備が始まらないようにする
    this.fleet.shutdown();
    for (const session of this.sessions.values()) {
      if (!this.finished(session)) this.finish(session, "TERMINATED", "サーバー停止のためセッション終了");
    }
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

  /** 待機列を確かめて、空いている端末を順番に割り当てる。 */
  private pump(): void {
    this.expireWaiters();
    for (const waiter of this.waiters) {
      if (waiter.assigning || waiter.sessionId) continue;
      if (!this.fleet.hasFree(waiter.appPath !== undefined)) continue;
      waiter.assigning = true;
      waiter.assignment = this.create({ appPath: waiter.appPath }, { idleFromStart: true, user: waiter.user }).then(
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
    // 前の人数は、使用中と準備中の端末と、待ち列で前にいる人の合計
    const busy = this.fleet.list().filter((h) => h.connected && !h.paused).flatMap((h) => h.slots).filter((s) => s.state !== "AVAILABLE" && s.state !== "BROKEN").length;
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
    this.showLatest(session, viewer);
    if (session.state === "READY" || session.state === "DISCONNECTED") this.setState(session, "CONNECTED");

    const signalTypes = new Set(["rtcStart", "rtcStop", "answer", "candidate"]);
    viewer.on("message", (data, isBinary) => {
      if (isBinary) return;
      let message: { type?: string } | null;
      try {
        message = JSON.parse(data.toString()) as { type?: string } | null;
      } catch {
        return; // 壊れたメッセージは捨てる
      }
      if (!message) return;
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
      // 操作だけを渡す。Agent は端末を消す命令（prepare）なども受けるので、知らない種類は通さない
      if (session.state !== "CONNECTED" || !inputTypes.has(message.type ?? "")) return;
      session.lastActivity = Date.now();
      session.lease.input(message as InputEvent);
    });
    viewer.on("close", () => {
      this.stopPeer(session, viewer);
      this.stopJpeg(session, viewer);
      session.viewers.delete(viewer);
      this.updateJpeg(session);
      if (this.participants(session) > 0 || this.finished(session)) return;
      if (session.state === "CONNECTED") this.setState(session, "DISCONNECTED");
      // タブを閉じた人の端末は、すぐ空けて待っている人に回す（再読み込みの猶予だけ残す）。起動中に閉じたときも同じ
      clearTimeout(session.idleTimer);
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
    this.showLatest(session, viewer);
    viewer.on("message", () => {}); // 何が来ても無視する
    viewer.on("close", () => {
      this.stopJpeg(session, viewer);
      session.viewers.delete(viewer);
      session.watchers.delete(viewer);
      this.updateJpeg(session);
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
        // 別の Mac からは、つなぎ直したときにもう一度届く
        if (session.state !== "STARTING") break;
        clearTimeout(session.startTimer);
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
      if (!session.peers.get(viewer)?.isConnected()) this.sendJpeg(session, viewer, jpeg);
    }
  }

  private sendJpeg(session: Session, viewer: WebSocket, jpeg: Buffer): void {
    let sender = session.frames.get(viewer);
    if (!sender) {
      sender = new LatestFrameSender({ buffered: () => viewer.bufferedAmount, send: (frame) => viewer.send(frame, { binary: true }) });
      session.frames.set(viewer, sender);
    }
    sender.push(jpeg);
  }

  private stopJpeg(session: Session, viewer: WebSocket): void {
    session.frames.get(viewer)?.cancel();
    session.frames.delete(viewer);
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
      const peer = session.lease.openPeer(
        {
          onSignal: (event) => send(viewer, event),
          onState: (state) => {
            if (state === "failed") session.peers.delete(viewer);
            send(viewer, { type: "rtc", state });
            if (state === "failed") this.showLatest(session, viewer);
            else {
              this.stopJpeg(session, viewer);
              this.updateJpeg(session);
            }
          },
        },
        servers,
      );
      session.peers.set(viewer, peer);
    } else if (signal.type === "rtcStop") {
      this.stopPeer(session, viewer);
      this.showLatest(session, viewer);
    } else {
      session.peers.get(viewer)?.handleSignal(signal);
    }
  }

  /** JPEG で見る閲覧者へ、最新の画面を送る（止まった画面で、古い画面や黒い画面が残らないように） */
  private showLatest(session: Session, viewer: WebSocket): void {
    if (!session.viewers.has(viewer)) return;
    // 止めていたときは、再開すると最新の 1 枚が届く
    if (!session.jpeg) this.updateJpeg(session);
    else if (session.lastFrame) this.sendJpeg(session, viewer, session.lastFrame);
  }

  /** WebRTC の映像が流れていない閲覧者がいる間だけ、JPEG を受け取る */
  private updateJpeg(session: Session): void {
    if (this.finished(session)) return;
    session.jpeg = [...session.viewers].some((viewer) => !session.peers.get(viewer)?.isConnected());
    session.lease.setJpeg(session.jpeg);
  }

  private stopPeer(session: Session, viewer: WebSocket): void {
    const peer = session.peers.get(viewer);
    if (!peer) return;
    session.peers.delete(viewer);
    peer.close();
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

  /** 終わりの状態にして、タイマーと参加者の接続を片付け、端末を返す */
  private finish(session: Session, state: "TERMINATED" | "FAILED", message?: string): void {
    clearTimeout(session.ttlTimer);
    clearTimeout(session.startTimer);
    clearTimeout(session.idleTimer);
    this.setState(session, state, message);
    for (const peer of session.peers.values()) peer.close();
    session.peers.clear();
    for (const viewer of [...session.frames.keys()]) this.stopJpeg(session, viewer);
    for (const viewer of session.viewers) viewer.close(1000, state.toLowerCase());
    session.viewers.clear();
    session.watchers.clear();
    session.lastFrame = undefined;
    // 終わり方によらず、端末はここで返す。消去と準備が済むと、待っている人に渡る（ADR 0023）
    session.lease.release();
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
