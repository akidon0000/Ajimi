import assert from "node:assert/strict";
import { test, type TestContext } from "node:test";
import type { AgentClient } from "../src/hosts/agent.ts";
import { SlotPool } from "../src/hosts/slots.ts";
import { FakeAgent, tick } from "./fakes.ts";

async function setup(t: TestContext, size = 1) {
  const agents = Array.from({ length: size }, () => new FakeAgent());
  let available = 0;
  const pool = new SlotPool({
    size,
    createAgent: (slot) => agents[slot] as unknown as AgentClient,
    deviceName: (slot) => `device ${slot + 1}`,
    onChange: () => (available = pool.list().filter((s) => s.state === "AVAILABLE").length),
  });
  t.after(() => pool.shutdown());
  pool.start();
  await tick();
  return { agents, agent: agents[0]!, pool, state: (slot = 0) => pool.list()[slot]!.state, available: () => available };
}
const total = (agents: FakeAgent[]) => agents.reduce((sum, a) => sum + a.prepares().length, 0);

test("起動すると全部を順に準備し、同時は 1 台だけ", async (t) => {
  const { agents } = await setup(t, 2);
  assert.equal(total(agents), 1);
  agents[0]!.prepared();
  await tick();
  assert.equal(total(agents), 2);
  assert.equal(agents[1]!.prepares()[0]!.deviceName, "device 2");
});

test("準備が済むまで貸さない", async (t) => {
  const { agent, pool, available } = await setup(t);
  assert.equal(pool.acquire(), undefined);
  agent.prepared();
  assert.equal(available(), 1);
  assert.equal(pool.acquire()?.slot, 0);
});

test("同じ端末を 2 回貸さない", async (t) => {
  const { agent, pool } = await setup(t);
  agent.prepared();
  pool.acquire();
  assert.equal(pool.acquire(), undefined);
});

test("返却すると、映像を止め、準備をやり直すまで貸さない", async (t) => {
  const { agent, pool } = await setup(t);
  agent.prepared();
  pool.acquire();
  pool.release(0);
  assert.equal(pool.acquire(), undefined);
  assert.equal(agent.commands("stop").length, 1);
  await tick();
  assert.equal(agent.prepares().length, 2);
  assert.equal(pool.acquire(), undefined);
  agent.prepared();
  assert.equal(pool.acquire()?.slot, 0);
});

test("返却を 2 回呼んでも準備は 1 回", async (t) => {
  const { agent, pool } = await setup(t);
  agent.prepared();
  pool.acquire();
  pool.release(0);
  pool.release(0);
  await tick();
  assert.equal(agent.prepares().length, 2);
});

test("借りた側が handlers を置き換えたまま返しても、次の準備の完了を受け取れる", async (t) => {
  const { agent, pool, state } = await setup(t);
  agent.prepared();
  pool.acquire()!.agent.handlers = { onEvent() {}, onFrame() {}, onClose() {} };
  pool.release(0);
  await tick();
  agent.prepared();
  assert.equal(state(), "AVAILABLE");
});

test("3 回続けて失敗したら BROKEN", async (t) => {
  const { agent, pool, state } = await setup(t);
  for (let i = 0; i < 3; i++) {
    agent.prepareFailed("容量が足りない");
    await tick();
  }
  assert.equal(state(), "BROKEN");
  assert.equal(pool.list()[0]!.message, "容量が足りない");
  assert.equal(agent.prepares().length, 3);
});

test("成功したら失敗の数を戻す", async (t) => {
  const { agent, pool, state } = await setup(t);
  const failTwice = async () => {
    for (let i = 0; i < 2; i++) {
      agent.prepareFailed();
      await tick();
    }
  };
  await failTwice();
  agent.prepared();
  pool.acquire();
  pool.release(0);
  await tick();
  await failTwice();
  assert.equal(state(), "PREPARING");
});

test("時間切れは失敗に数え、Agent を閉じる。遅れて届いた古い完了は無視する", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const { agent, state } = await setup(t);
  const old = agent.prepares()[0]!;
  t.mock.timers.tick(300_000);
  await tick();
  assert.equal(agent.closed, 1);
  assert.equal(agent.prepares().length, 2);
  agent.prepared(old);
  assert.equal(state(), "PREPARING");
  agent.prepared();
  assert.equal(state(), "AVAILABLE");
});

test("準備中に Agent が切れたらやり直し、失敗に数える", async (t) => {
  const { agent, state } = await setup(t);
  for (let i = 0; i < 2; i++) {
    agent.handlers.onClose();
    await tick();
  }
  assert.equal(agent.prepares().length, 3);
  assert.equal(state(), "PREPARING");
  agent.handlers.onClose();
  assert.equal(state(), "BROKEN");
});

test("Agent につなげないときも、失敗に数えて BROKEN にする", async (t) => {
  const { agent, pool, state } = await setup(t);
  agent.connectError = new Error("sim-agent が見つからない");
  agent.prepareFailed();
  for (let i = 0; i < 3; i++) await tick();
  assert.equal(state(), "BROKEN");
  assert.equal(pool.list()[0]!.message, "sim-agent が見つからない");
});

test("空きの端末の Agent が切れたら貸さず、準備をやり直す", async (t) => {
  const { agent, pool } = await setup(t);
  agent.prepared();
  agent.handlers.onClose();
  assert.equal(pool.acquire(), undefined);
  await tick();
  assert.equal(agent.prepares().length, 2);
});

test("retry で故障から戻せる。そのほかの状態では何もしない", async (t) => {
  const { agent, pool, state } = await setup(t);
  assert.equal(pool.retry(0), false);
  for (let i = 0; i < 3; i++) {
    agent.prepareFailed();
    await tick();
  }
  assert.equal(pool.retry(0), true);
  await tick();
  assert.equal(agent.prepares().length, 4);
  agent.prepared();
  assert.equal(state(), "AVAILABLE");
  assert.equal(pool.retry(5), false);
});

/** アプリの版を差し替えられる組 */
async function setupApp(t: TestContext, size = 1) {
  const agents = Array.from({ length: size }, () => new FakeAgent());
  let app = "/apps/1";
  const pool = new SlotPool({
    size,
    createAgent: (slot) => agents[slot] as unknown as AgentClient,
    deviceName: (slot) => `device ${slot + 1}`,
    appPath: () => app,
    onChange: () => {},
  });
  t.after(() => pool.shutdown());
  pool.start();
  await tick();
  const finish = async (index: number) => {
    agents[index]!.prepared();
    await tick();
  };
  return {
    agents,
    pool,
    finish,
    states: () => pool.list().map((s) => s.state),
    apps: (index: number) => agents[index]!.prepares().map((p) => p.appPath),
    change: async (path: string) => {
      app = path;
      pool.appChanged();
      await tick();
    },
  };
}

test("アプリが変わると、空いている端末を 1 台ずつ準備し直す。その間も、残りは貸せる", async (t) => {
  const { pool, finish, states, apps, change } = await setupApp(t, 2);
  await finish(0);
  await finish(1);
  await change("/apps/2");
  assert.deepEqual(states(), ["PREPARING", "AVAILABLE"]);
  await finish(0);
  assert.deepEqual(states(), ["AVAILABLE", "PREPARING"]);
  await finish(1);
  assert.deepEqual(states(), ["AVAILABLE", "AVAILABLE"]);
  assert.deepEqual([apps(0), apps(1)], [["/apps/1", "/apps/2"], ["/apps/1", "/apps/2"]]);
  assert.equal(pool.acquire()!.appPath, "/apps/2");
});

test("使用中の端末は、アプリが変わっても触らない。返却されたら新しいアプリで準備する", async (t) => {
  const { agents, pool, finish, states, apps, change } = await setupApp(t);
  await finish(0);
  assert.equal(pool.acquire()!.appPath, "/apps/1");
  const sent = agents[0]!.sent.length;
  await change("/apps/2");
  assert.deepEqual(states(), ["IN_USE"]);
  assert.equal(agents[0]!.sent.length, sent);
  pool.release(0);
  await tick();
  assert.deepEqual(apps(0), ["/apps/1", "/apps/2"]);
});

test("準備の途中でアプリが変わったら、終わったあとに準備し直す", async (t) => {
  const { finish, states, apps, change } = await setupApp(t);
  await change("/apps/2");
  assert.deepEqual(apps(0), ["/apps/1"]);
  await finish(0);
  assert.deepEqual(states(), ["PREPARING"]);
  await finish(0);
  assert.deepEqual(states(), ["AVAILABLE"]);
  assert.deepEqual(apps(0), ["/apps/1", "/apps/2"]);
});

test("古いアプリの端末が残っていても、新しいアプリの端末から貸す", async (t) => {
  const { pool, finish, change } = await setupApp(t, 3);
  for (const slot of [0, 1, 2]) await finish(slot);
  pool.acquire(0);
  await change("/apps/2");
  await finish(1);
  pool.release(0);
  await tick();
  // 1 は新しい。2 は古いまま、または準備中
  assert.equal(pool.acquire()!.appPath, "/apps/2");
});

test("新しいアプリを入れられずに故障したら、ほかの空き端末は古いアプリのまま残す。次のアプリで故障からも戻す", async (t) => {
  const { agents, pool, finish, states, change } = await setupApp(t, 2);
  await finish(0);
  await finish(1);
  await change("/apps/bad");
  for (let i = 0; i < 3; i++) {
    agents[0]!.prepareFailed("入れられない");
    await tick();
  }
  assert.deepEqual(states(), ["BROKEN", "AVAILABLE"]);
  assert.equal(pool.list()[0]!.message, "入れられない");
  await change("/apps/3");
  await finish(0);
  await finish(1);
  assert.deepEqual(states(), ["AVAILABLE", "AVAILABLE"]);
});
