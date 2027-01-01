import { createHash } from "node:crypto";
import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { LockedError, lockFile } from "../shared/fileLock.ts";

/** アプリの取得元（ADR 0026） */
export type AppSource = {
  /** `owner/name`、または git の URL */
  repo: string;
  branch: string;
  /** リポジトリの中の、Xcode のプロジェクトがあるフォルダ */
  dir: string;
  /** 省くと、プロジェクトと同じ名前 */
  scheme?: string;
};

export const shortHash = (...values: string[]) => createHash("sha256").update(JSON.stringify(values)).digest("hex").slice(0, 8);

/** 取得とビルドに使うフォルダ。`work/<取得元>/` に Git の複製と DerivedData を置く */
export class BuildWorkspace {
  readonly directory: string;

  constructor(directory: string) {
    this.directory = directory;
  }

  /** ブランチを変えても、同じものを使い回す。2 回目からは差分だけのビルドになる */
  workDirectory(source: AppSource): string {
    const directory = join(this.directory, "work", shortHash(source.repo, source.dir));
    mkdirSync(directory, { recursive: true });
    return directory;
  }

  /** 取得とビルドを 1 つだけにする。戻り値を呼ぶと外れる */
  lock(): () => void {
    mkdirSync(this.directory, { recursive: true });
    try {
      return lockFile(join(this.directory, "update.lock"));
    } catch (error) {
      if (error instanceof LockedError) throw new Error("別の更新が進んでいる。終わってからもう一度実行する");
      throw error;
    }
  }
}
