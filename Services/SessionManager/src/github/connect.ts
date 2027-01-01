import { GitHubApiError } from "./api.ts";
import type { GitHubApp } from "./app.ts";
import { AppPullRequests } from "./appPullRequests.ts";
import { GhPullRequests } from "./ghPullRequests.ts";
import type { PullRequestHost } from "./pullRequests.ts";

/**
 * リポジトリにつなぐ。GitHub App が設定されていればそれで、無ければこの Mac の gh で呼ぶ。
 * 動いている間に管理画面から設定できるので、呼ぶたびに選び直す。
 * comment は、true: いつもコメントする、false: しない、"auto": GitHub App のときだけする。
 */
export function connectPullRequests(options: { repo: string; app: GitHubApp; comment: boolean | "auto" }): PullRequestHost {
  const { repo, app, comment } = options;
  const viaApp = new AppPullRequests(app, repo);
  const viaGh = new GhPullRequests(repo);
  const current = () => (app.isConfigured() ? viaApp : viaGh);
  /** 前に作った GitHub App には、Actions を読む権限が無い。足されるまでは gh で読む */
  const readActions = async <T>(read: (host: AppPullRequests | GhPullRequests) => Promise<T>): Promise<T> => {
    try {
      return await read(current());
    } catch (error) {
      if (!(error instanceof GitHubApiError) || error.status !== 403) throw error;
      return read(viaGh).catch(() => {
        throw new Error(`GitHub App に Actions を読む権限（Actions: Read-only）が無く、gh でも読めない（Docs/server/Publish.md）`);
      });
    }
  };
  return {
    listOpen: () => current().listOpen(),
    comment: async (number, body) => {
      if (comment === true || (comment === "auto" && app.isConfigured())) await current().comment(number, body);
    },
    // Check Run は GitHub App でしか作れない
    reportCheck: async (check) => {
      if (app.isConfigured()) await viaApp.reportCheck(check);
    },
    listBuilds: () => readActions((host) => host.listBuilds()),
    downloadArtifact: (id, file) => readActions((host) => host.downloadArtifact(id, file)),
    onChange: (listener) => app.credentials.onChange(listener),
  };
}
