// ビルド済みのアプリを、Mac アプリ（Apps/Mac）に渡す（ADR 0032）。
// Mac アプリはブラウザのログインを使えないので、ログインした人に 1 回だけ使える鍵を出し、それと引き換えに渡す。
import { execFile } from "node:child_process";
import { randomBytes } from "node:crypto";
import { existsSync } from "node:fs";
import { rename, rm } from "node:fs/promises";
import { promisify } from "node:util";

const run = promisify(execFile);
const ttlMs = 5 * 60_000;

export class MacApps {
  private readonly now: () => number;
  private readonly tickets = new Map<string, { path: string; expiresAt: number }>();
  private readonly zipping = new Map<string, Promise<string>>();

  constructor(options: { now?: () => number } = {}) {
    this.now = options.now ?? Date.now;
  }

  issue(path: string): string {
    for (const [token, ticket] of this.tickets) if (ticket.expiresAt < this.now()) this.tickets.delete(token);
    const token = randomBytes(32).toString("base64url");
    this.tickets.set(token, { path, expiresAt: this.now() + ttlMs });
    return token;
  }

  /** 鍵に結びついたアプリの場所。使った鍵は捨てる */
  redeem(token: string): string | undefined {
    const ticket = this.tickets.get(token);
    this.tickets.delete(token);
    return ticket && ticket.expiresAt >= this.now() ? ticket.path : undefined;
  }

  /** アプリの隣に zip を作って使い回す。置き場所ごと消えるので、PR が閉じれば残らない。無ければ undefined */
  async zip(app: string): Promise<string | undefined> {
    if (!existsSync(app)) return undefined;
    const file = `${app}.zip`;
    if (existsSync(file)) return file;
    let work = this.zipping.get(app);
    if (!work) {
      work = this.create(app, file).finally(() => this.zipping.delete(app));
      this.zipping.set(app, work);
    }
    return work;
  }

  private async create(app: string, file: string): Promise<string> {
    const partial = `${file}.partial`;
    await rm(partial, { force: true });
    // 実行の許可とシンボリックリンクを保つため、ditto を使う
    await run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--keepParent", app, partial]);
    await rename(partial, file);
    return file;
  }
}
