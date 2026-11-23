import { spawn, type ChildProcess } from "node:child_process";

export type Tunnel = { url: string; process: ChildProcess };

/**
 * Cloudflare のクイックトンネル（アカウント不要）を張り、https://〇〇.trycloudflare.com の URL を返す（ADR 0010）。
 * cloudflared がエッジにつながる（metrics の `/ready` が 200 を返す）まで待ってから返す。
 * 公開 URL へ自分から問い合わせて確かめない。新しいホスト名を早く引きすぎると、
 * この Mac の DNS に「無い」がキャッシュされ、しばらく引けなくなる（外からは引ける）。
 */
export async function startQuickTunnel(localPort: number, timeoutMs = 60_000): Promise<Tunnel> {
  const { tunnel, metrics } = await spawnTunnel(["--url", `http://127.0.0.1:${localPort}`], /https:\/\/[a-z0-9-]+\.trycloudflare\.com/, timeoutMs);
  return await ready(tunnel, metrics, timeoutMs);
}

/**
 * 名前付きトンネル（URL が固定、ADR 0012）。Cloudflare の Zero Trust で作ったトンネルのトークンで動かす。
 * 転送先（http://127.0.0.1:<PORT>）と公開するホスト名はトンネル側（ダッシュボード）で決めてある。
 * 返す url は空。URL は PUBLIC_URL で渡す。
 */
export async function startNamedTunnel(token: string, timeoutMs = 60_000): Promise<Tunnel> {
  const { tunnel, metrics } = await spawnTunnel(["run", "--token", token], /./, timeoutMs, false);
  return await ready(tunnel, metrics, timeoutMs);
}

async function ready(tunnel: Tunnel, metrics: string, timeoutMs: number): Promise<Tunnel> {
  try {
    await waitUntilReady(`http://${metrics}/ready`, timeoutMs);
  } catch (error) {
    tunnel.process.kill();
    throw error;
  }
  tunnel.process.once("exit", (code) => console.warn(`警告: cloudflared が終了した（コード ${code}）。外からはつながらない`));
  return tunnel;
}

function spawnTunnel(args: string[], urlPattern: RegExp, timeoutMs: number, needUrl = true): Promise<{ tunnel: Tunnel; metrics: string }> {
  return new Promise((resolve, reject) => {
    const child = spawn("cloudflared", ["tunnel", "--no-autoupdate", ...args], {
      stdio: ["ignore", "ignore", "pipe"],
    });
    const fail = (error: Error) => {
      clearTimeout(timer);
      child.kill();
      reject(error);
    };
    const timer = setTimeout(() => fail(new Error(`cloudflared の URL が出なかった\n${log.slice(-500)}`)), timeoutMs);
    let log = "";
    child.stderr!.on("data", (chunk: Buffer) => {
      log += chunk.toString();
      const url = needUrl ? log.match(urlPattern)?.[0] : "";
      const metrics = log.match(/metrics server on (127\.0\.0\.1:\d+)/)?.[1];
      if ((needUrl && !url) || !metrics) return;
      clearTimeout(timer);
      child.removeAllListeners("exit");
      child.stderr!.removeAllListeners("data");
      child.stderr!.resume();
      resolve({ tunnel: { url: url ?? "", process: child }, metrics });
    });
    child.once("error", (error) => fail(new Error(`cloudflared を起動できない: ${error.message}（brew install cloudflared）`)));
    child.once("exit", (code) => fail(new Error(`cloudflared が終了した（コード ${code}）\n${log.slice(-500)}`)));
  });
}

async function waitUntilReady(url: string, timeoutMs: number): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const res = await fetch(url, { signal: AbortSignal.timeout(3_000) });
      if (res.ok) return;
    } catch {
      // metrics がまだ立ち上がっていない
    }
    await new Promise((done) => setTimeout(done, 500));
  }
  throw new Error("cloudflared が Cloudflare のエッジにつながらなかった");
}
