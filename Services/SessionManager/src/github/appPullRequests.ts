// GitHub App の権限で、PR の一覧、コメント、Check Run を扱う（ADR 0029）。
import type { GitHubApp } from "./app.ts";
import { artifactName, workflowFile, type ApiArtifact, type ApiBuilds, type ApiRun } from "./builds.ts";
import { toPullRequests, upsertComment, type ApiComment, type ApiPull, type CheckRunInput, type PullRequest } from "./pullRequests.ts";

const checkRunName = "Ajimi Preview";

type ApiCheckRun = { id: number; status: string; conclusion: string | null; app?: { id?: number } | null };

export class AppPullRequests {
  private readonly app: GitHubApp;
  private readonly repo: string;
  /** 進行中（queued / in_progress）の Check Run ID を覚え、完了までの更新で余分な検索を減らす */
  private readonly openCheckRuns = new Map<string, number>();

  constructor(app: GitHubApp, repo: string) {
    this.app = app;
    this.repo = repo;
  }

  async listOpen(): Promise<PullRequest[]> {
    return toPullRequests(await this.app.api.repoPaginate<ApiPull>(this.repo, `/repos/${this.repo}/pulls?state=open&per_page=100`));
  }

  async listBuilds(): Promise<ApiBuilds> {
    const actions = `/repos/${this.repo}/actions`;
    // 実行を先に読む。逆だと、間に終わった実行が「成功したのに成果物が無い」に見える
    const runs = await this.app.api.repoRequest<{ workflow_runs: ApiRun[] }>(this.repo, "GET", `${actions}/workflows/${workflowFile}/runs?per_page=100`);
    const artifacts = await this.app.api.repoRequest<{ artifacts: ApiArtifact[] }>(this.repo, "GET", `${actions}/artifacts?name=${artifactName}&per_page=100`);
    return { runs: runs.data.workflow_runs, artifacts: artifacts.data.artifacts };
  }

  downloadArtifact(id: number, file: string): Promise<void> {
    return this.app.api.repoDownload(this.repo, `/repos/${this.repo}/actions/artifacts/${id}/zip`, file);
  }

  async comment(number: number, body: string): Promise<void> {
    const { api } = this.app;
    const issues = `/repos/${this.repo}/issues`;
    const comments = await api.repoPaginate<ApiComment>(this.repo, `${issues}/${number}/comments?per_page=100`);
    await upsertComment(comments, body, {
      create: (text) => api.repoRequest(this.repo, "POST", `${issues}/${number}/comments`, { body: text }),
      update: (id, text) => api.repoRequest(this.repo, "PATCH", `${issues}/comments/${id}`, { body: text }),
    });
  }

  /** PR のコミットに紐づく Check Run（Ajimi Preview）を作成または更新する */
  async reportCheck(input: CheckRunInput): Promise<void> {
    const active = this.app.credentials.current();
    if (!active) return;
    const appId = active.credentials.appId;
    const key = `${appId}:${this.repo.toLowerCase()}:${input.sha}`;
    const now = new Date().toISOString();

    const payload: Record<string, unknown> = {
      name: checkRunName,
      head_sha: input.sha,
      details_url: input.detailsUrl,
      output: { title: input.title, summary: input.summary },
    };
    if (input.state === "building") {
      payload.status = "in_progress";
      payload.started_at = now;
    } else {
      payload.status = "completed";
      payload.conclusion = input.state === "ready" ? "success" : "failure";
      payload.completed_at = now;
    }

    let targetId = this.openCheckRuns.get(key);
    if (targetId === undefined) {
      const { data } = await this.app.api.repoRequest<{ check_runs?: ApiCheckRun[] }>(
        this.repo,
        "GET",
        `/repos/${this.repo}/commits/${input.sha}/check-runs?check_name=${encodeURIComponent(checkRunName)}`,
      );
      const mine = (data.check_runs ?? []).filter((runItem) => runItem.app?.id === appId);
      const inFlight = mine.find((runItem) => runItem.status !== "completed");
      if (inFlight) {
        targetId = inFlight.id;
      } else if (input.state === "ready" || input.state === "failed") {
        const expectedConclusion = input.state === "ready" ? "success" : "failure";
        const sameCompleted = mine.find((runItem) => runItem.status === "completed" && runItem.conclusion === expectedConclusion);
        if (sameCompleted) targetId = sameCompleted.id;
      }
    }

    if (targetId !== undefined) {
      await this.app.api.repoRequest(this.repo, "PATCH", `/repos/${this.repo}/check-runs/${targetId}`, payload);
    } else {
      const { data } = await this.app.api.repoRequest<{ id: number }>(this.repo, "POST", `/repos/${this.repo}/check-runs`, payload);
      targetId = data.id;
    }

    if (input.state === "ready" || input.state === "failed") {
      this.openCheckRuns.delete(key);
    } else {
      this.openCheckRuns.set(key, targetId);
    }
  }
}
