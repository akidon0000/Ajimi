// PR ごとの自動ビルド、Webhook 反映、Check Run・コメント投稿、リンクからセッションを開く処理をつなぐ（ADR 0028、0029）。
import { rmSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import type { MacOpenResult, PrListResponse, PrOpenRequest, PrOpenResult, PrPreviewInfo } from "@wis/protocol";
import { updateApp } from "./appBuilder.ts";
import { AppStore } from "./appStore.ts";
import { commentOnPullRequest, listOpenPullRequests, upsertCheckRun, type CheckRunInput } from "./github.ts";
import type { GitHubAppStore, WebhookEvent } from "./githubApp.ts";
import { HttpError } from "./http.ts";
import { MacApps } from "./macApps.ts";
import { Previews, type Preview, type PullRequest } from "./previews.ts";
import type { SessionManager } from "./sessions.ts";

export type PrServiceOptions = {
  repo: string;
  dir?: string;
  scheme?: string;
  storeDir: string;
  sessions: SessionManager;
  publicUrl: () => string;
  githubApp?: GitHubAppStore;
  /** true: 常に投稿、false: 投稿しない、"auto": GitHub App 設定時のみ Bot コメントを投稿（既定 false） */
  comment?: boolean | "auto";
  syncSeconds?: number;
  keep?: number;
  /** テストで差し替える */
  list?: () => Promise<PullRequest[]>;
  build?: (pr: PullRequest) => Promise<{ path: string; commit: string }>;
  writeComment?: (number: number, body: string) => Promise<void>;
  writeCheckRun?: (check: CheckRunInput) => Promise<void>;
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
  readonly repository: string;
  private readonly sessions: SessionManager;
  private readonly publicUrl: () => string;
  private readonly previews: Previews;
  private readonly macApps = new MacApps();
  private readonly syncSeconds: number;
  private readonly writeComment?: (number: number, body: string) => Promise<void>;
  private readonly writeCheckRun?: (check: CheckRunInput) => Promise<void>;
  private readonly unlistenApp?: () => void;
  private timer?: NodeJS.Timeout;
  private syncing = false;
  private notifyQueue: Promise<void> = Promise.resolve();

  constructor(options: PrServiceOptions) {
    this.repository = options.repo;
    this.sessions = options.sessions;
    this.publicUrl = options.publicUrl;
    this.syncSeconds = options.syncSeconds ?? 30;

    if (options.writeComment) {
      this.writeComment = options.writeComment;
    } else if (options.comment === true) {
      this.writeComment = (number, body) => commentOnPullRequest(options.repo, number, body, options.githubApp);
    } else if (options.comment === "auto" && options.githubApp) {
      const app = options.githubApp;
      this.writeComment = (number, body) => (app.isConfigured() ? commentOnPullRequest(options.repo, number, body, app) : Promise.resolve());
    }

    if (options.writeCheckRun) {
      this.writeCheckRun = options.writeCheckRun;
    } else if (options.githubApp) {
      const app = options.githubApp;
      this.writeCheckRun = (check) => (app.isConfigured() ? upsertCheckRun(options.repo, check, app) : Promise.resolve());
    }

    if (options.githubApp) {
      this.unlistenApp = options.githubApp.onChange(() => {
        if (this.timer) void this.sync();
      });
    }

    const store = new AppStore(options.storeDir);
    const dir = options.dir ?? ".";
    this.previews = new Previews({
      directory: join(store.directory, "prs"),
      keep: options.keep ?? 100,
      list: options.list ?? (() => listOpenPullRequests(options.repo, options.githubApp)),
      build:
        options.build ??
        (async (pr) => {
          const began = Date.now();
          const { app } = await updateApp({
            store,
            source: { repo: options.repo, branch: pr.branch, dir, scheme: options.scheme },
            gitToken: () => (options.githubApp?.isConfigured() ? options.githubApp.installationToken(options.repo) : Promise.resolve(undefined)),
          });
          console.log(`[pr #${pr.number}] ${app.commit.slice(0, 7)} をビルドした（${((Date.now() - began) / 1000).toFixed(1)} 秒）`);
          return app;
        }),
      onChanged: (preview) => {
        // PR ごとの置き場に写し終えたので、updateApp の一時保管先は消す（マージ後に残らないように）
        if (preview.state === "ready") rmSync(join(store.directory, "versions"), { recursive: true, force: true });
        if (preview.state === "waiting" || preview.state === "building" || preview.state === "ready" || preview.state === "failed") {
          this.announceCheckRun(preview);
        }
        if (preview.state === "ready" || preview.state === "failed") {
          this.announceComment(preview);
        }
      },
      onRemoved: (preview) => {
        console.log(`[pr #${preview.number}] 閉じたので確認用アプリを消した`);
        if (preview.path) this.sessions.terminateByAppPath(preview.path, "この PR は閉じました");
        this.enqueue(() => this.writeComment?.(preview.number, "この PR は閉じたので、確認用のアプリを消しました。"), `pr #${preview.number} コメント`);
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
    this.unlistenApp?.();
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

  /** GitHub Webhook のイベントを即座に反映する（ADR 0029） */
  handleWebhook(event: WebhookEvent): { handled: boolean; action: string } {
    if (event.kind === "ping") return { handled: true, action: "pong" };
    if (event.kind === "ignored") return { handled: false, action: event.reason };
    if (event.repo.toLowerCase() !== this.repository.toLowerCase()) {
      return { handled: false, action: "other-repo" };
    }
    if (event.kind === "pr_upsert") {
      this.previews.upsert(event.pr);
      return { handled: true, action: "upserted" };
    }
    if (event.kind === "pr_closed") {
      this.previews.close(event.number);
      return { handled: true, action: "closed" };
    }
    const targets = event.numbers.length > 0 ? event.numbers : this.previews.retryBySha(event.headSha);
    if (event.numbers.length > 0) {
      for (const num of event.numbers) this.previews.retry(num);
    }
    // Re-run で GitHub が「待ち」に戻した Check Run に、ビルド済みなら成功を報告し直す
    for (const num of targets) {
      const preview = this.previews.get(num);
      if (preview?.state === "ready") this.announceCheckRun(preview);
    }
    return { handled: targets.length > 0, action: "retried" };
  }

  /** ビルドと GitHub への通知が全部終わるまで待つ（テスト用） */
  async idle(): Promise<void> {
    await this.previews.idle();
    await this.notifyQueue;
  }

  list(): PrListResponse {
    return { repo: this.repository, previews: this.previews.all().map(toInfo) };
  }

  get(number: number): PrPreviewInfo | undefined {
    const preview = this.previews.get(number);
    return preview ? toInfo(preview) : undefined;
  }

  retry(number: number): PrPreviewInfo {
    const preview = this.previews.retry(number);
    if (!preview) throw new HttpError(404, `PR #${number} は見つからないか、すでに閉じています`);
    return toInfo(preview);
  }

  async open(number: number, request: PrOpenRequest, ip = "", user?: string): Promise<PrOpenResult> {
    const preview = this.previews.request(number);
    if (!preview) throw new HttpError(404, `PR #${number} は見つからないか、すでに閉じています`);
    const info = toInfo(preview);
    if (!preview.path) {
      return preview.state === "failed" ? { kind: "failed", preview: info } : { kind: "building", preview: info };
    }
    const joined = await this.sessions.join({ resume: request.resume, appPath: preview.path, user }, ip);
    return { ...joined, preview: info };
  }

  /** ログインした人に、Mac アプリで開くリンクを渡す。端末は割り当てない（ADR 0032） */
  openOnMac(number: number): MacOpenResult {
    const preview = this.previews.request(number);
    if (!preview) throw new HttpError(404, `PR #${number} は見つからないか、すでに閉じています`);
    const info = toInfo(preview);
    if (!preview.path) return { kind: preview.state === "failed" ? "failed" : "building", preview: info };
    const query = new URLSearchParams({
      server: new URL(this.publicUrl()).origin,
      token: this.macApps.issue(preview.path),
      pr: String(number),
      title: preview.title,
    });
    // URLSearchParams は空白を + にするが、Mac アプリ側（URLComponents）は + をそのまま読む
    return { kind: "ready", url: `hidouzo://open?${query.toString().replaceAll("+", "%20")}`, preview: info };
  }

  /** 鍵と引き換えに渡す zip の場所 */
  async macApp(token: string): Promise<string> {
    const app = this.macApps.redeem(token);
    if (!app) throw new HttpError(401, "リンクの期限が切れたか、すでに使われています。PR のページから開き直してください");
    const zip = await this.macApps.zip(app);
    if (!zip) throw new HttpError(410, "このビルドはもうありません。PR のページから開き直してください");
    return zip;
  }

  private announceComment(preview: Preview): void {
    const write = this.writeComment;
    if (!write) return;
    const link = `${this.publicUrl().replace(/\/$/, "")}/pr/${preview.number}`;
    const body =
      preview.state === "ready"
        ? `📱 はい、どうぞ！ **[ブラウザでこの PR を試す](${link})**（\`${preview.builtSha!.slice(0, 7)}\`）\n\nビルド済みです。Mac で動かすなら [手元の Simulator で開く](${link}/mac)（Hidouzo の Mac アプリと Xcode が要ります）。`
        : `⚠️ \`${preview.sha.slice(0, 7)}\` をビルドできませんでした。\n\n\`\`\`\n${sanitizeError(preview.error!)}\n\`\`\``;
    this.enqueue(() => write(preview.number, body), `pr #${preview.number} コメント`);
  }

  private announceCheckRun(preview: Preview): void {
    const write = this.writeCheckRun;
    if (!write) return;
    const link = `${this.publicUrl().replace(/\/$/, "")}/pr/${preview.number}`;
    const sha = preview.state === "ready" && preview.builtSha ? preview.builtSha : preview.sha;
    let check: CheckRunInput;
    if (preview.state === "waiting") {
      check = {
        sha,
        state: "waiting",
        detailsUrl: link,
        title: "ビルドの順番を待っています…",
        summary: `PR #${preview.number}（\`${sha.slice(0, 7)}\`）のビルド順番待ちです。`,
      };
    } else if (preview.state === "building") {
      check = {
        sha,
        state: "building",
        detailsUrl: link,
        title: "iOS Simulator 用アプリをビルド中…",
        summary: `PR #${preview.number}（\`${sha.slice(0, 7)}\`）をビルドしています。`,
      };
    } else if (preview.state === "ready") {
      check = {
        sha,
        state: "ready",
        detailsUrl: link,
        title: "ブラウザで今すぐ試せます",
        summary: `📱 **[ブラウザで PR #${preview.number} を開く](${link})**（\`${sha.slice(0, 7)}\`）`,
      };
    } else {
      check = {
        sha,
        state: "failed",
        detailsUrl: link,
        title: "ビルドに失敗しました",
        summary: `\`\`\`\n${sanitizeError(preview.error ?? "ビルドエラー")}\n\`\`\``,
      };
    }
    this.enqueue(() => write(check), `pr #${preview.number} Check Run`);
  }

  /** GitHub API への書き込みは 1 つずつ順番に送る（まとめて送るとレート制限に引っかかるため） */
  private enqueue(task: () => Promise<void> | undefined, label: string): void {
    this.notifyQueue = this.notifyQueue
      .then(() => task())
      .catch((error) => console.warn(`[${label}] GitHub へ書き込めなかった: ${error instanceof Error ? error.message : error}`));
  }
}
