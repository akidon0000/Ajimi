import { execFileSync } from "node:child_process";
import { mkdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";

/** JSON を保存する。途中で落ちても前の内容が残るよう、書き終えてから置き換える。secret なら本人だけが読めるようにする */
export function writeJson(file: string, value: unknown, options: { secret?: boolean } = {}): void {
  mkdirSync(dirname(file), { recursive: true });
  const partial = `${file}.partial`;
  rmSync(partial, { force: true }); // 残っていると、mode が効かない
  writeFileSync(partial, `${JSON.stringify(value, null, 2)}\n`, { mode: options.secret ? 0o600 : 0o666 });
  renameSync(partial, file);
}

/**
 * .app をフォルダごと置く。書きかけを見せないよう、写し終えてから置き換える。戻り値は置いた .app の場所。
 * APFS では、写しても容量はほとんど増えない。
 */
export function placeApp(app: string, directory: string, metadata?: { name: string; value: unknown }): string {
  const partial = `${directory}.partial`;
  rmSync(partial, { recursive: true, force: true });
  mkdirSync(partial, { recursive: true });
  execFileSync("/bin/cp", ["-Rc", app, join(partial, basename(app))]);
  if (metadata) writeJson(join(partial, metadata.name), metadata.value);
  rmSync(directory, { recursive: true, force: true });
  renameSync(partial, directory);
  return join(directory, basename(app));
}
