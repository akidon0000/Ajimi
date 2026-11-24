import { createHash, randomBytes } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import type { StatsDay, StatsResponse } from "@wis/protocol";

type Stored = {
  /** IP をハッシュにするときの秘密。ファイルの外には出さない */
  secret: string;
  days: Record<string, StatsDay>;
  /** 今日のユニーク判定用のハッシュ。日が替わったら捨てる（過去の日は人数だけ残す） */
  today: { date: string; visitors: string[]; users: string[] };
};

const localDate = (now: Date) => now.toLocaleDateString("sv");
const emptyDay = (): StatsDay => ({ visits: 0, uniqueVisitors: 0, sessions: 0, uniqueUsers: 0 });

/**
 * アクセス数の集計（ADR 0021）。「訪問」は /api/join に新しく来た回数、「利用」は端末を割り当てられた回数。
 * 同じ人の重複は、IP を日替わりでハッシュにして除く。IP そのものは保存しない。
 */
export class Stats {
  private readonly file?: string;
  private readonly now: () => Date;
  private data: Stored;
  private dirty = false;

  /** file を省くとメモリだけ（テスト用） */
  constructor(file?: string, now: () => Date = () => new Date()) {
    this.file = file;
    this.now = now;
    this.data = this.load() ?? { secret: randomBytes(16).toString("hex"), days: {}, today: { date: localDate(now()), visitors: [], users: [] } };
    if (this.file) setInterval(() => this.flush(), 10_000).unref();
  }

  /** 新しい訪問を数える。戻り値は同じ人を指す匿名 ID（後で use に渡す） */
  visit(ip: string): string {
    const day = this.day();
    const id = createHash("sha256").update(`${this.data.secret}:${this.data.today.date}:${ip}`).digest("hex").slice(0, 16);
    day.visits++;
    if (!this.data.today.visitors.includes(id)) {
      this.data.today.visitors.push(id);
      day.uniqueVisitors++;
    }
    this.dirty = true;
    return id;
  }

  /** 端末を割り当てた回数を数える */
  use(visitorId: string | undefined): void {
    const day = this.day();
    day.sessions++;
    if (visitorId && !this.data.today.users.includes(visitorId)) {
      this.data.today.users.push(visitorId);
      day.uniqueUsers++;
    }
    this.dirty = true;
  }

  summary(): StatsResponse {
    this.day();
    const days = Object.entries(this.data.days)
      .map(([date, value]) => ({ date, ...value }))
      .sort((a, b) => b.date.localeCompare(a.date));
    const total = days.reduce(
      (sum, d) => ({
        visits: sum.visits + d.visits,
        uniqueVisitors: sum.uniqueVisitors + d.uniqueVisitors,
        sessions: sum.sessions + d.sessions,
        uniqueUsers: sum.uniqueUsers + d.uniqueUsers,
      }),
      emptyDay(),
    );
    return { total, days };
  }

  /** 保存する。止める前にも呼ぶ */
  flush(): void {
    if (!this.file || !this.dirty) return;
    mkdirSync(dirname(this.file), { recursive: true });
    const temporary = `${this.file}.tmp`;
    writeFileSync(temporary, JSON.stringify(this.data));
    renameSync(temporary, this.file);
    this.dirty = false;
  }

  /** 今日の分を返す。日が替わっていたら、ユニーク判定用のハッシュを捨てる */
  private day(): StatsDay {
    const date = localDate(this.now());
    if (this.data.today.date !== date) {
      this.data.today = { date, visitors: [], users: [] };
      this.dirty = true;
    }
    return (this.data.days[date] ??= emptyDay());
  }

  private load(): Stored | undefined {
    if (!this.file || !existsSync(this.file)) return undefined;
    try {
      return JSON.parse(readFileSync(this.file, "utf8")) as Stored;
    } catch {
      console.warn(`警告: ${this.file} を読めなかった。集計を最初からやり直す`);
      return undefined;
    }
  }
}
