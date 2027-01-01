import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";
import { Stats } from "../src/sessions/stats.ts";

function statsFile(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), "stats-"));
  t.after(() => rmSync(dir, { recursive: true }));
  return join(dir, "stats.json");
}

test("ADR 0021: 同じ人は 1 人と数え、日が替わったら数え直す", () => {
  let now = new Date(2027, 0, 1, 23, 59);
  const stats = new Stats(undefined, () => now);
  const first = stats.visit("192.0.2.1");
  stats.visit("192.0.2.1");
  stats.visit("192.0.2.2");
  stats.use(first);
  stats.use(first);

  now = new Date(2027, 0, 2, 0, 1);
  assert.notEqual(stats.visit("192.0.2.1"), first, "日をまたいで同じ人を追えない");

  const { days, total } = stats.summary();
  assert.deepEqual(days, [
    { date: "2027-01-02", visits: 1, uniqueVisitors: 1, sessions: 0, uniqueUsers: 0 },
    { date: "2027-01-01", visits: 3, uniqueVisitors: 2, sessions: 2, uniqueUsers: 1 },
  ]);
  assert.deepEqual(total, { visits: 4, uniqueVisitors: 3, sessions: 2, uniqueUsers: 1 });
});

test("ADR 0021: 再起動しても続きから数え、ファイルに IP を残さない", (t) => {
  const file = statsFile(t);
  const before = new Stats(file);
  before.visit("192.0.2.1");
  before.flush();
  assert.doesNotMatch(readFileSync(file, "utf8"), /192\.0\.2\.1/);

  const after = new Stats(file);
  after.visit("192.0.2.1");
  assert.equal(after.summary().total.visits, 2);
  assert.equal(after.summary().total.uniqueVisitors, 1, "再起動の前に来た人を、もう 1 人と数えない");
});

test("壊れたファイルがあっても、受付は起動できる", (t) => {
  const file = statsFile(t);
  writeFileSync(file, "{こわれた");
  assert.equal(new Stats(file).summary().total.visits, 0);
});
