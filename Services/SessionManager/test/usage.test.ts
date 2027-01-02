import assert from "node:assert/strict";
import { mkdtempSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";
import type WebSocket from "ws";
import type { AgentClient } from "../src/hosts/agent.ts";
import { Fleet } from "../src/hosts/fleet.ts";
import { LocalHost } from "../src/hosts/localHost.ts";
import { SessionManager } from "../src/sessions/sessions.ts";
import { Usage } from "../src/sessions/usage.ts";
import { FakeAgent, FakeViewer, tick } from "./fakes.ts";

const user = "pm@example.com";

test("ADR 0043: 月が替わると上限は戻り、前の月の記録は残る", () => {
  let now = new Date(2027, 0, 31, 23, 59);
  const usage = new Usage({ limitMinutes: 1, now: () => now });
  usage.add(user, 70);
  assert.equal(usage.remaining(user), 0);
  assert.equal(usage.remaining("other@example.com"), 60, "ほかの人には影響しない");

  now = new Date(2027, 1, 1, 0, 1);
  assert.equal(usage.remaining(user), 60);
  usage.add(user, 5);
  assert.deepEqual(usage.summary().months.map((m) => [m.month, m.users[0]?.seconds]), [["2027-02", 5], ["2027-01", 70]]);
});

test("ADR 0043: 再起動しても続きから数え、ファイルは本人だけが読める。古い月は消す", (t) => {
  const dir = mkdtempSync(join(tmpdir(), "usage-"));
  t.after(() => rmSync(dir, { recursive: true }));
  const file = join(dir, "usage.json");
  let month = 0;
  const before = new Usage({ file, now: () => new Date(2026, month, 1) });
  for (; month < 14; month++) before.add(user, 30);
  month = 13;
  before.flush();
  assert.equal(statSync(file).mode & 0o777, 0o600);

  const after = new Usage({ file, limitMinutes: 1, now: () => new Date(2027, 1, 1) });
  assert.equal(after.remaining(user), 30);
  const months = after.summary().months.map((m) => m.month);
  assert.deepEqual([months.length, months.at(-1)], [12, "2026-03"]);
});

async function setup(t: TestContext, limitMinutes: number) {
  // 毎月の区切りをまたがない時刻から始める
  t.mock.timers.enable({ apis: ["setInterval", "setTimeout", "Date"], now: new Date(2027, 0, 10) });
  const agent = new FakeAgent();
  const fleet = new Fleet();
  const usage = new Usage({ limitMinutes });
  const manager = new SessionManager(fleet, () => "http://test", { idleSeconds: 60_000, iceServers: async () => [], usage });
  t.after(() => manager.shutdown());
  fleet.add(new LocalHost({ size: 1, createAgent: () => agent as unknown as AgentClient }).start());
  await tick();
  agent.prepared();
  /** 端末をもらい、つないで使い始める */
  const start = async (name?: string) => {
    const result = await manager.join({ user: name });
    assert.equal(result.kind, "session");
    const session = manager.get(result.kind === "session" ? result.session.id : "")!;
    agent.reply({ type: "ready", udid: "u" });
    const connect = () => {
      const viewer = new FakeViewer();
      manager.attach(session, viewer as unknown as WebSocket);
      return viewer;
    };
    return { session, connect };
  };
  // まとめて進めると、途中で動くタイマーからも終わりの時刻が見えるので、1 秒ずつ進める
  const wait = (seconds: number) => {
    for (let i = 0; i < seconds; i++) t.mock.timers.tick(1000);
  };
  return { manager, usage, start, wait };
}

test("ADR 0043: つないでいる間だけ数える", async (t) => {
  const { usage, start, wait } = await setup(t, 0);
  const { connect } = await start(user);
  wait(20); // まだつないでいない
  const viewer = connect();
  wait(32);
  viewer.close();
  wait(30); // 切れている
  connect().close();
  assert.deepEqual(usage.summary(), { limitSeconds: undefined, months: [{ month: "2027-01", users: [{ user, seconds: 32, sessions: 1 }] }] });
});

test("ADR 0043: 残りが少なくなると知らせ、使い切ると終え、新しい端末も渡さない", async (t) => {
  const { manager, start, wait } = await setup(t, 10);
  const { session, connect } = await start(user);
  const viewer = connect();
  const notices = () => viewer.json().filter((e) => e.type === "remaining");
  wait(290);
  assert.equal(notices().length, 0);
  wait(10);
  assert.deepEqual(notices(), [{ type: "remaining", seconds: 300 }]);
  wait(295);
  assert.equal(session.state, "CONNECTED");
  wait(5);
  assert.equal(session.state, "TERMINATED");
  assert.match(session.message ?? "", /利用時間/);
  await assert.rejects(manager.join({ user }), { status: 403 });
});

test("ADR 0043: ログインの無い人は、記録も制限もしない", async (t) => {
  const { usage, start, wait } = await setup(t, 1);
  const { session, connect } = await start();
  connect();
  wait(600);
  assert.equal(session.state, "CONNECTED");
  assert.deepEqual(usage.summary().months, []);
});
