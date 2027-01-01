// GitHub のブランチの先頭を取ってきてビルドし、端末に入れるアプリを切り替える（ADR 0027）。動いている受付は、自分で気づいて入れ替える。
// 使い方: make app APP_REPO=<owner/name> APP_BRANCH=<ブランチ> APP_DIR=<フォルダ> [APP_SCHEME=<スキーム>]
// 2 回目からは make app だけでよい。前と変えるものだけを渡す。
import { messageOf } from "./shared/errors.ts";
import { updateApp } from "./apps/appBuilder.ts";
import { AppStore } from "./apps/appStore.ts";
import type { AppSource } from "./apps/buildWorkspace.ts";
import { config } from "./config.ts";

const { APP_REPO, APP_BRANCH, APP_DIR, APP_SCHEME } = process.env;
const store = new AppStore(config.appStoreDir);

function requestedSource(): AppSource {
  const saved = store.source();
  const repo = APP_REPO || saved?.repo;
  if (!repo) throw new Error("最初は取得元を渡す。例: make app APP_REPO=owner/name APP_BRANCH=main APP_DIR=.");
  // 別のアプリを指定されたら、前のアプリのフォルダやスキームは使わない
  const same = repo === saved?.repo && (!APP_DIR || APP_DIR === saved.dir) ? saved : undefined;
  return { repo, branch: APP_BRANCH || same?.branch || "main", dir: APP_DIR || same?.dir || ".", scheme: APP_SCHEME || same?.scheme };
}

process.on("SIGINT", () => process.exit(130));
process.on("SIGTERM", () => process.exit(143));
try {
  const started = Date.now();
  const { app, built } = await updateApp({ store, source: requestedSource(), onProgress: console.log });
  const seconds = Math.round((Date.now() - started) / 1000);
  console.log(`${app.branch} の ${app.commit.slice(0, 7)} に切り替えた（${built ? "" : "ビルド済み。"}${seconds} 秒）。空いている端末から順に入れ替わる`);
} catch (error) {
  console.error(messageOf(error));
  process.exit(1);
}
