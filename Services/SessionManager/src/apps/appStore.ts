import { existsSync, readdirSync, readFileSync, rmSync, statSync, unwatchFile, utimesSync, watchFile } from "node:fs";
import { join } from "node:path";
import { BuildWorkspace, shortHash, type AppSource } from "./buildWorkspace.ts";
import { placeApp, writeJson } from "../shared/files.ts";

/** ビルドの済んだアプリ */
export type BuiltApp = { path: string; repo: string; branch: string; commit: string; builtAt: string };

/** 残しておく版の数 */
const keepVersions = 5;

/**
 * ビルドしたアプリの置き場（ADR 0027）。更新するコマンドが書き、受付が読む。別々のプロセスなので、ファイルでやり取りする。
 * - `source.json`: 最後に成功した取得元
 * - `current.json`: 今、端末に入れるアプリ
 * - `versions/<取得元>-<コミット>/`: ビルドしたアプリ
 */
export class AppStore extends BuildWorkspace {
  source(): AppSource | undefined {
    return this.read<AppSource>("source.json");
  }

  current(): BuiltApp | undefined {
    return this.read<BuiltApp>("current.json");
  }

  /** そのコミットをビルドしたものがあれば返す */
  find(source: AppSource, commit: string): string | undefined {
    const directory = this.versionDirectory(source, commit);
    if (!existsSync(directory)) return undefined;
    const app = readdirSync(directory).find((name) => name.endsWith(".app"));
    return app && join(directory, app);
  }

  /** ビルドした .app を取り込む */
  add(source: AppSource, commit: string, app: string): string {
    return placeApp(app, this.versionDirectory(source, commit));
  }

  /** 端末に入れるアプリを切り替え、古い版を消す */
  publish(source: AppSource, commit: string, path: string): BuiltApp {
    const app: BuiltApp = { path, repo: source.repo, branch: source.branch, commit, builtAt: new Date().toISOString() };
    const directory = this.versionDirectory(source, commit);
    utimesSync(directory, new Date(), new Date()); // 使った順に残すため
    writeJson(join(this.directory, "source.json"), source);
    writeJson(join(this.directory, "current.json"), app);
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

  private versionDirectory(source: AppSource, commit: string): string {
    return join(this.directory, "versions", `${shortHash(source.repo, source.branch, source.dir, source.scheme ?? "")}-${commit.slice(0, 12)}`);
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
}
