import assert from "node:assert/strict";
import { globSync, readFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { test } from "node:test";

const src = resolve(import.meta.dirname, "../src");

/** フォルダごとに、使ってよいフォルダ（ADR 0034）。直下のファイルは入口なので、どれも使ってよい */
const allowed: Record<string, string[]> = {
  shared: [],
  apps: ["shared"],
  github: ["shared"],
  hosts: ["shared"],
  sessions: ["hosts", "shared"],
  previews: ["apps", "github", "sessions", "shared"],
  http: ["github", "hosts", "previews", "sessions", "shared"],
};

const folderOf = (file: string) => (dirname(relative(src, file)) === "." ? "" : relative(src, file).split("/")[0]!);

test("フォルダの間の依存は、決めた向きだけ", () => {
  const files = globSync("**/*.ts", { cwd: src });
  assert.ok(files.length > 0);
  for (const file of files) {
    const from = folderOf(join(src, file));
    if (from === "") continue;
    assert.ok(allowed[from], `知らないフォルダ: ${from}（ADR 0034 とこの表に足す）`);
    for (const [, target] of readFileSync(join(src, file), "utf8").matchAll(/(?:from|import\(?) ?"(\.[^"]+)"/g)) {
      const to = folderOf(resolve(src, dirname(file), target!));
      assert.ok(to === from || allowed[from].includes(to), `${file} が ${to || "入口"} を使っている（${target}）`);
    }
  }
});
