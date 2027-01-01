import { mkdirSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { LockedError, lockFile } from "../shared/fileLock.ts";

const defaultDirectory = join(homedir(), "Library/Application Support/web-ios-simulator/locks");

/**
 * 端末と sim-agent のポートを、この Mac でこのプロセスだけが使うようにする。戻り値を呼ぶと返す。
 * 同じ Mac で受付と make join を両方動かすと、互いの使用中の端末を消去してしまうため。
 */
export function claimDevices(names: string[], directory = defaultDirectory): () => void {
  mkdirSync(directory, { recursive: true });
  const claimed: (() => void)[] = [];
  const release = () => {
    for (const unlock of claimed.splice(0)) unlock();
  };
  for (const name of names) {
    try {
      claimed.push(lockFile(join(directory, name)));
    } catch (error) {
      release();
      if (!(error instanceof LockedError)) throw error;
      throw new Error(`「${name}」は、この Mac の別のプロセス（${error.owner}）が使っている。両方動かすなら DEVICE_SLOT_OFFSET=20 AGENT_PORT=9300 のようにずらす`);
    }
  }
  return release;
}
