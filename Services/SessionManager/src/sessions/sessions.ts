import { randomBytes } from "node:crypto";
import type WebSocket from "ws";
import type { AgentEvent, CreateSessionRequest, JoinRequest, JoinResult, SessionInfo, SessionState } from "@wis/protocol";
import type { Fleet } from "../hosts/fleet.ts";
import { HttpError } from "../shared/errors.ts";
import type { Stats } from "./stats.ts";
import type { Usage } from "./usage.ts";
import { stunOnly, type IceServersProvider } from "./ice.ts";
import { defaultDeviceType, type Lease } from "../hosts/lease.ts";
import { sendEvent, Viewers } from "./viewers.ts";
import { WaitingList, type WaitStatus } from "./waitingList.ts";

/** 誰もつないでいなくなってから、端末を空けるまでの猶予（ミリ秒）。再読み込みで戻れる時間。 */
const leaveGraceMs = 60_000;
/** 起動が終わるのを待つ上限（ミリ秒）。別の Mac への命令が、接続の切れ目で届かなかったときもここで終わる */
const startTimeoutMs = 90_000;
/** 誰もつないでいなくなって終わるときの理由 */
const leaveReason = "参加者がいないためセッション終了";

/** 今月の利用時間を使い切ったときの理由（ADR 0043） */
const usedUpReason = "今月の利用時間を使い切ったためセッション終了";
/** 残りがこの秒数を切ったら、画面に残りを出す */
const noticeSeconds = 300;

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
  viewers: Viewers;
  /** 借りている端末 */
  lease: Lease;
  /** 作ってからの上限（ttlSeconds） */
  ttlTimer?: NodeJS.Timeout;
  /** 起動が終わるのを待つ上限 */
  startTimer?: NodeJS.Timeout;
  /** 参加者が全員抜けてからの上限（idleSeconds） */
  idleTimer?: NodeJS.Timeout;
  /** 最後に操作があった時刻（ミリ秒）。作った、つないだ、操作したときに更新する */
  lastActivity: number;
  /** 利用時間をここまで数えた時刻（ミリ秒）。つないでいる間だけ入る */
  countedAt?: number;
};

/** 終わったセッションを覚えておく数（再読み込みで「終了した」と出せるように） */
const keepFinished = 20;

/** セッションの作成・状態・終了を持つ。1 セッションに 1 台の端末を、Fleet から借りる（ADR 0011、0024）。状態遷移は Docs/server/Architecture.md。 */
export class SessionManager {
  private readonly sessions = new Map<string, Session>();
  private readonly fleet: Fleet;
  /** whenAvailable で待っている人 */
  private availableWaiters: { localOnly: boolean; resolve: () => void }[] = [];
  private readonly waiting: WaitingList;
  private scheduler?: NodeJS.Timeout;

  private readonly publicUrl: () => string;
  private readonly idleSeconds: number;
  private readonly stats?: Stats;
  private readonly usage?: Usage;
  private readonly deviceType: string;
  private readonly iceServers: IceServersProvider;

  constructor(
    fleet: Fleet,
    publicUrl: () => string,
    options: { idleSeconds: number; deviceType?: string; iceServers?: IceServersProvider; stats?: Stats; usage?: Usage },
  ) {
    this.publicUrl = publicUrl;
    this.idleSeconds = options.idleSeconds;
    this.fleet = fleet;
    this.stats = options.stats;
    this.usage = options.usage;
    this.deviceType = options.deviceType ?? defaultDeviceType;
    this.iceServers = options.iceServers ?? stunOnly;
    this.waiting = new WaitingList({
      hasFree: ({ appPath }) => this.fleet.hasFree(appPath !== undefined),
      assign: async ({ appPath, user, visitor }) => {
        const { id } = await this.create({ appPath }, { idleFromStart: true, user });
        this.stats?.use(visitor);
        if (user) this.usage?.countSession(user);
        return id;
      },
    });
    // 定期的に、待機列と空き枠を確かめる（終わった直後の確認は finish で別に行う）
    this.scheduler = setInterval(() => {
      this.expireIdle();
      this.expireUsedUp();
      this.waiting.pump();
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
    this.waiting.pump();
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

    if (this.remaining(request.user) <= 0) throw new HttpError(403, "今月の利用時間を使い切りました。来月の 1 日から、また使えます");

    return this.resultFor(await this.waiting.enter({ appPath: request.appPath, visitor: this.stats?.visit(ip), user: request.user }));
  }

  /** 待機列の人が、自分の順番や割り当てを再確認する。 */
  status(ticket: string): JoinResult {
    return this.resultFor(this.waiting.check(ticket));
  }

  private resultFor({ ticket, ahead, sessionId }: WaitStatus): JoinResult {
    const session = sessionId ? this.sessions.get(sessionId) : undefined;
    if (session) return { kind: "session", session: this.info(session) };
    // 前の人数は、使用中と準備中の端末と、待ち列で前にいる人の合計
    const busy = this.fleet.list().filter((h) => h.connected && !h.paused).flatMap((h) => h.slots).filter((s) => s.state !== "AVAILABLE" && s.state !== "BROKEN").length;
    return { kind: "waiting", ticket, ahead: busy + ahead };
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
      viewers: new Viewers(lease, this.iceServers, {
        onInput: (event) => {
          if (session.state !== "CONNECTED") return;
          session.lastActivity = Date.now();
          lease.input(event);
        },
        onLeave: () => this.onLeave(session),
      }),
      lease,
      lastActivity: Date.now(),
    };
    this.sessions.set(session.id, session);
    this.prune();
    lease.handlers = {
      onEvent: (event) => this.onAgentEvent(session, event),
      onJpeg: (jpeg) => session.viewers.pushFrame(jpeg),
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
   * つないでいる人の操作が idleSeconds 止まったら、終了して端末を初期化する（ADR 0016）。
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

  /** 利用時間を数え、使い切った人のセッションを終える。残りが少ない人には、残りを知らせる（ADR 0043） */
  private expireUsedUp(): void {
    for (const session of this.sessions.values()) {
      if (session.state !== "CONNECTED") continue;
      this.countUsage(session);
      const seconds = this.remaining(session.user);
      if (seconds <= 0) void this.terminate(session.id, usedUpReason);
      else if (seconds <= noticeSeconds) session.viewers.broadcast({ type: "remaining", seconds: Math.ceil(seconds) });
    }
  }

  /** 前に数えた時刻から今までを、使った人の利用時間に足す */
  private countUsage(session: Session): void {
    if (session.countedAt === undefined) return;
    const now = Date.now();
    if (session.user) this.usage?.add(session.user, (now - session.countedAt) / 1000);
    session.countedAt = now;
  }

  /** 今月の残りの秒数。ログインの無い人は数えられないので、制限しない */
  private remaining(user: string | undefined): number {
    return user && this.usage ? this.usage.remaining(user) : Infinity;
  }

  /** 終わったセッションは新しいものから keepFinished 個だけ残す */
  private prune(): void {
    const finished = [...this.sessions.values()].filter((s) => this.finished(s));
    for (const session of finished.slice(0, Math.max(0, finished.length - keepFinished))) this.sessions.delete(session.id);
  }

  // MARK: ブラウザ

  /** ブラウザをつなぐ。watch は見るだけの人で、端末の状態・操作時刻・終了の判断には数えない（ADR 0022）。 */
  attach(session: Session, viewer: WebSocket, watch = false): void {
    sendEvent(viewer, { type: "session", state: session.state, message: session.message });
    if (this.finished(session)) {
      viewer.close(1000, "finished");
      return;
    }
    session.viewers.add(viewer, watch);
    if (watch) return;
    session.lastActivity = Date.now();
    clearTimeout(session.idleTimer);
    if (session.state === "READY" || session.state === "DISCONNECTED") this.setState(session, "CONNECTED");
  }

  private onLeave(session: Session): void {
    if (session.viewers.participants > 0 || this.finished(session)) return;
    if (session.state === "CONNECTED") this.setState(session, "DISCONNECTED");
    // タブを閉じた人の端末は、すぐ空けて待っている人に回す（再読み込みの猶予だけ残す）。起動中に閉じたときも同じ
    clearTimeout(session.idleTimer);
    session.idleTimer = setTimeout(() => void this.terminate(session.id, leaveReason), leaveGraceMs);
  }

  // MARK: Agent

  private onAgentEvent(session: Session, event: AgentEvent): void {
    if (this.finished(session)) return;
    switch (event.type) {
      case "status":
        session.message = event.message;
        session.viewers.broadcast({ type: "session", state: session.state, message: event.message });
        break;
      case "ready":
        // 別の Mac からは、つなぎ直したときにもう一度届く
        if (session.state !== "STARTING") break;
        clearTimeout(session.startTimer);
        this.setState(session, session.viewers.participants > 0 ? "CONNECTED" : "READY", "接続できる");
        break;
      case "screen":
        session.viewers.setScreen({ width: event.width, height: event.height });
        break;
      case "error":
        if (event.fatal) this.finish(session, "FAILED", event.message);
        else session.viewers.broadcast({ type: "error", message: event.message });
        break;
      default:
        break;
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

  /** 終わりの状態にして、タイマーと参加者の接続を片付け、端末を返す */
  private finish(session: Session, state: "TERMINATED" | "FAILED", message?: string): void {
    clearTimeout(session.ttlTimer);
    clearTimeout(session.startTimer);
    clearTimeout(session.idleTimer);
    this.setState(session, state, message);
    session.viewers.close(state.toLowerCase());
    // 終わり方によらず、端末はここで返す。消去と準備が済むと、待っている人に渡る（ADR 0023）
    session.lease.release();
  }

  private setState(session: Session, state: SessionState, message?: string): void {
    this.countUsage(session);
    session.countedAt = state === "CONNECTED" ? Date.now() : undefined;
    session.state = state;
    session.message = message;
    session.viewers.broadcast({ type: "session", state, message });
    console.log(`[session ${session.id.slice(0, 6)}] ${state}${message ? ` — ${message}` : ""}`);
  }
}
