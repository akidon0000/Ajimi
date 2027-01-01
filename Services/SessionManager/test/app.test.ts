import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";
import { repositoryUrl, updateApp, buildBranch } from "../src/apps/appBuilder.ts";
import { AppStore } from "../src/apps/appStore.ts";
import type { AppSource } from "../src/apps/buildWorkspace.ts";
import type { AgentClient } from "../src/hosts/agent.ts";
import { LocalHost } from "../src/hosts/localHost.ts";
import { BuildError } from "../src/shared/errors.ts";
import { FakeAgent, tick } from "./fakes.ts";

/** xcodebuild の代わり。渡された引数を残し、プロジェクトの隣の message.txt を入れた .app を作る */
const fakeXcodebuild = `#!/bin/bash
echo "$@" >> "$(dirname "$0")/calls"
while [[ $# -gt 0 ]]; do
  case "$1" in -project) project="$2";; -scheme) scheme="$2";; -derivedDataPath) derived="$2";; esac
  shift
done
message="$(cat "$(dirname "$project")/message.txt")"
if [[ "$message" == broken ]]; then
  echo "note: compiling"
  echo "View.swift:3:1: error: cannot find 'x' in scope"
  echo "** BUILD FAILED **"
  exit 65
fi
out="$derived/Build/Products/Debug-iphonesimulator/$scheme.app"
mkdir -p "$out" && echo "$message" > "$out/message.txt"
`;

function setup(t: TestContext) {
  const root = realpathSync(mkdtempSync(join(tmpdir(), "wis-app-")));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const origin = join(root, "origin");
  const git = (...args: string[]) => execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "core.hooksPath=/dev/null", ...args], { cwd: origin, encoding: "utf8" }).trim();
  mkdirSync(join(origin, "Apps/Sample/Sample.xcodeproj"), { recursive: true });
  writeFileSync(join(origin, "Apps/Sample/Sample.xcodeproj/project.pbxproj"), "");
  git("init", "-q", "-b", "main");
  const push = (message: string, branch = "demo") => {
    git("checkout", "-q", "-B", branch);
    writeFileSync(join(origin, "Apps/Sample/message.txt"), message);
    git("add", "-A");
    git("commit", "-qm", message);
    return git("rev-parse", "HEAD");
  };
  const xcodebuild = join(root, "xcodebuild");
  writeFileSync(xcodebuild, fakeXcodebuild, { mode: 0o755 });
  const store = new AppStore(join(root, "store"));
  const source: AppSource = { repo: origin, branch: "demo", dir: "Apps/Sample" };
  return {
    root,
    store,
    source,
    push,
    update: (change: Partial<AppSource> = {}) => updateApp({ store, source: { ...source, ...change }, xcodebuild: [xcodebuild] }),
    calls: () => (existsSync(join(root, "calls")) ? readFileSync(join(root, "calls"), "utf8").trim().split("\n") : []),
    message: () => readFileSync(join(store.current()!.path, "message.txt"), "utf8").trim(),
  };
}

test("ブランチの先頭を取ってきてビルドし、今のアプリにする", async (t) => {
  const { store, source, push, update, calls, message } = setup(t);
  const commit = push("one");
  await update();
  assert.equal(message(), "one");
  assert.equal(store.current()!.commit, commit);
  assert.equal(store.current()!.branch, "demo");
  assert.match(calls()[0]!, new RegExp(`WIS_GIT_BRANCH=demo WIS_GIT_COMMIT=${commit}`));
  assert.deepEqual(store.source(), { ...source, scheme: "Sample" });
});

test("ビルドの結果に、コミットの件名が入る。本文は入れない", async (t) => {
  const { root, store, source, push } = setup(t);
  const commit = push("一覧を直す\n\n本文");
  const result = await buildBranch({ workspace: store, source, xcodebuild: [join(root, "xcodebuild")] }, ({ commit, subject }) => ({ commit, subject }));
  assert.deepEqual(result, { commit, subject: "一覧を直す" });
});

test("push したあとにもう一度更新すると、新しいアプリになる。別の場所に置き、前のアプリは壊さない", async (t) => {
  const { store, push, update, message } = setup(t);
  push("one");
  await update();
  const before = store.current()!.path;
  push("two");
  await update();
  assert.equal(message(), "two");
  assert.equal(readFileSync(join(before, "message.txt"), "utf8").trim(), "one");
});

test("同じコミットなら、ビルドし直さない", async (t) => {
  const { push, update, calls } = setup(t);
  push("one");
  assert.equal((await update()).built, true);
  assert.equal((await update()).built, false);
  assert.equal(calls().length, 1);
});

test("ほかのブランチへの push は使わない", async (t) => {
  const { push, update, message } = setup(t);
  push("one");
  push("other", "main");
  await update();
  assert.equal(message(), "one");
});

test("履歴を書き換えて push されても、先頭に合わせる", async (t) => {
  const { root, push, update, message } = setup(t);
  push("one");
  await update();
  execFileSync("git", ["checkout", "-q", "--orphan", "fresh"], { cwd: join(root, "origin") });
  execFileSync("git", ["branch", "-qD", "demo"], { cwd: join(root, "origin") });
  push("rewritten");
  await update();
  assert.equal(message(), "rewritten");
});

test("ビルドに失敗したら、理由を出し、前のアプリと登録を残す", async (t) => {
  const { store, push, update, message } = setup(t);
  push("one");
  await update();
  const before = store.current();
  push("broken");
  await assert.rejects(update(), (error) => error instanceof BuildError && error.subject === "broken" && /cannot find 'x' in scope/.test(error.message));
  assert.deepEqual(store.current(), before);
  assert.equal(message(), "one");
});

test("取得できないときは、前のアプリと登録を残す", async (t) => {
  const { store, source, push, update } = setup(t);
  push("one");
  await update();
  await assert.rejects(update({ branch: "nothing" }), /取得できなかった/);
  assert.equal(store.current()!.branch, "demo");
  assert.equal(store.source()!.branch, source.branch);
});

test("フォルダに Xcode のプロジェクトが無ければ、そう伝える", async (t) => {
  const { push, update } = setup(t);
  push("one");
  await assert.rejects(update({ dir: "Apps" }), /プロジェクトがない/);
  await assert.rejects(update({ dir: "../.." }), /リポジトリの外/);
});

test("新しい 5 つだけを残す", async (t) => {
  const { store, push, update } = setup(t);
  const paths: string[] = [];
  for (let i = 0; i < 6; i++) {
    push(`v${i}`);
    await update();
    paths.push(store.current()!.path);
  }
  assert.deepEqual(paths.map((p) => existsSync(p)), [false, true, true, true, true, true]);
});

test("古いコミットに戻しても、そのアプリは消さない", async (t) => {
  const { root, store, push, update, message } = setup(t);
  const first = push("v0");
  await update();
  for (let i = 1; i < 5; i++) {
    push(`v${i}`);
    await update();
  }
  execFileSync("git", ["reset", "-q", "--hard", first], { cwd: join(root, "origin") });
  await update();
  push("v5");
  await update();
  execFileSync("git", ["reset", "-q", "--hard", first], { cwd: join(root, "origin") });
  await update();
  assert.equal(message(), "v0");
  assert.ok(existsSync(store.current()!.path));
});

test("同時に 2 つは更新しない", async (t) => {
  const { push, update } = setup(t);
  push("one");
  const first = update();
  await assert.rejects(update(), /別の更新/);
  await first;
  await update();
});

test("リポジトリの書き方。URL にトークンを入れたものは断る", () => {
  assert.equal(repositoryUrl("akidon0000/web-ios-simulator"), "https://github.com/akidon0000/web-ios-simulator.git");
  assert.equal(repositoryUrl("git@github.com:a/b.git"), "git@github.com:a/b.git");
  assert.equal(repositoryUrl("/tmp/x"), "/tmp/x");
  assert.throws(() => repositoryUrl("https://secret@github.com/a/b.git"), (e: Error) => /トークン/.test(e.message) && !e.message.includes("secret"));
  assert.throws(() => repositoryUrl("--upload-pack=x"), /リポジトリ/);
});

test("今のアプリが変わったら知らせる", async (t) => {
  const { store, push, update } = setup(t);
  const changed = new Promise<void>((done) => t.after(store.watch(done, 20)));
  push("one");
  await update();
  await changed;
  assert.ok(store.current());
});

test("取得用のフォルダの .git が壊れていても、外側のリポジトリには触らない", async (t) => {
  const { root, store, source, push, update } = setup(t);
  // 実際の置き場（.data）は、このリポジトリの中にある
  execFileSync("git", ["init", "-q", "-b", "outer", root]);
  push("one");
  await update();
  const checkout = join(store.workDirectory(source), "repository");
  rmSync(join(checkout, ".git/HEAD"));
  await assert.rejects(update(), /取得できなかった/);
  assert.equal(readFileSync(join(root, ".git/HEAD"), "utf8").trim(), "ref: refs/heads/outer");
  assert.equal(existsSync(join(root, ".git/FETCH_HEAD")), false);
});

test("動いている受付は、更新に気づいて端末を準備し直し、借りた人にはその端末に入れたアプリを起動する", async (t) => {
  const { store, push, update } = setup(t);
  push("one");
  await update();
  const first = store.current()!.path;
  const agent = new FakeAgent({ autoPrepare: true });
  const host = new LocalHost({ size: 1, createAgent: () => agent as unknown as AgentClient, app: { path: () => store.current()?.path, watch: (f) => store.watch(f, 20) } }).start();
  t.after(() => host.shutdown());
  await tick();
  await tick();
  const lease = host.acquire()!;
  push("two");
  await update();
  const second = store.current()!.path;
  await new Promise((done) => setTimeout(done, 100));
  assert.deepEqual(agent.prepares().map((p) => p.appPath), [first]); // 使用中は触らない
  lease.start({});
  assert.equal((agent.commands("start")[0] as { appPath?: string }).appPath, first);
  lease.release();
  await tick();
  await tick();
  host.acquire()!.start({});
  assert.equal((agent.commands("start")[1] as { appPath?: string }).appPath, second);
});

test("空いている端末は、更新に気づいて準備し直す", async (t) => {
  const { store, push, update } = setup(t);
  const agent = new FakeAgent({ autoPrepare: true });
  const host = new LocalHost({ size: 1, createAgent: () => agent as unknown as AgentClient, app: { path: () => store.current()?.path, watch: (f) => store.watch(f, 20) } }).start();
  t.after(() => host.shutdown());
  await tick();
  push("one");
  await update();
  await new Promise((done) => setTimeout(done, 100));
  assert.deepEqual(agent.prepares().map((p) => p.appPath), [undefined, store.current()!.path]);
});
