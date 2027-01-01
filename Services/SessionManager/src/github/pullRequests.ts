import type { ApiBuilds } from "./builds.ts";

/** 開いている PR 1 件 */
export type PullRequest = { number: number; title: string; branch: string; sha: string; updatedAt: string };

/** コミットに付ける、プレビューの状態の報告 */
export type CheckRunInput = {
  sha: string;
  state: "building" | "ready" | "failed";
  detailsUrl: string;
  title: string;
  summary: string;
};

/** PR のあるリポジトリ 1 つとのやり取り。GitHub App でも gh でも、使う側は同じように呼ぶ */
export interface PullRequestHost {
  /**
   * 開いている PR の全部。取れなければ投げる（一部だけを返さない）。
   * フォークからの PR は除く。開くと、知らない人のコードがこの Mac の Simulator で動くため。
   */
  listOpen(): Promise<PullRequest[]>;
  /** PR に書くコメントは 1 つだけ。2 回目からは書き換える */
  comment(number: number, body: string): Promise<void>;
  reportCheck(check: CheckRunInput): Promise<void>;
  /** GitHub Actions の実行と成果物。新しいものから 100 件まで */
  listBuilds(): Promise<ApiBuilds>;
  /** 成果物の zip を、ファイルに受け取る */
  downloadArtifact(id: number, file: string): Promise<void>;
  /** つなぎ方が変わった（GitHub App を設定した、外した）ときに呼ぶ。戻り値を呼ぶとやめる */
  onChange(listener: () => void): () => void;
}

/** GitHub の REST API が返す PR */
export type ApiPull = {
  number: number;
  title: string;
  updated_at: string;
  head: { ref: string; sha: string; repo: { full_name: string } | null };
  base: { repo: { full_name: string } };
};

export function toPullRequests(pulls: ApiPull[]): PullRequest[] {
  return pulls
    .filter((pull) => pull.head.repo?.full_name === pull.base.repo.full_name)
    .map((pull) => ({ number: pull.number, title: pull.title, branch: pull.head.ref, sha: pull.head.sha, updatedAt: pull.updated_at }));
}

const marker = "<!-- wis-preview -->";
export type ApiComment = { id: number; body: string };

/** 自分のコメントを目印で見分け、書くか、書き換えるか、何もしないかを決める */
export async function upsertComment(
  comments: ApiComment[],
  body: string,
  write: { create: (body: string) => Promise<unknown>; update: (id: number, body: string) => Promise<unknown> },
): Promise<void> {
  const text = `${marker}\n${body}`;
  const mine = comments.find((item) => item.body.startsWith(marker));
  if (mine?.body === text) return;
  await (mine ? write.update(mine.id, text) : write.create(text));
}
