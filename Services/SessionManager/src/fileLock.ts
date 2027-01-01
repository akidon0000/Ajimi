import { execFileSync } from "node:child_process";
import { readFileSync, rmSync, statSync, writeFileSync } from "node:fs";

/** ファイルの印を、動いている別のプロセス（または自分）が持っている */
export class LockedError extends Error {
  readonly owner: number;
  constructor(owner: number) {
    super(`プロセス ${owner} が使っている`);
    this.owner = owner;
  }
}

/**
 * 番号を書いたファイルで、別々のプロセスが同じものを同時に使わないようにする。戻り値を呼ぶと外れる。
 * 持ち主が途中で落ちた印は引き継ぐ。
 */
export function lockFile(file: string): () => void {
  const claim = () => writeFileSync(file, String(process.pid), { flag: "wx" });
  try {
    claim();
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
    const owner = Number(readFileSync(file, "utf8"));
    if (isOwner(owner, statSync(file).mtimeMs)) throw new LockedError(owner);
    rmSync(file, { force: true });
    claim();
  }
  return () => rmSync(file, { force: true });
}

/**
 * その番号のプロセスが、印を付けた本人か。番号は使い回されるので、印より後に始まったプロセスは別物とみなす。
 * コマンドの名前では見分けない（ファイルを動かすと、気づかないうちに効かなくなるため）。
 */
function isOwner(pid: number, lockedAt: number): boolean {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  let output: string;
  try {
    output = execFileSync("/bin/ps", ["-p", String(pid), "-o", "lstart="], { encoding: "utf8", env: { ...process.env, LC_ALL: "C" } });
  } catch {
    return false; // もう居ない
  }
  const startedAt = Date.parse(output.trim());
  // 読めないときは、使用中とみなす。ほかの人の端末を消さないため
  return Number.isNaN(startedAt) || startedAt <= lockedAt;
}
