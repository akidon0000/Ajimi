import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";
import { AgentClient } from "../src/hosts/agent.ts";

/** sim-agent の代わりの実行ファイル。止める合図を受けてから、少し遅れて終わる */
function fakeBinary(t: TestContext): string {
  const dir = mkdtempSync(join(tmpdir(), "wis-agent-"));
  t.after(() => rmSync(dir, { recursive: true }));
  const file = join(dir, "agent.mjs");
  writeFileSync(
    file,
    `#!${process.execPath}
import { WebSocketServer } from ${JSON.stringify(import.meta.resolve("ws"))};
const port = Number(process.argv[3]);
const server = new WebSocketServer({ host: "127.0.0.1", port }, () => console.log("sim-agent: ws://"));
server.on("connection", (ws) => ws.on("message", () => ws.send(JSON.stringify({ type: "pong", pid: process.pid }))));
process.on("SIGTERM", () => setTimeout(() => process.exit(0), 200));
`,
  );
  chmodSync(file, 0o755);
  return file;
}

const freePort = () =>
  new Promise<number>((done) => {
    const server = createServer().listen(0, "127.0.0.1", () => {
      const { port } = server.address() as { port: number };
      server.close(() => done(port));
    });
  });

test("閉じてすぐつなぎ直すと、新しいプロセスにつながり、古い接続の切断は知らせない", async (t) => {
  const client = new AgentClient(await freePort(), fakeBinary(t));
  t.after(() => client.close());
  let closes = 0;
  const pid = () =>
    new Promise<number>((done) => {
      client.handlers = { onEvent: (e) => done((e as unknown as { pid: number }).pid), onFrame() {}, onClose: () => closes++ };
      client.send({ type: "ping" });
    });
  await client.connect();
  const first = await pid();
  client.close();
  await client.connect();
  assert.notEqual(await pid(), first);
  await new Promise((done) => setTimeout(done, 300));
  assert.equal(closes, 0);
});

test("Agent のプロセスが落ちたら、切断を 1 回だけ知らせる", async (t) => {
  const client = new AgentClient(await freePort(), fakeBinary(t));
  t.after(() => client.close());
  await client.connect();
  const pid = await new Promise<number>((done) => {
    client.handlers.onEvent = (e) => done((e as unknown as { pid: number }).pid);
    client.send({ type: "ping" });
  });
  let closes = 0;
  client.handlers.onClose = () => closes++;
  process.kill(pid, "SIGKILL");
  await new Promise((done) => setTimeout(done, 200));
  assert.equal(closes, 1);
});
