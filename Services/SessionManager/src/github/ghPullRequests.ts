// この Mac の gh コマンドで、PR の一覧とコメントを扱う（ADR 0028）。GitHub App を設定するまでの間に使う。
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { toPullRequests, upsertComment, type ApiComment, type ApiPull, type PullRequest } from "./pullRequests.ts";

const run = promisify(execFile);

async function gh<T>(path: string, ...args: string[]): Promise<T> {
  const { stdout } = await run("gh", ["api", path, ...args], { maxBuffer: 64 * 1024 * 1024, timeout: 60_000 });
  return JSON.parse(stdout) as T;
}

export class GhPullRequests {
  private readonly repo: string;

  constructor(repo: string) {
    this.repo = repo;
  }

  async listOpen(): Promise<PullRequest[]> {
    return toPullRequests((await gh<ApiPull[][]>(`repos/${this.repo}/pulls?state=open&per_page=100`, "--paginate", "--slurp")).flat());
  }

  async comment(number: number, body: string): Promise<void> {
    const issues = `repos/${this.repo}/issues`;
    const comments = (await gh<ApiComment[][]>(`${issues}/${number}/comments?per_page=100`, "--paginate", "--slurp")).flat();
    await upsertComment(comments, body, {
      create: (text) => gh(`${issues}/${number}/comments`, "--method", "POST", "-f", `body=${text}`),
      update: (id, text) => gh(`${issues}/comments/${id}`, "--method", "PATCH", "-f", `body=${text}`),
    });
  }
}
