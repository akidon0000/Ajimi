import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, statSync, unwatchFile, utimesSync, watchFile, writeFileSync } from "node:fs";
import { basename, join } from "node:path";

/** 端末に入れるアプリの取得元（ADR 0026） */
export type AppSource = {
  /** `owner/name`、または git の URL */
  repo: string;
  branch: string;
  /** リポジトリの中の、Xcode のプロジェクトがあるフォルダ */
  dir: string;
  /** 省くと、プロジェクトと同じ名前 */
  scheme?: string;
};

/** ビルドの済んだアプリ */
export type BuiltApp = { path: string; repo: string; branch: string; commit: string; builtAt: string };

/** 残しておく版の数 */
const keepVersions = 5;

const hash = (...values: string[]) => createHash("sha256").update(JSON.stringify(values)).digest("hex").slice(0, 8);

/**
 * ビルドしたアプリの置き場（ADR 0027）。更新するコマンドが書き、受付が読む。別々のプロセスなので、ファイルでやり取りする。
 * - `source.json`: 最後に成功した取得元
 * - `current.json`: 今、端末に入れるアプリ
 * - `versions/<取得元>-<コミット>/`: ビルドしたアプリ
 * - `work/<取得元>/`: Git の複製と DerivedData
 */
export class AppStore {
  readonly directory: string;

  constructor(directory: string) {
    this.directory = directory;
  }

  source(): AppSource | undefined {
    return this.read<AppSource>("source.json");
  }

  current(): BuiltApp | undefined {
    return this.read<BuiltApp>("current.json");
  }

  /** 取得とビルドに使うフォルダ。ブランチを変えても、同じものを使い回す */
  workDirectory(source: AppSource): string {
    const directory = join(this.directory, "work", hash(source.repo, source.dir));
    mkdirSync(directory, { recursive: true });
    return directory;
  }

  /** そのコミットをビルドしたものがあれば返す */
  find(source: AppSource, commit: string): string | undefined {
    const directory = this.versionDirectory(source, commit);
    if (!existsSync(directory)) return undefined;
    const app = readdirSync(directory).find((name) => name.endsWith(".app"));
    return app && join(directory, app);
  }

  /** ビルドした .app を取り込む。書きかけを見せないよう、写し終えてから名前を変える */
  add(source: AppSource, commit: string, app: string): string {
    const directory = this.versionDirectory(source, commit);
    const partial = `${directory}.partial`;
    rmSync(partial, { recursive: true, force: true });
    mkdirSync(partial, { recursive: true });
    execFileSync("/bin/cp", ["-Rc", app, join(partial, basename(app))]);
    rmSync(directory, { recursive: true, force: true });
    renameSync(partial, directory);
    return join(directory, basename(app));
  }

  /** 端末に入れるアプリを切り替え、古い版を消す */
  publish(source: AppSource, commit: string, path: string): BuiltApp {
    const app: BuiltApp = { path, repo: source.repo, branch: source.branch, commit, builtAt: new Date().toISOString() };
    const directory = this.versionDirectory(source, commit);
    utimesSync(directory, new Date(), new Date()); // 使った順に残すため
    this.write("source.json", source);
    this.write("current.json", app);
    this.prune(directory);
    return app;
  }

  /** 今のアプリが変わるたびに呼ぶ。戻り値を呼ぶとやめる */
  watch(onChange: () => void, intervalMs = 1_000): () => void {
    const file = join(this.directory, "current.json");
    const listener = () => onChange();
    watchFile(file, { interval: intervalMs, persistent: false }, listener);
    return () => unwatchFile(file, listener);
  }

  /** 更新を 1 つだけにする。戻り値を呼ぶと外れる */
  lock(): () => void {
    mkdirSync(this.directory, { recursive: true });
    const file = join(this.directory, "update.lock");
    const claim = () => writeFileSync(file, String(process.pid), { flag: "wx" });
    try {
      claim();
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
      if (isUpdating(Number(readFileSync(file, "utf8")))) throw new Error("別の更新が進んでいる。終わってからもう一度実行する");
      rmSync(file, { force: true }); // 途中で落ちた更新の残り
      claim();
    }
    return () => rmSync(file, { force: true });
  }

  private versionDirectory(source: AppSource, commit: string): string {
    return join(this.directory, "versions", `${hash(source.repo, source.branch, source.dir, source.scheme ?? "")}-${commit.slice(0, 12)}`);
  }

  private prune(current: string): void {
    const root = join(this.directory, "versions");
    const versions = readdirSync(root).map((name) => join(root, name));
    const old = versions.filter((v) => v !== current).sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs);
    for (const version of old.slice(keepVersions - 1)) rmSync(version, { recursive: true, force: true });
  }

  private read<T>(name: string): T | undefined {
    try {
      return JSON.parse(readFileSync(join(this.directory, name), "utf8")) as T;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") return undefined;
      throw error;
    }
  }

  private write(name: string, value: unknown): void {
    const file = join(this.directory, name);
    writeFileSync(`${file}.partial`, `${JSON.stringify(value, null, 2)}\n`);
    renameSync(`${file}.partial`, file);
  }
}

/** その番号で、更新が今も動いているか。番号は使い回されるので、コマンドも見る */
function isUpdating(pid: number): boolean {
  if (pid === process.pid) return true;
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try {
    return /src\/updateApp\.ts/.test(execFileSync("/bin/ps", ["-p", String(pid), "-o", "command="], { encoding: "utf8" }));
  } catch {
    return false; // もう居ない
  }
}
