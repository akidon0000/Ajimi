import { execFileSync } from "node:child_process";
import { EventEmitter } from "node:events";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AgentCommand, AgentEvent, InputEvent } from "@wis/protocol";
import type { AgentHandlers } from "../src/hosts/agent.ts";
import type { ApiArtifact, ApiBuilds, ApiRun } from "../src/github/builds.ts";
import type { PullRequest, PullRequestHost } from "../src/github/pullRequests.ts";

type Prepare = Extract<AgentCommand, { type: "prepare" }>;

/** sim-agent の代わり。送られたものを覚え、返事はテストから注入する */
export class FakeAgent {
  handlers: AgentHandlers = { onEvent() {}, onFrame() {}, onClose() {} };
  sent: (AgentCommand | InputEvent)[] = [];
  closed = 0;
  connectError?: Error;
  private readonly autoPrepare: boolean;
  /** autoPrepare なら、頼まれた準備をすぐに成功で返す */
  constructor(options: { autoPrepare?: boolean } = {}) {
    this.autoPrepare = options.autoPrepare ?? false;
  }
  async connect() {
    if (this.connectError) throw this.connectError;
  }
  send(command: AgentCommand | InputEvent) {
    this.sent.push(command);
    if (this.autoPrepare && command.type === "prepare") setImmediate(() => this.prepared(command));
  }
  close() {
    this.closed++;
  }
  commands(type: string) {
    return this.sent.filter((c) => c.type === type);
  }
  prepares() {
    return this.sent.filter((c): c is Prepare => c.type === "prepare");
  }
  reply(event: AgentEvent) {
    this.handlers.onEvent(event);
  }
  /** 最後に頼まれた準備を、成功（失敗）で返す */
  prepared(request = this.prepares().at(-1)!) {
    this.reply({ type: "prepared", requestId: request.requestId, udid: "u" });
  }
  prepareFailed(message = "だめ") {
    this.reply({ type: "prepareFailed", requestId: this.prepares().at(-1)!.requestId, message });
  }
}

export const tick = () => new Promise((resolve) => setImmediate(resolve));

/** 参加者のブラウザの WebSocket の代わり */
export class FakeViewer extends EventEmitter {
  sent: unknown[] = [];
  bufferedAmount = 0;
  send(data: unknown) {
    this.sent.push(data);
  }
  close() {
    this.emit("close");
  }
  json() {
    return this.sent.filter((d) => typeof d === "string").map((d) => JSON.parse(d as string) as { type: string });
  }
  jpegs() {
    return this.sent.filter((d) => Buffer.isBuffer(d));
  }
  say(message: unknown) {
    this.emit("message", Buffer.from(JSON.stringify(message)), false);
  }
}

/** GitHub Actions の実行と成果物 1 組。change で、その一部を変える */
export function fakeBuild(pr: PullRequest, id: number, change: { run?: Partial<ApiRun>; artifact?: Partial<ApiArtifact> | null } = {}): ApiBuilds {
  const created_at = new Date(Date.UTC(2027, 0, 1) + id * 1000).toISOString();
  const head = { head_branch: pr.branch, head_sha: pr.sha };
  const run: ApiRun = {
    ...head, status: "completed", conclusion: "success", html_url: `https://github.com/owner/repo/actions/runs/${id}`, created_at,
    repository: { id: 1 }, head_repository: { id: 1 }, head_commit: { message: `${pr.title} を直す\n\n本文` }, ...change.run,
  };
  const artifact: ApiArtifact = { id, expired: false, created_at, expires_at: "2099-01-15T07:58:53Z", workflow_run: { ...head, repository_id: 1, head_repository_id: 1 }, ...change.artifact };
  return { runs: [run], artifacts: change.artifact === null ? [] : [artifact] };
}

/** ワークフロー（Tools/ajimi-workflow.yml）と同じ形の成果物を作る。Info.plist に content を書く */
export function writeArtifact(file: string, content: string): void {
  const work = mkdtempSync(join(tmpdir(), "wis-artifact-"));
  const zip = (...args: string[]) => execFileSync("/usr/bin/ditto", ["-c", "-k", "--norsrc", ...args]);
  mkdirSync(join(work, "My App.app"));
  mkdirSync(join(work, "outer"));
  writeFileSync(join(work, "My App.app/Info.plist"), content);
  zip("--keepParent", join(work, "My App.app"), join(work, "outer/app.zip"));
  zip(join(work, "outer"), file);
  rmSync(work, { recursive: true });
}

/** 偽物の GitHub。builds を渡さなければ、どの PR もビルドが済んでいる */
export function fakeGitHub(
  options: { open?: () => PullRequest[]; builds?: () => ApiBuilds; onComment?: (number: number, body: string) => void } = {},
): PullRequestHost {
  const open = () => options.open?.() ?? [];
  return {
    listOpen: async () => open(),
    listBuilds: async () => {
      if (options.builds) return options.builds();
      const all = open().map((pr) => fakeBuild(pr, pr.number));
      return { runs: all.flatMap((item) => item.runs), artifacts: all.flatMap((item) => item.artifacts) };
    },
    downloadArtifact: async (id, file) => writeArtifact(file, `build ${id}`),
    comment: async (number, body) => options.onComment?.(number, body),
    reportCheck: async () => {},
    onChange: () => () => {},
  };
}
