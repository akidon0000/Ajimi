import assert from "node:assert/strict";
import { test } from "node:test";
import { cloudflareTurn } from "../src/sessions/ice.ts";

test("Cloudflare の API を叩いて、iceServers をそのまま返す", async () => {
  const calls: { url: string; init: RequestInit }[] = [];
  const provider = cloudflareTurn({
    keyId: "KEY",
    apiToken: "TOKEN",
    ttlSeconds: 600,
    fetch: (async (url: string, init: RequestInit) => {
      calls.push({ url, init });
      return new Response(JSON.stringify({ iceServers: [{ urls: ["stun:s"] }, { urls: ["turn:t:3478?transport=udp"], username: "u", credential: "p" }] }), { status: 201 });
    }) as unknown as typeof fetch,
  });
  const servers = await provider();
  assert.equal(servers.length, 2);
  assert.equal(calls[0]!.url, "https://rtc.live.cloudflare.com/v1/turn/keys/KEY/credentials/generate-ice-servers");
  assert.equal((calls[0]!.init.headers as Record<string, string>).Authorization, "Bearer TOKEN");
  assert.deepEqual(JSON.parse(calls[0]!.init.body as string), { ttl: 600 });
});

test("API が失敗したら、STUN だけで続ける（映像を止めない）", async () => {
  const provider = cloudflareTurn({ keyId: "K", apiToken: "T", fetch: (async () => new Response("no", { status: 500 })) as unknown as typeof fetch });
  const servers = await provider();
  assert.deepEqual(servers, [{ urls: ["stun:stun.cloudflare.com:3478"] }]);
});
