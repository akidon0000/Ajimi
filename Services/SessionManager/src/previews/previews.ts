// 開いている PR ごとに、ビルドしたアプリを置いておく（ADR 0028）。
// 端末は持たない。PR が 100 件あっても、増えるのはディスクの上のアプリだけにする。

import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import type { PrPreviewState } from "@wis/protocol";
import { BuildError, messageOf } from "../shared/errors.ts";
import type { PullRequest } from "../github/pullRequests.ts";
import { placeApp } from "../shared/files.ts";

export type Preview = PullRequest & {
  /** waiting: 順番待ち、asleep: 上限を超えたので置いていない。開こうとするとビルドする */
  state: PrPreviewState;
  /** 置いてあるアプリ。作り直している間は、前のコミットのもの */
  path?: string;
  builtSha?: string;
  /** ビルドしたコミットの件名 */
  builtSubject?: string;
  builtAt?: string;
  error?: string;
  /** ビルドできなかったコミットの件名。取得できなかったときは無い */
  failedSubject?: string;
};

export type PreviewsOptions = {
  directory: string;
  /** 開いている PR の全部。取れなかったら投げる（一部だけを返さない。返すと、残りを閉じたとみなして消してしまう） */
  list: () => Promise<PullRequest[]>;
  build: (pr: PullRequest) => Promise<{ path: string; commit: string; subject?: string }>;
  /** 置いておく数の上限 */
  keep?: number;
  onChanged?: (preview: Preview) => void;
  onRemoved?: (preview: Preview) => void;
};

type Entry = Preview & { /** 開こうとした時刻。上限から外す順と、ビルドの順に使う */ requestedAt?: number };
type Stored = { sha: string; subject?: string; builtAt: string };

export class Previews {
  private readonly entries = new Map<number, Entry>();
  private readonly options: PreviewsOptions;
  private readonly keep: number;
  private working?: Promise<void>;

  constructor(options: PreviewsOptions) {
    this.options = options;
    this.keep = options.keep ?? 100;
    mkdirSync(options.directory, { recursive: true });
  }

  get(number: number): Preview | undefined {
    return this.entries.get(number);
  }

  /** 最近更新された順 */
  all(): Preview[] {
    return [...this.entries.values()].sort(newestFirst);
  }

  /** GitHub の一覧に合わせる。一覧から消えた PR（マージ、クローズ）は、置いてあるアプリごと消す */
  async sync(): Promise<void> {
    const open = await this.options.list();
    const numbers = new Set(open.map((pr) => pr.number));
    for (const entry of [...this.entries.values()]) if (!numbers.has(entry.number)) this.remove(entry);
    // 止まっている間に閉じた PR の残り
    for (const name of readdirSync(this.options.directory)) if (!numbers.has(Number(name))) rmSync(join(this.options.directory, name), { recursive: true, force: true });

    for (const pr of open) {
      this.applyPullRequest(pr);
    }
    this.fit();
    this.work();
  }

  /** Webhook から届いた開いている PR 1 件を即座に反映し、ビルドを始める（ADR 0029） */
  upsert(pr: PullRequest): void {
    this.applyPullRequest(pr);
    this.fit();
    this.work();
  }

  /** Webhook で閉じたと知らされた PR を即座に消す */
  close(number: number): void {
    const entry = this.entries.get(number);
    if (entry) this.remove(entry);
    else rmSync(this.folder(number), { recursive: true, force: true });
  }

  /** 失敗した PR（または休止中の PR）をもう一度ビルド待ちに戻す */
  retry(number: number): Preview | undefined {
    const entry = this.entries.get(number);
    if (!entry) return undefined;
    entry.requestedAt = Date.now();
    if (entry.state === "failed" || entry.state === "asleep") {
      this.change(entry, { state: "waiting", error: undefined });
    }
    this.fit();
    this.work();
    return entry;
  }

  /** 指定したコミット SHA の PR をすべて再ビルド待ちに戻す（GitHub の Check Run 再実行用） */
  retryBySha(sha: string): number[] {
    const matched: number[] = [];
    for (const entry of this.entries.values()) {
      if (entry.sha === sha) {
        this.retry(entry.number);
        matched.push(entry.number);
      }
    }
    return matched;
  }

  private applyPullRequest(pr: PullRequest): void {
    const entry = this.entries.get(pr.number);
    if (!entry) {
      const stored = this.stored(pr.number);
      const state: PrPreviewState = stored?.builtSha === pr.sha ? "ready" : "waiting";
      const created: Entry = { ...pr, ...stored, state };
      this.entries.set(pr.number, created);
      if (state === "waiting") this.options.onChanged?.(created);
      return;
    }
    const pushed = entry.sha !== pr.sha;
    Object.assign(entry, pr);
    if (pushed && entry.state !== "building") this.change(entry, { state: "waiting", error: undefined });
  }

  /** この PR を開こうとしている。まだ置いていなければ、先にビルドする */
  request(number: number): Preview | undefined {
    const entry = this.entries.get(number);
    if (!entry) return undefined;
    entry.requestedAt = Date.now();
    if (entry.state === "asleep") this.change(entry, { state: "waiting" });
    this.fit();
    this.work();
    return entry;
  }

  /** ビルドが全部終わるまで待つ */
  async idle(): Promise<void> {
    while (this.working) await this.working;
  }

  private work(): void {
    this.working ??= this.drain();
  }

  /** ビルドは 1 つずつ。並べると、どれも遅くなり、Mac も使えなくなる */
  private async drain(): Promise<void> {
    // working に入ってから始める。始めた直後に呼ばれた work() が、2 本目を始めないようにする
    await Promise.resolve();
    for (let entry = this.next(); entry; entry = this.next()) await this.build(entry);
    this.working = undefined;
  }

  private next(): Entry | undefined {
    const waiting = [...this.entries.values()].filter((entry) => entry.state === "waiting");
    return waiting.sort((a, b) => (b.requestedAt ?? 0) - (a.requestedAt ?? 0) || newestFirst(a, b))[0];
  }

  private async build(entry: Entry): Promise<void> {
    const pr: PullRequest = { number: entry.number, title: entry.title, branch: entry.branch, sha: entry.sha, updatedAt: entry.updatedAt };
    this.change(entry, { state: "building", error: undefined });
    let result: Partial<Entry>;
    try {
      const { path, commit, subject } = await this.options.build(pr);
      // 待っている間にマージされたら、置かない
      if (this.entries.get(entry.number) !== entry) return;
      result = { ...this.store(entry.number, path, commit, subject), state: "ready" };
    } catch (error) {
      result = { state: "failed", error: messageOf(error), failedSubject: error instanceof BuildError ? error.subject : undefined };
    }
    if (this.entries.get(entry.number) !== entry) return;
    // ビルドの間に push された。取ってきたコミットが最新なら、そのままでよい
    if (entry.sha !== pr.sha && entry.sha !== result.builtSha) result = { ...result, state: "waiting", error: undefined };
    this.change(entry, result);
  }

  /** 置く数を上限までにする。最近開いたもの、次に最近更新されたものを残す */
  private fit(): void {
    const ranked = [...this.entries.values()].sort((a, b) => (b.requestedAt ?? 0) - (a.requestedAt ?? 0) || newestFirst(a, b));
    for (const [index, entry] of ranked.entries()) {
      if (index < this.keep) {
        if (entry.state === "asleep") this.change(entry, { state: "waiting" });
      } else if (entry.state === "ready" || entry.state === "waiting") {
        rmSync(this.folder(entry.number), { recursive: true, force: true });
        this.change(entry, { state: "asleep", path: undefined, builtSha: undefined, builtSubject: undefined, builtAt: undefined });
      }
    }
  }

  /** 置いて、前のビルドを消す */
  private store(number: number, app: string, commit: string, subject?: string): Pick<Entry, "path" | "builtSha" | "builtSubject" | "builtAt"> {
    const folder = this.folder(number);
    const builtAt = new Date().toISOString();
    const path = placeApp(app, join(folder, commit), { name: "preview.json", value: { sha: commit, subject, builtAt } satisfies Stored });
    for (const name of readdirSync(folder)) if (name !== commit) rmSync(join(folder, name), { recursive: true, force: true });
    return { path, builtSha: commit, builtSubject: subject, builtAt };
  }

  private stored(number: number): Pick<Entry, "path" | "builtSha" | "builtSubject" | "builtAt"> | undefined {
    const folder = this.folder(number);
    if (!existsSync(folder)) return undefined;
    for (const commit of readdirSync(folder)) {
      const file = join(folder, commit, "preview.json");
      const app = !commit.endsWith(".partial") && existsSync(file) ? readdirSync(join(folder, commit)).find((name) => name.endsWith(".app")) : undefined;
      if (!app) continue;
      const { sha, subject, builtAt } = JSON.parse(readFileSync(file, "utf8")) as Stored;
      return { path: join(folder, commit, app), builtSha: sha, builtSubject: subject, builtAt };
    }
    return undefined;
  }

  private remove(entry: Entry): void {
    this.entries.delete(entry.number);
    rmSync(this.folder(entry.number), { recursive: true, force: true });
    this.options.onRemoved?.(entry);
  }

  private change(entry: Entry, change: Partial<Entry>): void {
    Object.assign(entry, change);
    this.options.onChanged?.(entry);
  }

  private folder(number: number): string {
    return join(this.options.directory, String(number));
  }
}

const newestFirst = (a: PullRequest, b: PullRequest) => b.updatedAt.localeCompare(a.updatedAt) || b.number - a.number;
