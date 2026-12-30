import { spawn } from "node:child_process";
import { closeSync, existsSync, mkdirSync, openSync, readdirSync, readFileSync, realpathSync, rmSync, writeSync } from "node:fs";
import { basename, join, sep } from "node:path";
import type { AppSource, AppStore, BuiltApp } from "./appStore.ts";

const gitTimeoutMs = 5 * 60_000;
const buildTimeoutMs = 30 * 60_000;

export type UpdateOptions = {
  store: AppStore;
  source: AppSource;
  /** テストで差し替える */
  xcodebuild?: string[];
  onProgress?: (message: string) => void;
};

/**
 * ブランチの先頭を取ってきてビルドし、端末に入れるアプリを切り替える（ADR 0027）。
 * 途中で失敗したら、今のアプリも登録も変えない。
 */
export async function updateApp({ store, source, xcodebuild = ["/usr/bin/xcrun", "xcodebuild"], onProgress = () => {} }: UpdateOptions): Promise<{ app: BuiltApp; built: boolean }> {
  const url = repositoryUrl(source.repo);
  const unlock = store.lock();
  try {
    const work = store.workDirectory(source);
    onProgress(`${source.repo} の ${source.branch} を取得している…`);
    const checkout = join(work, "repository");
    const commit = await fetchBranch(url, source.branch, checkout, join(work, "git.log"));

    const { container, scheme } = findProject(checkout, source);
    const resolved = { ...source, scheme };
    const existing = store.find(resolved, commit);
    if (existing) return { app: store.publish(resolved, commit, existing), built: false };

    onProgress(`${commit.slice(0, 7)} をビルドしている…`);
    const app = await build({ xcodebuild, container, scheme, commit, branch: source.branch, work });
    return { app: store.publish(resolved, commit, store.add(resolved, commit, app)), built: true };
  } finally {
    unlock();
  }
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

async function fetchBranch(url: string, branch: string, checkout: string, log: string): Promise<string> {
  // .git の場所を明示する。省くと、壊れていたときに、外側のリポジトリ（このリポジトリ自身）を操作してしまう
  const git = (...args: string[]) => run(["git", "-C", checkout, `--git-dir=${join(checkout, ".git")}`, `--work-tree=${checkout}`, ...args], { log, timeoutMs: gitTimeoutMs });
  mkdirSync(checkout, { recursive: true });
  rmSync(log, { force: true });
  try {
    if (!existsSync(join(checkout, ".git"))) await git("init", "--quiet");
    await git("fetch", "--quiet", "--depth", "1", "--no-tags", "--force", url, `refs/heads/${branch}`);
    await git("checkout", "--quiet", "--force", "--detach", "FETCH_HEAD");
    await git("clean", "--quiet", "-ffdx");
    return (await git("rev-parse", "HEAD")).trim();
  } catch (error) {
    throw new Error(`${url} の ${branch} を取得できなかった。リポジトリとブランチの名前、読み取りの権限（gh auth status）を確かめる\n${tail(log, 5)}`, { cause: error });
  }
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
    throw new Error(`${commit.slice(0, 7)} をビルドできなかった（${error instanceof Error ? error.message : error}）\n${errors.join("\n") || tail(log, 20)}\n全部のログ: ${log}`, { cause: error });
  }
  const built = apps();
  const app = built.length === 1 ? built[0] : built.find((name) => name === `${scheme}.app`);
  if (!app) throw new Error(built.length === 0 ? `スキーム ${scheme} から .app ができなかった` : `.app が ${built.length} つでき、どれを使うか決められない: ${built.join("、")}`);
  return join(products, app);
}

/** コマンドを実行し、出力をログに足す。標準出力を返す */
function run(command: string[], { log, timeoutMs }: { log: string; timeoutMs: number }): Promise<string> {
  const [file, ...args] = command;
  const fd = openSync(log, "a");
  return new Promise<string>((resolve, reject) => {
    // 子も含めて止められるよう、別のプロセスグループにする。認証が無いときに、入力を待って止まらないようにする
    const child = spawn(file!, args, { stdio: ["ignore", "pipe", fd], detached: true, env: { ...process.env, GIT_TERMINAL_PROMPT: "0" } });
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
