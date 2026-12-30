import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

const defaultDirectory = join(homedir(), "Library/Application Support/web-ios-simulator/locks");

/** その番号で、受付（main.ts）か make join（join.ts）が今も動いているか。番号は使い回されるので、コマンドも見る */
function isOurs(pid: number): boolean {
  if (!Number.isInteger(pid) || pid <= 0 || pid === process.pid) return false;
  try {
    return /SessionManager\/src\/(main|join)\.ts/.test(execFileSync("/bin/ps", ["-p", String(pid), "-o", "command="], { encoding: "utf8" }));
  } catch {
    return false; // もう居ない
  }
}

/**
 * 端末と sim-agent のポートを、この Mac でこのプロセスだけが使うようにする。戻り値を呼ぶと返す。
 * 同じ Mac で受付と make join を両方動かすと、互いの使用中の端末を消去してしまうため。
 */
export function claimDevices(names: string[], directory = defaultDirectory): () => void {
  mkdirSync(directory, { recursive: true });
  const claimed: string[] = [];
  const release = () => {
    for (const file of claimed.splice(0)) rmSync(file, { force: true });
  };
  for (const name of names) {
    const file = join(directory, name);
    const claim = () => writeFileSync(file, String(process.pid), { flag: "wx" });
    try {
      claim();
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
      const owner = Number(readFileSync(file, "utf8"));
      if (isOurs(owner)) {
        release();
        throw new Error(`「${name}」は、この Mac の別のプロセス（${owner}）が使っている。両方動かすなら DEVICE_SLOT_OFFSET=20 AGENT_PORT=9300 のようにずらす`);
      }
      rmSync(file, { force: true });
      claim();
    }
    claimed.push(file);
  }
  return release;
}
