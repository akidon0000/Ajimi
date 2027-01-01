import { randomBytes } from "node:crypto";
import { HttpError, publicMessageOf } from "../shared/errors.ts";

/** 待っている人が頼んだもの */
export type WaitRequest = {
  /** PR プレビューなど、特定の .app を起動するときのパス */
  appPath?: string;
  /** 集計用の匿名 ID（Stats.visit が返したもの） */
  visitor?: string;
  user?: string;
};

/** 待機列に入っている人。端末が空いたら、順番にセッションを割り当てる（ADR 0014）。 */
type Waiter = WaitRequest & {
  ticket: string;
  lastSeen: number;
  /** 割り当て中（端末を起動している最中）。二重に割り当てないための印 */
  assigning: boolean;
  sessionId?: string;
  /** 割り当ての結果。失敗したら error が入り、列からも外す */
  assignment?: Promise<void>;
  error?: string;
};

/** 待っている人の今の状態。ahead は、列の中で前にいる人の数 */
export type WaitStatus = { ticket: string; ahead: number; sessionId?: string };

/** 待っている人が、ページを開いたままで再確認に来なくなったら、この時間で列から外す（ミリ秒） */
const waiterTimeoutMs = 30_000;

/** 端末を待つ人の列（ADR 0014）。空きの有無とセッションの作り方は、使う側が渡す。 */
export class WaitingList {
  /** 先に来た人から順に並ぶ */
  private readonly waiters: Waiter[] = [];
  private readonly hasFree: (request: WaitRequest) => boolean;
  /** セッションを作って、その ID を返す */
  private readonly assign: (request: WaitRequest) => Promise<string>;

  constructor(options: { hasFree: (request: WaitRequest) => boolean; assign: (request: WaitRequest) => Promise<string> }) {
    this.hasFree = options.hasFree;
    this.assign = options.assign;
  }

  /** 列の最後に入れる。空いていてすぐ割り当てられるときは、起動を待ってから返す（待ち時間を見せない）。 */
  async enter(request: WaitRequest): Promise<WaitStatus> {
    const waiter: Waiter = { ...request, ticket: randomBytes(12).toString("base64url"), lastSeen: Date.now(), assigning: false };
    this.waiters.push(waiter);
    this.pump();
    if (waiter.assignment) await waiter.assignment;
    if (waiter.error) throw new HttpError(503, waiter.error);
    return this.statusOf(waiter);
  }

  /** 自分の順番や割り当てを再確認する。来なくなった人は外れる。 */
  check(ticket: string): WaitStatus {
    this.expire();
    const waiter = this.waiters.find((w) => w.ticket === ticket);
    if (!waiter) throw new HttpError(404, "待機列に居ない（時間切れ）。もう一度開く");
    waiter.lastSeen = Date.now();
    return this.statusOf(waiter);
  }

  /** 空いている端末を、順番に割り当てる。 */
  pump(): void {
    this.expire();
    for (const waiter of this.waiters) {
      if (waiter.assigning || waiter.sessionId) continue;
      if (!this.hasFree(waiter)) continue;
      waiter.assigning = true;
      waiter.assignment = this.assign(waiter).then(
        (sessionId) => {
          waiter.sessionId = sessionId;
          waiter.assigning = false;
        },
        (error: unknown) => {
          // 起動できなかったら、この人は列から外す（次の人の割り当てを止めないため）
          waiter.error = publicMessageOf(error, "待機列");
          waiter.assigning = false;
          const index = this.waiters.indexOf(waiter);
          if (index >= 0) this.waiters.splice(index, 1);
          console.warn(`[待機] 割り当てられなかった: ${waiter.error}`);
        },
      );
    }
  }

  private statusOf(waiter: Waiter): WaitStatus {
    const ahead = this.waiters.filter((w) => !w.sessionId && !w.assigning).indexOf(waiter);
    return { ticket: waiter.ticket, ahead: Math.max(0, ahead), sessionId: waiter.sessionId };
  }

  /** 再確認に来なくなった人を外す。割り当て中の人は、終わるまで残す。 */
  private expire(): void {
    const now = Date.now();
    for (let i = this.waiters.length - 1; i >= 0; i--) {
      const waiter = this.waiters[i]!;
      if (!waiter.assigning && now - waiter.lastSeen > waiterTimeoutMs) this.waiters.splice(i, 1);
    }
  }
}
