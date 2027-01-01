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
  return {
    listOpen: () => current().listOpen(),
    comment: async (number, body) => {
      if (comment === true || (comment === "auto" && app.isConfigured())) await current().comment(number, body);
    },
    // Check Run は GitHub App でしか作れない
    reportCheck: async (check) => {
      if (app.isConfigured()) await viaApp.reportCheck(check);
    },
    gitToken: async () => (app.isConfigured() ? app.api.installationToken(repo) : undefined),
    onChange: (listener) => app.credentials.onChange(listener),
  };
}
