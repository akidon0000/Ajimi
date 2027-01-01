// GitHub からの Webhook の署名の確認と読み取り（ADR 0029）。
import { createHmac, timingSafeEqual } from "node:crypto";
import type { PullRequest } from "./pullRequests.ts";

export type WebhookEvent =
  | { kind: "ping" }
  | { kind: "pr_upsert"; repo: string; pr: PullRequest }
  | { kind: "pr_closed"; repo: string; number: number }
  | { kind: "check_rerequested"; repo: string; headSha: string; numbers: number[] }
  | { kind: "ignored"; reason: string };

/** GitHub Webhook の X-Hub-Signature-256（HMAC-SHA256）を定数時間で検証する */
export function verifyWebhookSignature(secret: string, rawBody: Buffer, signatureHeader: string | undefined): boolean {
  if (!secret || !signatureHeader || !signatureHeader.startsWith("sha256=")) return false;
  const expected = Buffer.from(`sha256=${createHmac("sha256", secret).update(rawBody).digest("hex")}`, "utf8");
  const actual = Buffer.from(signatureHeader, "utf8");
  if (expected.length !== actual.length) return false;
  return timingSafeEqual(expected, actual);
}

/** GitHub の Webhook ペイロードを解釈する。フォークからの PR はここで弾く */
export function parseWebhookEvent(eventName: string | undefined, payload: unknown): WebhookEvent {
  if (eventName === "ping") return { kind: "ping" };
  const body = (payload ?? {}) as Record<string, unknown>;
  const repoObj = body.repository as { full_name?: string } | undefined;
  const repo = repoObj?.full_name;
  if (!repo) return { kind: "ignored", reason: "no-repository" };

  if (eventName === "pull_request") {
    const action = body.action as string | undefined;
    const pr = body.pull_request as {
      number?: number;
      title?: string;
      updated_at?: string;
      state?: string;
      head?: { ref?: string; sha?: string; repo?: { full_name?: string } | null };
      base?: { repo?: { full_name?: string } };
    } | undefined;
    if (!pr?.number) return { kind: "ignored", reason: "no-pr-number" };
    if (action === "closed" || pr.state === "closed") {
      return { kind: "pr_closed", repo, number: pr.number };
    }
    if (action === "opened" || action === "synchronize" || action === "reopened" || action === "edited") {
      if (!pr.head?.repo?.full_name || pr.head.repo.full_name !== pr.base?.repo?.full_name) {
        return { kind: "ignored", reason: "fork-pr" };
      }
      if (!pr.head.ref || !pr.head.sha) return { kind: "ignored", reason: "incomplete-pr" };
      return {
        kind: "pr_upsert",
        repo,
        pr: {
          number: pr.number,
          title: pr.title ?? `PR #${pr.number}`,
          branch: pr.head.ref,
          sha: pr.head.sha,
          updatedAt: pr.updated_at ?? new Date().toISOString(),
        },
      };
    }
    return { kind: "ignored", reason: `pr-action:${action ?? "unknown"}` };
  }

  if (eventName === "check_run") {
    const action = body.action as string | undefined;
    const checkRun = body.check_run as {
      head_sha?: string;
      pull_requests?: { number?: number }[];
    } | undefined;
    if (action === "rerequested" && checkRun?.head_sha) {
      const numbers = (checkRun.pull_requests ?? []).map((p) => p.number).filter((n): n is number => typeof n === "number");
      return { kind: "check_rerequested", repo, headSha: checkRun.head_sha, numbers };
    }
    return { kind: "ignored", reason: `check_run-action:${action ?? "unknown"}` };
  }

  return { kind: "ignored", reason: `event:${eventName ?? "unknown"}` };
}
