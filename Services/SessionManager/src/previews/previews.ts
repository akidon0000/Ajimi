// 開いている PR ごとに、GitHub Actions がビルドしたアプリを置いておく（ADR 0028、0039）。
// 端末は持たない。PR が 100 件あっても、増えるのはディスクの上のアプリだけにする。

import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import type { PrPreviewState } from "@wis/protocol";
import { messageOf } from "../shared/errors.ts";
import type { Build } from "../github/builds.ts";
import type { PullRequest } from "../github/pullRequests.ts";
import { placeApp } from "../shared/files.ts";

export type Preview = PullRequest & {
  state: PrPreviewState;
  /** 置いてあるアプリ。ビルドし直している間は、前のもの */
  path?: string;
  builtSha?: string;
  /** ビルドしたコミットの件名 */
  builtSubject?: string;
  /** GitHub の成果物が消える日時。過ぎたら、ここに置いたアプリも消す */
  expiresAt?: string;
  /** 先頭のコミットの、GitHub Actions の画面 */
  buildUrl?: string;
  error?: string;
  /** ビルドできなかったコミットの件名 */
  failedSubject?: string;
};

export type PreviewsOptions = {
  directory: string;
  /** 開いている PR の全部。取れなかったら投げる（一部だけを返さない。返すと、残りを閉じたとみなして消してしまう） */
  list: () => Promise<PullRequest[]>;
  /** GitHub Actions でのビルドを探す関数を返す */
  builds: () => Promise<(pr: PullRequest) => Build>;
  /** 成果物を受け取り、中のアプリを use に渡す。アプリが入っていなければ UnusableBuildError を投げる */
  receive: (artifactId: number, use: (app: string) => void) => Promise<void>;
  /** 置いておく数の上限 */
  keep?: number;
  now?: () => number;
  onChanged?: (preview: Preview) => void;
  onRemoved?: (preview: Preview) => void;
};

/** 受け取れたが、アプリとして使えない。受け取り直しても同じなので、次のビルドまで試さない */
export class UnusableBuildError extends Error {}

type Artifact = { id: number; sha: string; subject?: string; expiresAt: string };
type Entry = Preview & {
  /** 開こうとした時刻。上限から外す順と、受け取る順に使う */
  requestedAt?: number;
  /** 置いてあるアプリの成果物 */
  artifactId?: number;
  /** これから受け取る成果物 */
  target?: Artifact;
  /** 使えなかった成果物 */
  unusableId?: number;
};
type Stored = { sha: string; subject?: string; artifactId?: number; expiresAt?: string };

const noApp: Partial<Entry> = { path: undefined, builtSha: undefined, builtSubject: undefined, artifactId: undefined, expiresAt: undefined };

export class Previews {
  private readonly entries = new Map<number, Entry>();
  private readonly options: PreviewsOptions;
  private readonly keep: number;
  private readonly now: () => number;
  private working?: Promise<void>;

  constructor(options: PreviewsOptions) {
    this.options = options;
    this.keep = options.keep ?? 100;
    this.now = options.now ?? Date.now;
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
    for (const pr of open) this.applyPullRequest(pr);

    const find = await this.options.builds();
    for (const entry of this.entries.values()) this.applyBuild(entry, find(entry));
    this.fit();
    this.work();
  }

  /** Webhook から届いた開いている PR 1 件を即座に反映する（ADR 0029）。ビルドは、次の sync で見つける */
  upsert(pr: PullRequest): void {
    this.applyPullRequest(pr);
  }

  /** Webhook で閉じたと知らされた PR を即座に消す */
  close(number: number): void {
    const entry = this.entries.get(number);
    if (entry) this.remove(entry);
    else rmSync(this.folder(number), { recursive: true, force: true });
  }

  /** この PR を開こうとしている。置いていなければ、先に受け取る */
  request(number: number): Preview | undefined {
    const entry = this.entries.get(number);
    if (!entry) return undefined;
    entry.requestedAt = this.now();
    this.fit();
    this.work();
    return entry;
  }

  /** 受け取りが全部終わるまで待つ */
  async idle(): Promise<void> {
    while (this.working) await this.working;
  }

  private applyPullRequest(pr: PullRequest): void {
    const entry = this.entries.get(pr.number);
    if (!entry) {
      const stored = this.stored(pr.number);
      this.entries.set(pr.number, { ...pr, ...stored, state: stored?.builtSha === pr.sha ? "ready" : "waiting" });
      return;
    }
    const pushed = entry.sha !== pr.sha;
    Object.assign(entry, pr);
    if (pushed) this.change(entry, { state: "waiting", error: undefined, failedSubject: undefined, target: undefined, buildUrl: undefined });
  }

  private applyBuild(entry: Entry, build: Build): void {
    const buildUrl = build.url ?? entry.buildUrl;
    const isPast = (expiresAt: string) => Date.parse(expiresAt) <= this.now();
    const artifact = build.artifact;

    if (build.state === "building") {
      this.change(entry, { state: "building", buildUrl, target: undefined, error: undefined, failedSubject: undefined });
    } else if (artifact && !artifact.expired && !isPast(artifact.expiresAt) && artifact.id !== entry.unusableId) {
      if (entry.artifactId === artifact.id && entry.path) this.change(entry, { state: "ready", buildUrl, expiresAt: artifact.expiresAt, error: undefined });
      else if (entry.state === "asleep") Object.assign(entry, { target: this.targetOf(entry, artifact, build), buildUrl });
      else this.change(entry, { state: "building", buildUrl, target: this.targetOf(entry, artifact, build), error: undefined });
    } else if (build.state === "failed") {
      this.change(entry, { state: "failed", buildUrl, error: "GitHub Actions でのビルドに失敗しました", failedSubject: build.subject });
    } else if (artifact ? artifact.id !== entry.unusableId : entry.builtSha === entry.sha && entry.expiresAt && isPast(entry.expiresAt)) {
      rmSync(this.folder(entry.number), { recursive: true, force: true });
      const expired = artifact ? { builtSha: entry.sha, builtSubject: build.subject ?? entry.builtSubject, expiresAt: artifact.expiresAt } : {};
      this.change(entry, { ...expired, state: "expired", path: undefined, artifactId: undefined, target: undefined, buildUrl });
    } else if (build.state === "succeeded" && !artifact && entry.builtSha !== entry.sha) {
      this.change(entry, { state: "failed", buildUrl, error: "GitHub Actions は終わりましたが、アプリ（ajimi-app）がありません", failedSubject: build.subject });
    }
  }

  private targetOf(entry: Entry, artifact: NonNullable<Build["artifact"]>, build: Build): Artifact {
    return { id: artifact.id, expiresAt: artifact.expiresAt, sha: entry.sha, subject: build.subject };
  }

  private work(): void {
    this.working ??= this.drain();
  }

  /** 受け取りは 1 つずつ */
  private async drain(): Promise<void> {
    // working に入ってから始める。始めた直後に呼ばれた work() が、2 本目を始めないようにする
    await Promise.resolve();
    for (let entry = this.next(); entry; entry = this.next()) await this.receive(entry, entry.target!);
    this.working = undefined;
  }

  private next(): Entry | undefined {
    return [...this.entries.values()].filter((entry) => entry.target && entry.state === "building").sort(byRequest)[0];
  }

  private async receive(entry: Entry, target: Artifact): Promise<void> {
    // 待っている間に閉じた、push された、ビルドし直したときは、置かない
    const isCurrent = () => this.entries.get(entry.number) === entry && entry.target?.id === target.id;
    try {
      await this.options.receive(target.id, (app) => {
        if (isCurrent()) this.change(entry, { ...this.store(entry.number, app, target), state: "ready", target: undefined });
      });
    } catch (error) {
      if (!isCurrent()) return;
      if (error instanceof UnusableBuildError) {
        this.change(entry, { state: "failed", error: error.message, failedSubject: target.subject, unusableId: target.id, target: undefined });
      } else {
        // 通信の失敗は、次の sync で受け取り直す
        console.warn(`[pr #${entry.number}] ビルドを受け取れなかった: ${messageOf(error)}`);
        entry.target = undefined;
      }
    }
  }

  /** 置く数を上限までにする。最近開いたもの、次に最近更新されたものを残す */
  private fit(): void {
    for (const [index, entry] of [...this.entries.values()].sort(byRequest).entries()) {
      if (index < this.keep) {
        if (entry.state === "asleep") this.change(entry, { state: entry.target ? "building" : "waiting" });
      } else if (entry.state === "ready" || (entry.state === "building" && entry.target)) {
        rmSync(this.folder(entry.number), { recursive: true, force: true });
        this.change(entry, { ...noApp, state: "asleep" });
      }
    }
  }

  /** 置いて、前のビルドを消す */
  private store(number: number, app: string, { id, sha, subject, expiresAt }: Artifact): Partial<Entry> {
    const folder = this.folder(number);
    const name = String(id);
    const path = placeApp(app, join(folder, name), { name: "preview.json", value: { sha, subject, artifactId: id, expiresAt } satisfies Stored });
    for (const other of readdirSync(folder)) if (other !== name) rmSync(join(folder, other), { recursive: true, force: true });
    return { path, builtSha: sha, builtSubject: subject, artifactId: id, expiresAt };
  }

  private stored(number: number): Partial<Entry> | undefined {
    const folder = this.folder(number);
    if (!existsSync(folder)) return undefined;
    for (const name of readdirSync(folder)) {
      const file = join(folder, name, "preview.json");
      const app = !name.endsWith(".partial") && existsSync(file) ? readdirSync(join(folder, name)).find((item) => item.endsWith(".app")) : undefined;
      if (!app) continue;
      const { sha, subject, artifactId, expiresAt } = JSON.parse(readFileSync(file, "utf8")) as Stored;
      return { path: join(folder, name, app), builtSha: sha, builtSubject: subject, artifactId, expiresAt };
    }
    return undefined;
  }

  private remove(entry: Entry): void {
    this.entries.delete(entry.number);
    rmSync(this.folder(entry.number), { recursive: true, force: true });
    this.options.onRemoved?.(entry);
  }

  /** 見せるものが変わったときだけ知らせる。30 秒ごとに呼ばれるので、そのたびに GitHub へ書かない */
  private change(entry: Entry, change: Partial<Entry>): void {
    const before = shown(entry);
    Object.assign(entry, change);
    if (shown(entry) !== before) this.options.onChanged?.(entry);
  }

  private folder(number: number): string {
    return join(this.options.directory, String(number));
  }
}

const shown = ({ state, path, builtSha, expiresAt, buildUrl, error }: Preview) => JSON.stringify([state, path, builtSha, expiresAt, buildUrl, error]);
const newestFirst = (a: PullRequest, b: PullRequest) => b.updatedAt.localeCompare(a.updatedAt) || b.number - a.number;
const byRequest = (a: Entry, b: Entry) => (b.requestedAt ?? 0) - (a.requestedAt ?? 0) || newestFirst(a, b);
