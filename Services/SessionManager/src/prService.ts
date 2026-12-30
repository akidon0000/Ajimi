// PR ごとの自動ビルドと、リンクからセッションを開く処理をつなぐ（ADR 0028）。
import { rmSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import type { PrListResponse, PrOpenRequest, PrOpenResult, PrPreviewInfo } from "@wis/protocol";
import { updateApp } from "./appBuilder.ts";
import { AppStore } from "./appStore.ts";
import { commentOnPullRequest, listOpenPullRequests } from "./github.ts";
import { HttpError } from "./http.ts";
import { Previews, type Preview, type PullRequest } from "./previews.ts";
import type { SessionManager } from "./sessions.ts";

export type PrServiceOptions = {
  repo: string;
  dir?: string;
  scheme?: string;
  storeDir: string;
  sessions: SessionManager;
  publicUrl: () => string;
  comment?: boolean;
  syncSeconds?: number;
  keep?: number;
  /** テストで差し替える */
  list?: () => Promise<PullRequest[]>;
  build?: (pr: PullRequest) => Promise<{ path: string; commit: string }>;
  writeComment?: (number: number, body: string) => Promise<void>;
};

/** この Mac のフォルダ名を、PR のコメントや画面に出さない */
export function sanitizeError(error: string): string {
  return error
    .split("\n")
    .filter((line) => !line.startsWith("全部のログ"))
    .map((line) => line.replace(/\/\S*?\/repository\//g, "").replaceAll(homedir(), "~"))
    .join("\n")
    .slice(0, 1500);
}

function toInfo(preview: Preview): PrPreviewInfo {
  return {
    number: preview.number,
    title: preview.title,
    branch: preview.branch,
    sha: preview.sha.slice(0, 7),
    updatedAt: preview.updatedAt,
    state: preview.state,
    builtSha: preview.builtSha?.slice(0, 7),
    builtAt: preview.builtAt,
    error: preview.error ? sanitizeError(preview.error) : undefined,
  };
}

export class PrService {
  private readonly repo: string;
  private readonly sessions: SessionManager;
  private readonly publicUrl: () => string;
  private readonly previews: Previews;
  private readonly syncSeconds: number;
  private readonly writeComment?: (number: number, body: string) => Promise<void>;
  private timer?: NodeJS.Timeout;
  private syncing = false;
  private commentQueue: Promise<void> = Promise.resolve();

  constructor(options: PrServiceOptions) {
    this.repo = options.repo;
    this.sessions = options.sessions;
    this.publicUrl = options.publicUrl;
    this.syncSeconds = options.syncSeconds ?? 30;
    this.writeComment = options.writeComment ?? (options.comment ? (number, body) => commentOnPullRequest(options.repo, number, body) : undefined);

    const store = new AppStore(options.storeDir);
    const dir = options.dir ?? ".";
    this.previews = new Previews({
      directory: join(store.directory, "prs"),
      keep: options.keep ?? 100,
      list: options.list ?? (() => listOpenPullRequests(options.repo)),
      build:
        options.build ??
        (async (pr) => {
          const began = Date.now();
          const { app } = await updateApp({ store, source: { repo: options.repo, branch: pr.branch, dir, scheme: options.scheme } });
          console.log(`[pr #${pr.number}] ${app.commit.slice(0, 7)} をビルドした（${((Date.now() - began) / 1000).toFixed(1)} 秒）`);
          return app;
        }),
      onChanged: (preview) => {
        // PR ごとの置き場に写し終えたので、updateApp の一時保管先は消す（マージ後に残らないように）
        if (preview.state === "ready") rmSync(join(store.directory, "versions"), { recursive: true, force: true });
        if (preview.state === "ready" || preview.state === "failed") this.announce(preview);
      },
      onRemoved: (preview) => {
        console.log(`[pr #${preview.number}] 閉じたので確認用アプリを消した`);
        if (preview.path) this.sessions.terminateByAppPath(preview.path, "この PR は閉じました");
        this.enqueueComment(preview.number, "この PR は閉じたので、確認用のアプリを消しました。");
      },
    });
  }

  /** PR 一覧の同期を始める */
  start(): this {
    void this.sync();
    this.timer = setInterval(() => void this.sync(), this.syncSeconds * 1000);
    this.timer.unref();
    return this;
  }

  stop(): void {
    clearInterval(this.timer);
    this.timer = undefined;
  }

  async sync(): Promise<void> {
    if (this.syncing) return;
    this.syncing = true;
    try {
      await this.previews.sync();
    } catch (error) {
      console.warn(`[pr] PR の一覧を取れなかった: ${error instanceof Error ? error.message : error}`);
    } finally {
      this.syncing = false;
    }
  }

  /** ビルドが全部終わるまで待つ（テスト用） */
  idle(): Promise<void> {
    return this.previews.idle();
  }

  list(): PrListResponse {
    return { repo: this.repo, previews: this.previews.all().map(toInfo) };
  }

  get(number: number): PrPreviewInfo | undefined {
    const preview = this.previews.get(number);
    return preview ? toInfo(preview) : undefined;
  }

  async open(number: number, request: PrOpenRequest, ip = ""): Promise<PrOpenResult> {
    const preview = this.previews.request(number);
    if (!preview) throw new HttpError(404, `PR #${number} は見つからないか、すでに閉じています`);
    const info = toInfo(preview);
    if (!preview.path) {
      return preview.state === "failed" ? { kind: "failed", preview: info } : { kind: "building", preview: info };
    }
    const joined = await this.sessions.join({ resume: request.resume, appPath: preview.path }, ip);
    return { ...joined, preview: info };
  }

  private announce(preview: Preview): void {
    const link = `${this.publicUrl()}/pr/${preview.number}`;
    const body =
      preview.state === "ready"
        ? `📱 **[この PR を試す](${link})**（${preview.builtSha!.slice(0, 7)}）\n\nビルド済みです。タップするとブラウザで触れます。`
        : `⚠️ ${preview.sha.slice(0, 7)} をビルドできませんでした。\n\n\`\`\`\n${sanitizeError(preview.error!)}\n\`\`\``;
    this.enqueueComment(preview.number, body);
  }

  /** 書き込みも 1 つずつ。まとめて送ると GitHub に止められる */
  private enqueueComment(number: number, body: string): void {
    const write = this.writeComment;
    if (!write) return;
    this.commentQueue = this.commentQueue
      .then(() => write(number, body))
      .catch((error) => console.warn(`[pr #${number}] コメントできなかった: ${error instanceof Error ? error.message : error}`));
  }
}
