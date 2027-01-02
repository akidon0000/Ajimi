import { existsSync, readFileSync } from "node:fs";
import type { UsageResponse } from "@wis/protocol";
import { writeJson } from "../shared/files.ts";

type Used = { seconds: number; sessions: number };
/** 月（2027-01）ごとの、ログインした人ごとの利用 */
type Stored = Record<string, Record<string, Used>>;

/** 記録を残す月の数。メールアドレスが入るので、古いものは消す */
const keepMonths = 12;

const localMonth = (now: Date) => now.toLocaleDateString("sv").slice(0, 7);

/** ログインした人ごとの、月の利用時間と上限（ADR 0043）。時間を測るのは SessionManager が行う。 */
export class Usage {
  /** 1 人が 1 か月に使える秒数。無ければ制限しない */
  private readonly limitSeconds?: number;
  private readonly file?: string;
  private readonly now: () => Date;
  private readonly months: Stored;
  private dirty = false;

  /** file を省くとメモリだけ（テスト用）。limitMinutes が 0 なら制限しない */
  constructor(options: { file?: string; limitMinutes?: number; now?: () => Date } = {}) {
    this.file = options.file;
    this.limitSeconds = options.limitMinutes ? options.limitMinutes * 60 : undefined;
    this.now = options.now ?? (() => new Date());
    this.months = this.load();
    if (this.file) setInterval(() => this.flush(), 10_000).unref();
  }

  /** 使った時間を足す */
  add(user: string, seconds: number): void {
    this.of(user).seconds += seconds;
    this.dirty = true;
  }

  /** 端末を割り当てた回数を数える */
  countSession(user: string): void {
    this.of(user).sessions++;
    this.dirty = true;
  }

  /** 今月の残りの秒数。制限が無ければ Infinity */
  remaining(user: string): number {
    if (this.limitSeconds === undefined) return Infinity;
    return Math.max(0, this.limitSeconds - (this.months[localMonth(this.now())]?.[user]?.seconds ?? 0));
  }

  /** 新しい月から順に、よく使った人から並べる */
  summary(): UsageResponse {
    const months = Object.entries(this.months)
      .sort(([a], [b]) => b.localeCompare(a))
      .map(([month, users]) => ({
        month,
        users: Object.entries(users)
          .map(([user, used]) => ({ user, seconds: Math.round(used.seconds), sessions: used.sessions }))
          .sort((a, b) => b.seconds - a.seconds),
      }));
    return { limitSeconds: this.limitSeconds, months };
  }

  /** 保存する。止める前にも呼ぶ */
  flush(): void {
    if (!this.file || !this.dirty) return;
    writeJson(this.file, this.months, { secret: true });
    this.dirty = false;
  }

  private of(user: string): Used {
    const month = localMonth(this.now());
    if (!this.months[month]) {
      this.months[month] = {};
      for (const old of Object.keys(this.months).sort().slice(0, -keepMonths)) delete this.months[old];
    }
    return (this.months[month][user] ??= { seconds: 0, sessions: 0 });
  }

  private load(): Stored {
    if (!this.file || !existsSync(this.file)) return {};
    try {
      return JSON.parse(readFileSync(this.file, "utf8")) as Stored;
    } catch {
      console.warn(`警告: ${this.file} を読めなかった。利用時間を最初から数え直す`);
      return {};
    }
  }
}
