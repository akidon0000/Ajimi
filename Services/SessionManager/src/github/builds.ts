// GitHub Actions がビルドした PR のアプリを探す（ADR 0039）。
import type { PullRequest } from "./pullRequests.ts";

/** ワークフローのファイル名と成果物の名前。Tools/ajimi-workflow.yml と、Mac アプリの GitHub.swift にそろえる */
export const workflowFile = "ajimi.yml";
export const artifactName = "ajimi-app";

/** GitHub の REST API が返す、ワークフローの実行 */
export type ApiRun = {
  status: string;
  conclusion: string | null;
  html_url: string;
  created_at: string;
  head_branch: string | null;
  head_sha: string;
  repository: { id: number };
  head_repository: { id: number } | null;
  head_commit: { message: string } | null;
};

/** GitHub の REST API が返す成果物 */
export type ApiArtifact = {
  id: number;
  expired: boolean;
  created_at: string;
  expires_at: string;
  workflow_run: { repository_id: number; head_repository_id: number; head_branch: string | null; head_sha: string } | null;
};

export type ApiBuilds = { runs: ApiRun[]; artifacts: ApiArtifact[] };

/** PR の先頭のコミットの、GitHub Actions でのビルド */
export type Build = {
  /** none: まだ始まっていない（ワークフローの対象でない PR も、こうなる） */
  state: "none" | "building" | "succeeded" | "failed";
  /** GitHub Actions の画面。ここからビルドし直せる */
  url?: string;
  /** コミットの件名 */
  subject?: string;
  artifact?: { id: number; expiresAt: string; expired: boolean };
};

/** PR と同じリポジトリの、同じブランチ、同じコミットのものだけを選ぶ。ビルドし直すと成果物が増えるので、新しいほうを使う */
export function findBuild(pr: PullRequest, { runs, artifacts }: ApiBuilds): Build {
  const run = newest(runs.filter((item) => item.head_repository?.id === item.repository.id && item.head_branch === pr.branch && item.head_sha === pr.sha));
  const artifact = newest(
    artifacts.filter(({ workflow_run: from }) => from && from.head_repository_id === from.repository_id && from.head_branch === pr.branch && from.head_sha === pr.sha),
  );
  return {
    state: !run ? "none" : run.status !== "completed" ? "building" : run.conclusion === "success" ? "succeeded" : "failed",
    url: run?.html_url,
    subject: run?.head_commit?.message.split("\n")[0],
    artifact: artifact && { id: artifact.id, expiresAt: artifact.expires_at, expired: artifact.expired },
  };
}

const newest = <T extends { created_at: string }>(items: T[]): T | undefined => items.toSorted((a, b) => b.created_at.localeCompare(a.created_at))[0];
