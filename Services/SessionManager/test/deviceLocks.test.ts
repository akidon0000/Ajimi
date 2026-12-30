import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";
import { claimDevices } from "../src/deviceLocks.ts";

function directory(t: TestContext) {
  const dir = mkdtempSync(join(tmpdir(), "wis-locks-"));
  t.after(() => rmSync(dir, { recursive: true }));
  return dir;
}

test("動いている別のプロセスが使っている端末は、使わない。途中まで取った分は返す", async (t) => {
  const dir = directory(t);
  // 名前で見分けるので、受付と同じ形のコマンドで動かす
  const other = spawn(process.execPath, ["-e", "setInterval(() => {}, 1000)", "SessionManager/src/main.ts"]);
  t.after(() => other.kill());
  await new Promise((done) => other.once("spawn", done));
  writeFileSync(join(dir, "device B"), String(other.pid));
  assert.throws(() => claimDevices(["device A", "device B"], dir), new RegExp(`device B.*${other.pid}`));
  claimDevices(["device A"], dir)();
});

test("止まったプロセスや、番号を使い回した無関係なプロセスの印は、引き継ぐ", (t) => {
  const dir = directory(t);
  writeFileSync(join(dir, "gone"), "999999");
  writeFileSync(join(dir, "unrelated"), "1");
  claimDevices(["gone", "unrelated"], dir)();
});
