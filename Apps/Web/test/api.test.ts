import assert from "node:assert/strict";
import { test } from "node:test";
import { api, publicApi } from "../src/services/api.ts";

test("管理者の API だけに管理トークンを付け、失敗したらサーバーの理由を伝える", async (t) => {
  const requests: { path: string; init: RequestInit }[] = [];
  let response = () => Response.json({});
  t.mock.method(globalThis, "fetch", async (path: string, init: RequestInit) => {
    requests.push({ path, init });
    return response();
  });

  await api.pauseHost("secret", "mac", true);
  await publicApi.join({ resume: "s1" });
  assert.deepEqual(requests, [
    { path: "/api/hosts/mac/pause", init: { method: "POST", headers: { authorization: "Bearer secret" }, body: undefined } },
    { path: "/api/join", init: { method: "POST", headers: { "content-type": "application/json" }, body: '{"resume":"s1"}' } },
  ]);

  response = () => Response.json({ error: "端末がない" }, { status: 503 });
  await assert.rejects(publicApi.prs(), { message: "端末がない" });
  response = () => new Response("<html>", { status: 502 });
  await assert.rejects(publicApi.prs(), { message: "HTTP 502" });
});
