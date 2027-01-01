import assert from "node:assert/strict";
import { test } from "node:test";
import { WaitingList } from "../src/sessions/waitingList.ts";
import { HttpError } from "../src/shared/errors.ts";

const failing = (error: Error) => new WaitingList({ hasFree: () => true, assign: () => Promise.reject(error) });

test("端末を渡せなかったとき、想定外のエラーの中身は参加者に見せず、ログに残す", async (t) => {
  const log = t.mock.method(console, "error", () => {});
  await assert.rejects(failing(new Error("sim-agent が見つからない: /Users/someone/sim-agent")).enter({}), { status: 503, message: "サーバーで問題が起きました" });
  assert.match(String(log.mock.calls[0]?.arguments[0]), /\/Users\/someone/);
});

test("見せるために書いた理由は、そのまま伝える", async () => {
  await assert.rejects(failing(new HttpError(503, "空いている端末がない")).enter({}), { status: 503, message: "空いている端末がない" });
});
