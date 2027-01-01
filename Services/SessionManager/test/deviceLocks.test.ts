import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";
import { AppStore } from "../src/apps/appStore.ts";
import { claimDevices } from "../src/hosts/deviceLocks.ts";

function directory(t: TestContext) {
  const dir = mkdtempSync(join(tmpdir(), "wis-locks-"));
  t.after(() => rmSync(dir, { recursive: true }));
  return dir;
}

test("動いている別のプロセスが使っている端末は、使わない。途中まで取った分は返す", async (t) => {
  const dir = directory(t);
  const other = spawn("/bin/sleep", ["60"]);
  t.after(() => other.kill());
  await new Promise((done) => other.once("spawn", done));
  writeFileSync(join(dir, "device B"), String(other.pid));
  assert.throws(() => claimDevices(["device A", "device B"], dir), new RegExp(`device B.*${other.pid}`));
  claimDevices(["device A"], dir)();
});

test("止まったプロセスや、番号を使い回した無関係なプロセスの印は、引き継ぐ", (t) => {
  const dir = directory(t);
  writeFileSync(join(dir, "gone"), "999999");
  writeFileSync(join(dir, "unrelated"), String(process.pid));
  // このプロセスが始まるより前に付いた印なので、付けたのは別のプロセス
  utimesSync(join(dir, "unrelated"), new Date(0), new Date(0));
  claimDevices(["gone", "unrelated"], dir)();
});

test("アプリの更新は、どのコマンドから動いていても、終わるまで重ねない", async (t) => {
  const dir = directory(t);
  const other = spawn("/bin/sleep", ["60"]);
  t.after(() => other.kill());
  await new Promise((done) => other.once("spawn", done));
  writeFileSync(join(dir, "update.lock"), String(other.pid));
  const store = new AppStore(dir);
  assert.throws(() => store.lock(), /別の更新が進んでいる/);
  other.kill();
  await new Promise((done) => other.once("exit", done));
  const unlock = store.lock();
  assert.throws(() => store.lock(), /別の更新が進んでいる/);
  unlock();
  store.lock()();
});
