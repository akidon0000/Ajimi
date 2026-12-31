// 開いている PR の一覧、PR コメント、Check Run の更新（ADR 0028、0029）。
// GitHub App が設定されていれば Installation Access Token で呼び、未設定の間だけこの Mac の gh CLI にフォールバックする。
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import type { GitHubAppStore } from "./githubApp.ts";
import type { PullRequest } from "./previews.ts";

const run = promisify(execFile);
const marker = "<!-- wis-preview -->";
export const checkRunName = "iOS Simulator Preview";

type ApiPull = {
  number: number;
  title: string;
  updated_at: string;
  head: { ref: string; sha: string; repo: { full_name: string } | null };
  base: { repo: { full_name: string } };
};

type ApiComment = { id: number; body: string };

type ApiCheckRun = {
  id: number;
  status: string;
  conclusion: string | null;
  app?: { id?: number } | null;
};

export type CheckRunInput = {
  sha: string;
  state: "waiting" | "building" | "ready" | "failed";
  detailsUrl: string;
  title: string;
  summary: string;
};

/** 進行中（queued / in_progress）の Check Run ID を覚え、完了までの更新で余分な検索を減らす */
const openCheckRuns = new Map<string, number>();

async function ghCli<T>(path: string, ...args: string[]): Promise<T> {
  const { stdout } = await run("gh", ["api", path, ...args], { maxBuffer: 64 * 1024 * 1024, timeout: 60_000 });
  return JSON.parse(stdout) as T;
}

function toPullRequests(pulls: ApiPull[]): PullRequest[] {
  return pulls
    .filter((pull) => pull.head.repo?.full_name === pull.base.repo.full_name)
    .map((pull) => ({
      number: pull.number,
      title: pull.title,
      branch: pull.head.ref,
      sha: pull.head.sha,
      updatedAt: pull.updated_at,
    }));
}

/**
 * 開いている PR の全部。
 * フォークからの PR は除く。ビルドすると、知らない人のコードがこの Mac で動くため。
 */
export async function listOpenPullRequests(repo: string, githubApp?: GitHubAppStore): Promise<PullRequest[]> {
  if (githubApp?.isConfigured()) {
    const pulls = await githubApp.repoPaginate<ApiPull>(repo, `/repos/${repo}/pulls?state=open&per_page=100`);
    return toPullRequests(pulls);
  }
  const pages = await ghCli<ApiPull[][]>(`repos/${repo}/pulls?state=open&per_page=100`, "--paginate", "--slurp");
  return toPullRequests(pages.flat());
}

/** PR に書くコメントは 1 つだけ。2 回目からは書き換える */
export async function commentOnPullRequest(repo: string, number: number, body: string, githubApp?: GitHubAppStore): Promise<void> {
  const text = `${marker}\n${body}`;
  if (githubApp?.isConfigured()) {
    const comments = await githubApp.repoPaginate<ApiComment>(repo, `/repos/${repo}/issues/${number}/comments?per_page=100`);
    const mine = comments.find((item) => item.body.startsWith(marker));
    if (mine?.body === text) return;
    if (mine) await githubApp.repoRequest(repo, "PATCH", `/repos/${repo}/issues/comments/${mine.id}`, { body: text });
    else await githubApp.repoRequest(repo, "POST", `/repos/${repo}/issues/${number}/comments`, { body: text });
    return;
  }
  const comments = await ghCli<ApiComment[][]>(`repos/${repo}/issues/${number}/comments?per_page=100`, "--paginate", "--slurp");
  const mine = comments.flat().find((item) => item.body.startsWith(marker));
  if (mine?.body === text) return;
  if (mine) await ghCli(`repos/${repo}/issues/comments/${mine.id}`, "--method", "PATCH", "-f", `body=${text}`);
  else await ghCli(`repos/${repo}/issues/${number}/comments`, "--method", "POST", "-f", `body=${text}`);
}

/**
 * PR のコミットに紐づく Check Run（iOS Simulator Preview）を作成または更新する。
 * GitHub App 専用（gh CLI / PAT では Check Run API を呼べない）。
 */
export async function upsertCheckRun(repo: string, input: CheckRunInput, githubApp: GitHubAppStore): Promise<void> {
  const active = githubApp.current();
  if (!active) return;
  const appId = active.credentials.appId;
  const key = `${appId}:${repo.toLowerCase()}:${input.sha}`;
  const now = new Date().toISOString();

  const payload: Record<string, unknown> = {
    name: checkRunName,
    head_sha: input.sha,
    details_url: input.detailsUrl,
    output: { title: input.title, summary: input.summary },
  };
  if (input.state === "waiting") {
    payload.status = "queued";
  } else if (input.state === "building") {
    payload.status = "in_progress";
    payload.started_at = now;
  } else {
    payload.status = "completed";
    payload.conclusion = input.state === "ready" ? "success" : "failure";
    payload.completed_at = now;
  }

  let targetId = openCheckRuns.get(key);
  if (targetId === undefined) {
    const { data } = await githubApp.repoRequest<{ check_runs?: ApiCheckRun[] }>(
      repo,
      "GET",
      `/repos/${repo}/commits/${input.sha}/check-runs?check_name=${encodeURIComponent(checkRunName)}`,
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
    await githubApp.repoRequest(repo, "PATCH", `/repos/${repo}/check-runs/${targetId}`, payload);
  } else {
    const { data } = await githubApp.repoRequest<{ id: number }>(repo, "POST", `/repos/${repo}/check-runs`, payload);
    targetId = data.id;
  }

  if (input.state === "ready" || input.state === "failed") {
    openCheckRuns.delete(key);
  } else {
    openCheckRuns.set(key, targetId);
  }
}
