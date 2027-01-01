import assert from "node:assert/strict";
import { test, type TestContext } from "node:test";
import type { JoinResult } from "@wis/protocol";
import { waitForSession, type StartResult } from "../src/services/waitForSession.ts";

const session: JoinResult = { kind: "session", session: { id: "s1", state: "STARTING", url: "", createdAt: "" } };
const waiting = (ticket: string, ahead: number): JoinResult => ({ kind: "waiting", ticket, ahead });
const expired = new Error("時間切れ");

/** 決めた順に結果を返して、起きたことを記録する */
function run(t: TestContext, results: { start: (StartResult | Error)[]; status?: (JoinResult | Error)[]; ticket?: string }) {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const log: string[] = [];
  const next = async <T>(name: string, queue: (T | Error)[] = []): Promise<T> => {
    log.push(name);
    const result = queue.shift();
    if (result === undefined) throw new Error(`${name} を余分に呼んだ`);
    if (result instanceof Error) throw result;
    return result;
  };
  const stop = waitForSession({
    start: () => next("start", results.start),
    status: (ticket) => next(`status ${ticket}`, results.status),
    ticket: results.ticket,
    pollMs: 1000,
    onTicket: (ticket) => log.push(`ticket ${ticket ?? "なし"}`),
    onWaiting: (ahead) => log.push(`ahead ${ahead}`),
    onSession: (id) => log.push(`session ${id}`),
    onError: (error) => log.push(`error ${(error as Error).message}`),
  });
  const settle = () => new Promise<void>((done) => setImmediate(done));
  const tick = async () => {
    await settle();
    t.mock.timers.tick(1000);
    await settle();
  };
  return { log, stop, settle, tick };
}

test("空いていれば、すぐにセッションをもらう", async (t) => {
  const { log, settle } = run(t, { start: [session] });
  await settle();
  assert.deepEqual(log, ["start", "ticket なし", "session s1"]);
});

test("順番を待ち、空いたらセッションをもらう", async (t) => {
  const { log, tick } = run(t, { start: [waiting("t1", 2)], status: [waiting("t1", 1), session] });
  await tick();
  await tick();
  assert.deepEqual(log, ["start", "ticket t1", "ahead 2", "status t1", "ticket t1", "ahead 1", "status t1", "ticket なし", "session s1"]);
});

test("覚えていた札が古ければ、待たずに頼み直す", async (t) => {
  const { log, settle } = run(t, { ticket: "old", status: [expired], start: [session] });
  await settle();
  assert.deepEqual(log, ["status old", "ticket なし", "start", "ticket なし", "session s1"]);
});

test("待っている途中で札が切れたら、少し待って頼み直す", async (t) => {
  const { log, tick } = run(t, { start: [waiting("t1", 1), session], status: [expired] });
  await tick();
  assert.deepEqual(log.slice(-2), ["status t1", "ticket なし"]);
  await tick();
  assert.deepEqual(log.slice(-3), ["start", "ticket なし", "session s1"]);
});

test("ビルド中は頼み直し、失敗したらやめる", async (t) => {
  const { log, tick } = run(t, { start: [{ kind: "retry" }, { kind: "stop" }] });
  await tick();
  await tick();
  assert.deepEqual(log, ["start", "start"]);
});

test("頼めなければ理由を伝えてやめる", async (t) => {
  const { log, tick } = run(t, { start: [new Error("満員")] });
  await tick();
  assert.deepEqual(log, ["start", "error 満員"]);
});

test("ページを離れたら、そのあと何もしない", async (t) => {
  const { log, stop, settle, tick } = run(t, { start: [waiting("t1", 1)], status: [session] });
  await settle();
  stop();
  await tick();
  assert.deepEqual(log, ["start", "ticket t1", "ahead 1"]);
});
