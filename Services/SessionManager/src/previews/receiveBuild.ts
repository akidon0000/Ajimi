// GitHub Actions の成果物を受け取り、中の .app を取り出す（ADR 0039）。
import { execFile } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, rmSync } from "node:fs";
import { join } from "node:path";
import { promisify } from "node:util";
import { messageOf } from "../shared/errors.ts";
import { UnusableBuildError } from "./previews.ts";

const run = promisify(execFile);
const unzip = (zip: string, to: string) => run("/usr/bin/ditto", ["-x", "-k", zip, to]);

/** use が終わると、受け取ったものは消える */
export async function receiveBuild(directory: string, download: (file: string) => Promise<void>, use: (app: string) => void): Promise<void> {
  mkdirSync(directory, { recursive: true });
  const work = mkdtempSync(join(directory, "build-"));
  try {
    const artifact = join(work, "artifact.zip");
    await download(artifact);
    const contents = join(work, "contents");
    let name: string | undefined;
    try {
      // GitHub が zip にしたものの中に、ワークフローが固めた app.zip がある
      await unzip(artifact, join(work, "artifact"));
      if (existsSync(join(work, "artifact/app.zip"))) await unzip(join(work, "artifact/app.zip"), contents);
      name = existsSync(contents) ? readdirSync(contents).find((item) => item.endsWith(".app")) : undefined;
    } catch (error) {
      throw new UnusableBuildError(`GitHub から受け取ったビルドを解凍できませんでした: ${messageOf(error)}`);
    }
    if (!name) throw new UnusableBuildError("GitHub から受け取ったビルドに、.app が入っていません");
    use(join(contents, name));
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
}
