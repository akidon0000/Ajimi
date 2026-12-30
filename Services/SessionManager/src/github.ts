// 開いている PR の一覧と、PR への書き込み。この Mac の gh の認証を使う（ADR 0028）。
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import type { PullRequest } from "./previews.ts";

const run = promisify(execFile);
const marker = "<!-- wis-preview -->";

type ApiPull = {
  number: number;
  title: string;
  updated_at: string;
  head: { ref: string; sha: string; repo: { full_name: string } | null };
  base: { repo: { full_name: string } };
};

async function api<T>(path: string, ...args: string[]): Promise<T> {
  const { stdout } = await run("gh", ["api", path, ...args], { maxBuffer: 64 * 1024 * 1024, timeout: 60_000 });
  return JSON.parse(stdout) as T;
}

/**
 * 開いている PR の全部。100 件ごとに 1 回の問い合わせで済む。途中のページで失敗したら、gh が失敗を返すので投げる。
 * フォークからの PR は除く。ビルドすると、知らない人のコードがこの Mac で動くため。
 */
export async function listOpenPullRequests(repo: string): Promise<PullRequest[]> {
  const pages = await api<ApiPull[][]>(`repos/${repo}/pulls?state=open&per_page=100`, "--paginate", "--slurp");
  return pages
    .flat()
    .filter((pull) => pull.head.repo?.full_name === pull.base.repo.full_name)
    .map((pull) => ({ number: pull.number, title: pull.title, branch: pull.head.ref, sha: pull.head.sha, updatedAt: pull.updated_at }));
}

/** PR に書くコメントは 1 つだけ。2 回目からは書き換える */
export async function commentOnPullRequest(repo: string, number: number, body: string): Promise<void> {
  const text = `${marker}\n${body}`;
  const comments = await api<{ id: number; body: string }[][]>(`repos/${repo}/issues/${number}/comments?per_page=100`, "--paginate", "--slurp");
  const mine = comments.flat().find((item) => item.body.startsWith(marker));
  if (mine?.body === text) return;
  if (mine) await api(`repos/${repo}/issues/comments/${mine.id}`, "--method", "PATCH", "-f", `body=${text}`);
  else await api(`repos/${repo}/issues/${number}/comments`, "--method", "POST", "-f", `body=${text}`);
}
