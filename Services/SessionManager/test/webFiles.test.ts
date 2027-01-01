import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createServer, request } from "node:http";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";
import { serveWebFile } from "../src/http/webFiles.ts";

/** fetch はパスの `..` を先に消すので、書いたままのパスを送る */
async function start(t: TestContext) {
  const root = mkdtempSync(join(tmpdir(), "web-"));
  for (const dir of ["dist/assets", "dist-private"]) mkdirSync(join(root, dir), { recursive: true });
  writeFileSync(join(root, "dist/index.html"), "トップ");
  writeFileSync(join(root, "dist/assets/app.js"), "部品");
  writeFileSync(join(root, "secret.txt"), "秘密");
  writeFileSync(join(root, "dist-private/key.txt"), "秘密");
  const server = createServer((req, res) => serveWebFile(join(root, "dist"), req, res));
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  t.after(() => {
    server.close();
    rmSync(root, { recursive: true });
  });
  const { port } = server.address() as AddressInfo;
  return (path: string) =>
    new Promise<{ body: string; cache?: string }>((resolve, reject) => {
      request({ host: "127.0.0.1", port, path }, async (res) => {
        let body = "";
        for await (const chunk of res) body += chunk;
        resolve({ body, cache: res.headers["cache-control"] });
      })
        .on("error", reject)
        .end();
    });
}

test("公開フォルダの外のファイルは返さない", async (t) => {
  const get = await start(t);
  for (const path of ["/../secret.txt", "/..%2fsecret.txt", "/assets/..%2f..%2fsecret.txt", "/..%2fdist-private%2fkey.txt", "//../secret.txt"]) {
    assert.doesNotMatch((await get(path)).body, /秘密/, path);
  }
});

test("部品は長く覚えさせ、画面は毎回確かめさせる。知らないパスは画面を返す", async (t) => {
  const get = await start(t);
  assert.deepEqual(await get("/assets/app.js"), { body: "部品", cache: "public, max-age=31536000, immutable" });
  assert.deepEqual(await get("/pr/12"), { body: "トップ", cache: "no-cache" });
});
