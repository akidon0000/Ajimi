// PR ごとのビルドの受け取り、Webhook 反映、Check Run・コメント投稿、リンクからセッションを開く処理をつなぐ（ADR 0028、0029、0039）。
import { join } from "node:path";
import type { MacOpenResult, PrListResponse, PrOpenRequest, PrOpenResult, PrPreviewInfo } from "@wis/protocol";
import { HttpError, messageOf } from "../shared/errors.ts";
import { findBuild } from "../github/builds.ts";
import type { PullRequestHost } from "../github/pullRequests.ts";
import type { WebhookEvent } from "../github/webhook.ts";
import { MacApps } from "./macApps.ts";
import { checkFor, closedCommentFor, commentFor, toInfo } from "./previewMessages.ts";
import { Previews, type Preview } from "./previews.ts";
import { receiveBuild } from "./receiveBuild.ts";
import type { SessionManager } from "../sessions/sessions.ts";

export type PrServiceOptions = {
  repo: string;
  storeDir: string;
  sessions: SessionManager;
  publicUrl: () => string;
  github: PullRequestHost;
  syncSeconds?: number;
  keep?: number;
};

export class PrService {
  readonly repository: string;
  private readonly sessions: SessionManager;
  private readonly publicUrl: () => string;
  private readonly github: PullRequestHost;
  private readonly previews: Previews;
  private readonly macApps = new MacApps();
  private readonly syncSeconds: number;
  private readonly unlistenGitHub: () => void;
  private timer?: NodeJS.Timeout;
  private syncing = false;
  private notifyQueue: Promise<void> = Promise.resolve();

  constructor(options: PrServiceOptions) {
    this.repository = options.repo;
    this.sessions = options.sessions;
    this.publicUrl = options.publicUrl;
    this.github = options.github;
    this.syncSeconds = options.syncSeconds ?? 30;
    this.unlistenGitHub = this.github.onChange(() => {
      if (this.timer) void this.sync();
    });
    this.previews = new Previews({
      directory: join(options.storeDir, "prs"),
      keep: options.keep,
      list: () => this.github.listOpen(),
      builds: async () => {
        const builds = await this.github.listBuilds();
        return (pr) => findBuild(pr, builds);
      },
      receive: (id, use) => receiveBuild(join(options.storeDir, "downloads"), (file) => this.github.downloadArtifact(id, file), use),
      onChanged: (preview) => {
        this.reportCheck(preview);
        const comment = commentFor(preview, this.linkTo(preview), this.repository);
        if (comment) this.comment(preview.number, comment);
      },
      onRemoved: (preview) => {
        console.log(`[pr #${preview.number}] 閉じたので確認用アプリを消した`);
        if (preview.path) this.sessions.terminateByAppPath(preview.path, "この PR は閉じました");
        this.comment(preview.number, closedCommentFor(preview, this.repository));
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
    this.unlistenGitHub();
  }

  async sync(): Promise<void> {
    if (this.syncing) return;
    this.syncing = true;
    try {
      await this.previews.sync();
    } catch (error) {
      console.warn(`[pr] GitHub から PR とビルドを取れなかった: ${messageOf(error)}`);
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
    // Check Run の Re-run。ビルドし直すのは GitHub Actions なので、「待ち」に戻された表示に、今の結果を報告し直す
    const targets = this.previews.all().filter((preview) => preview.sha === event.headSha);
    for (const preview of targets) this.reportCheck(preview);
    return { handled: targets.length > 0, action: "reported" };
  }

  /** 受け取りと GitHub への通知が全部終わるまで待つ（テスト用） */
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

  async open(number: number, request: PrOpenRequest, ip = "", user?: string): Promise<PrOpenResult> {
    const preview = this.previews.request(number);
    if (!preview) throw new HttpError(404, `PR #${number} は見つからないか、すでに閉じています`);
    const info = toInfo(preview);
    if (!preview.path) return { kind: unavailable(preview), preview: info };
    const joined = await this.sessions.join({ resume: request.resume, appPath: preview.path, user }, ip);
    return { ...joined, preview: info };
  }

  /** ログインした人に、Mac アプリで開くリンクを渡す。端末は割り当てない（ADR 0032） */
  openOnMac(number: number): MacOpenResult {
    const preview = this.previews.request(number);
    if (!preview) throw new HttpError(404, `PR #${number} は見つからないか、すでに閉じています`);
    const info = toInfo(preview);
    if (!preview.path) return { kind: unavailable(preview), preview: info };
    const query = new URLSearchParams({
      server: new URL(this.publicUrl()).origin,
      token: this.macApps.issue(preview.path),
      pr: String(number),
      title: preview.title,
      branch: preview.branch,
      commit: preview.builtSha ?? preview.sha,
    });
    // URLSearchParams は空白を + にするが、Mac アプリ側（URLComponents）は + をそのまま読む
    return { kind: "ready", url: `ajimi://open?${query.toString().replaceAll("+", "%20")}`, preview: info };
  }

  /** 鍵と引き換えに渡す zip の場所 */
  async macApp(token: string): Promise<string> {
    const app = this.macApps.redeem(token);
    if (!app) throw new HttpError(401, "リンクの期限が切れたか、すでに使われています。PR のページから開き直してください");
    const zip = await this.macApps.zip(app);
    if (!zip) throw new HttpError(410, "このビルドはもうありません。PR のページから開き直してください");
    return zip;
  }

  private linkTo(preview: Preview): string {
    return `${this.publicUrl().replace(/\/$/, "")}/pr/${preview.number}`;
  }

  private comment(number: number, body: string): void {
    this.enqueue(() => this.github.comment(number, body), `pr #${number} コメント`);
  }

  private reportCheck(preview: Preview): void {
    const check = checkFor(preview, this.linkTo(preview));
    if (check) this.enqueue(() => this.github.reportCheck(check), `pr #${preview.number} Check Run`);
  }

  /** GitHub API への書き込みは 1 つずつ順番に送る（まとめて送るとレート制限に引っかかるため） */
  private enqueue(task: () => Promise<void>, label: string): void {
    this.notifyQueue = this.notifyQueue.then(task).catch((error) => console.warn(`[${label}] GitHub へ書き込めなかった: ${messageOf(error)}`));
  }
}

/** 開けるアプリが無い理由 */
const unavailable = ({ state }: Preview) => (state === "failed" || state === "expired" ? state : "building");
