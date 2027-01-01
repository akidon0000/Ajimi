import assert from "node:assert/strict";
import { mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { writeJson } from "../src/shared/files.ts";

test("秘密は本人だけが読める形で保存し、書きかけを残さない", (t) => {
  const dir = mkdtempSync(join(tmpdir(), "wis-files-"));
  t.after(() => rmSync(dir, { recursive: true }));
  const file = join(dir, "key.json");
  writeFileSync(file, "前の内容", { mode: 0o644 });
  writeFileSync(`${file}.partial`, "途中で落ちた残り", { mode: 0o644 });
  writeJson(file, { key: 1 }, { secret: true });
  assert.deepEqual(JSON.parse(readFileSync(file, "utf8")), { key: 1 });
  assert.equal(statSync(file).mode & 0o777, 0o600);
  assert.deepEqual(readdirSync(dir), ["key.json"]);
});
