import { spawn } from "node:child_process";
import { closeSync, existsSync, mkdirSync, openSync, readdirSync, readFileSync, realpathSync, rmSync, writeSync } from "node:fs";
import { basename, join, sep } from "node:path";
import { BuildError, messageOf } from "../shared/errors.ts";
import type { AppStore, BuiltApp } from "./appStore.ts";
import type { AppSource, BuildWorkspace } from "./buildWorkspace.ts";

const gitTimeoutMs = 5 * 60_000;
const buildTimeoutMs = 30 * 60_000;

export type BuildOptions = {
  workspace: BuildWorkspace;
  source: AppSource;
  /** GitHub App の Installation Access Token。URL や引数に残さず環境変数の HTTP ヘッダーで渡す（ADR 0029） */
  gitToken?: () => Promise<string | undefined>;
  /** すでにビルドしたものがあれば、その場所を返す */
  find?: (source: AppSource, commit: string) => string | undefined;
  /** テストで差し替える */
  xcodebuild?: string[];
  onProgress?: (message: string) => void;
};

/** source は、スキームを決めたあとの取得元。path は次のビルドで上書きされるので、残すものは写す */
export type BuildResult = { source: AppSource; commit: string; /** コミットメッセージの件名 */ subject: string; path: string; built: boolean };

/** ブランチの先頭を取ってきてビルドする。use は、ほかのビルドが始まらないうちに、できたものを受け取る */
export async function buildBranch<T>(options: BuildOptions, use: (result: BuildResult) => T): Promise<T> {
  const { workspace, gitToken, find, xcodebuild = ["/usr/bin/xcrun", "xcodebuild"], onProgress = () => {} } = options;
  const { repo, branch } = options.source;
  const url = repositoryUrl(repo);
  const unlock = workspace.lock();
  try {
    const work = workspace.workDirectory(options.source);
    onProgress(`${repo} の ${branch} を取得している…`);
    const checkout = join(work, "repository");
    const { commit, subject } = await fetchBranch(url, branch, checkout, join(work, "git.log"), await gitToken?.());

    try {
      const { container, scheme } = findProject(checkout, options.source);
      const source = { ...options.source, scheme };
      const existing = find?.(source, commit);
      if (existing) return use({ source, commit, subject, path: existing, built: false });

      onProgress(`${commit.slice(0, 7)} をビルドしている…`);
      const path = await build({ xcodebuild, container, scheme, commit, branch, work });
      return use({ source, commit, subject, path, built: true });
    } catch (error) {
      throw new BuildError(subject, error);
    }
  } finally {
    unlock();
  }
}

/**
 * ブランチの先頭をビルドし、端末に入れるアプリを切り替える（ADR 0027）。
 * 途中で失敗したら、今のアプリも登録も変えない。
 */
export function updateApp({ store, ...options }: Omit<BuildOptions, "workspace" | "find"> & { store: AppStore }): Promise<{ app: BuiltApp; built: boolean }> {
  return buildBranch({ ...options, workspace: store, find: (source, commit) => store.find(source, commit) }, ({ source, commit, path, built }) => ({
    app: store.publish(source, commit, built ? store.add(source, commit, path) : path),
    built,
  }));
}

/** `owner/name` は GitHub とみなす。取得には、この Mac の Git に設定済みの認証を使う */
export function repositoryUrl(repo: string): string {
  if (/^[\w-][\w.-]*\/[\w.-]+$/.test(repo)) return `https://github.com/${repo}.git`;
  if (URL.canParse(repo)) {
    const { protocol, username, password } = new URL(repo);
    // 登録したファイルやログにトークンが残らないようにする
    if (protocol.startsWith("http") && (username || password)) throw new Error("リポジトリの URL にトークンを入れない。認証は `gh auth login` で設定する");
    return repo;
  }
  if (repo.startsWith("/") || /^[\w.-]+@[\w.-]+:/.test(repo)) return repo;
  throw new Error(`リポジトリは owner/name か git の URL で指定する: ${repo}`);
}

async function fetchBranch(url: string, branch: string, checkout: string, log: string, token?: string): Promise<{ commit: string; subject: string }> {
  const extraEnv = gitAuthEnv(url, token);
  // .git の場所を明示する。省くと、壊れていたときに、外側のリポジトリ（このリポジトリ自身）を操作してしまう
  const git = (...args: string[]) =>
    run(["git", "-C", checkout, `--git-dir=${join(checkout, ".git")}`, `--work-tree=${checkout}`, ...args], { log, timeoutMs: gitTimeoutMs, extraEnv });
  mkdirSync(checkout, { recursive: true });
  rmSync(log, { force: true });
  try {
    if (!existsSync(join(checkout, ".git"))) await git("init", "--quiet");
    await git("fetch", "--quiet", "--depth", "1", "--no-tags", "--force", url, `refs/heads/${branch}`);
    await git("checkout", "--quiet", "--force", "--detach", "FETCH_HEAD");
    await git("clean", "--quiet", "-ffdx");
    const [commit = "", subject = ""] = (await git("log", "-1", "--format=%H%n%s")).split("\n");
    return { commit, subject };
  } catch (error) {
    const authHint = token ? "GitHub App のリポジトリ読み取り権限（contents: read）" : "読み取りの権限（gh auth status）";
    throw new Error(`${url} の ${branch} を取得できなかった。リポジトリとブランチの名前、${authHint}を確かめる\n${tail(log, 5)}`, { cause: error });
  }
}

function gitAuthEnv(url: string, token: string | undefined): Record<string, string> | undefined {
  if (!token || !URL.canParse(url)) return undefined;
  const parsed = new URL(url);
  if (parsed.protocol !== "https:" && parsed.protocol !== "http:") return undefined;
  const basic = Buffer.from(`x-access-token:${token}`).toString("base64");
  return {
    GIT_CONFIG_COUNT: "1",
    GIT_CONFIG_KEY_0: `http.${parsed.origin}/.extraheader`,
    GIT_CONFIG_VALUE_0: `AUTHORIZATION: basic ${basic}`,
  };
}

function findProject(checkout: string, { dir, scheme }: AppSource): { container: string; scheme: string } {
  const root = realpathSync(checkout);
  const directory = join(root, dir);
  if (directory !== root && !directory.startsWith(root + sep)) throw new Error(`リポジトリの外のフォルダは使えない: ${dir}`);
  const names = existsSync(directory) ? readdirSync(directory) : [];
  for (const kind of [".xcworkspace", ".xcodeproj"]) {
    const found = names.filter((name) => name.endsWith(kind));
    if (found.length > 1) throw new Error(`${dir} に ${kind} が ${found.length} つある。1 つだけのフォルダを指定する`);
    if (found[0]) return { container: join(directory, found[0]), scheme: scheme ?? basename(found[0], kind) };
  }
  throw new Error(`${dir} に Xcode のプロジェクトがない`);
}

async function build(options: { xcodebuild: string[]; container: string; scheme: string; branch: string; commit: string; work: string }): Promise<string> {
  const { xcodebuild, container, scheme, branch, commit, work } = options;
  const derivedData = join(work, "DerivedData");
  const products = join(derivedData, "Build/Products/Debug-iphonesimulator");
  const log = join(work, "build.log");
  const apps = () => (existsSync(products) ? readdirSync(products).filter((name) => name.endsWith(".app")) : []);
  // 前のビルドの .app を、今回のものと取り違えない
  for (const app of apps()) rmSync(join(products, app), { recursive: true, force: true });
  rmSync(log, { force: true });
  try {
    await run(
      [
        ...xcodebuild,
        container.endsWith(".xcworkspace") ? "-workspace" : "-project", container,
        "-scheme", scheme,
        "-configuration", "Debug",
        "-destination", "generic/platform=iOS Simulator",
        "-derivedDataPath", derivedData,
        "ARCHS=arm64",
        // アプリの Info.plist に $(WIS_GIT_COMMIT) と書くと、どのコミットかを画面に出せる
        `WIS_GIT_BRANCH=${branch}`,
        `WIS_GIT_COMMIT=${commit}`,
        "build",
      ],
      { log, timeoutMs: buildTimeoutMs },
    );
  } catch (error) {
    const errors = [...new Set(readFileSync(log, "utf8").split("\n").filter((line) => /(^|\s)error: /.test(line)))].slice(0, 10);
    throw new Error(`${commit.slice(0, 7)} をビルドできなかった（${messageOf(error)}）\n${errors.join("\n") || tail(log, 20)}\n全部のログ: ${log}`, { cause: error });
  }
  const built = apps();
  const app = built.length === 1 ? built[0] : built.find((name) => name === `${scheme}.app`);
  if (!app) throw new Error(built.length === 0 ? `スキーム ${scheme} から .app ができなかった` : `.app が ${built.length} つでき、どれを使うか決められない: ${built.join("、")}`);
  return join(products, app);
}

/** コマンドを実行し、出力をログに足す。標準出力を返す */
function run(command: string[], { log, timeoutMs, extraEnv }: { log: string; timeoutMs: number; extraEnv?: Record<string, string> }): Promise<string> {
  const [file, ...args] = command;
  const fd = openSync(log, "a");
  return new Promise<string>((resolve, reject) => {
    // 子も含めて止められるよう、別のプロセスグループにする。認証が無いときに、入力を待って止まらないようにする
    const child = spawn(file!, args, { stdio: ["ignore", "pipe", fd], detached: true, env: { ...process.env, ...extraEnv, GIT_TERMINAL_PROMPT: "0" } });
    const kill = () => {
      try {
        process.kill(-child.pid!, "SIGTERM");
      } catch {
        // もう終わっている
      }
    };
    let timedOut = false;
    const timer = setTimeout(() => {
      timedOut = true;
      kill();
    }, timeoutMs);
    process.once("exit", kill);
    const chunks: Buffer[] = [];
    child.stdout!.on("data", (chunk: Buffer) => {
      chunks.push(chunk);
      writeSync(fd, chunk);
    });
    const finish = (error?: Error) => {
      clearTimeout(timer);
      process.off("exit", kill);
      if (error) reject(error);
      else resolve(Buffer.concat(chunks).toString());
    };
    child.on("error", finish);
    child.on("close", (code) => finish(timedOut ? new Error(`${timeoutMs / 60_000} 分で打ち切った`) : code === 0 ? undefined : new Error(`終了コード ${code}`)));
  }).finally(() => closeSync(fd));
}

function tail(file: string, lines: number): string {
  return existsSync(file) ? readFileSync(file, "utf8").trim().split("\n").slice(-lines).join("\n") : "";
}
