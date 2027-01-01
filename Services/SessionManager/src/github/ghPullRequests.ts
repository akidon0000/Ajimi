// この Mac の gh コマンドで、PR の一覧とコメントを扱う（ADR 0028）。GitHub App を設定するまでの間に使う。
import { execFile, spawn } from "node:child_process";
import { once } from "node:events";
import { open } from "node:fs/promises";
import { promisify } from "node:util";
import { artifactName, workflowFile, type ApiArtifact, type ApiBuilds, type ApiRun } from "./builds.ts";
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

  async listBuilds(): Promise<ApiBuilds> {
    const actions = `repos/${this.repo}/actions`;
    // 実行を先に読む。逆だと、間に終わった実行が「成功したのに成果物が無い」に見える
    const { workflow_runs: runs } = await gh<{ workflow_runs: ApiRun[] }>(`${actions}/workflows/${workflowFile}/runs?per_page=100`);
    const { artifacts } = await gh<{ artifacts: ApiArtifact[] }>(`${actions}/artifacts?name=${artifactName}&per_page=100`);
    return { runs, artifacts };
  }

  async downloadArtifact(id: number, file: string): Promise<void> {
    const output = await open(file, "w");
    try {
      const child = spawn("gh", ["api", `repos/${this.repo}/actions/artifacts/${id}/zip`], { stdio: ["ignore", output.fd, "ignore"] });
      const [code] = (await once(child, "close")) as [number | null];
      if (code !== 0) throw new Error(`gh で成果物 ${id} を受け取れなかった`);
    } finally {
      await output.close();
    }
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
