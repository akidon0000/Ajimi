import assert from "node:assert/strict";
import { test, type TestContext } from "node:test";
import type { AgentClient } from "../src/agent.ts";
import { SlotPool } from "../src/slots.ts";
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
