import { AgentClient } from "./agent.ts";
import { config } from "./config.ts";
import { createHttpServer } from "./http.ts";
import { cloudflareTurn, stunOnly } from "./ice.ts";
import { SessionManager } from "./sessions.ts";
import { Stats } from "./stats.ts";
import { startNamedTunnel, startQuickTunnel } from "./tunnel.ts";

const stats = new Stats(config.statsFile);
let publicUrl = config.publicUrl ?? `http://localhost:${config.port}`;
// 端末のスロットごとに Agent を 1 つ起動する。ポートは agentPort + スロット番号（ADR 0011）。
const sessions = new SessionManager((slot) => new AgentClient(config.agentPort + slot, config.agentBinary), () => publicUrl, {
  idleSeconds: config.idleSeconds,
  maxSessions: config.maxSessions,
  deviceSlotOffset: config.deviceSlotOffset,
  iceServers: config.turnKeyId && config.turnApiToken ? cloudflareTurn({ keyId: config.turnKeyId, apiToken: config.turnApiToken }) : stunOnly,
  joinDefaults: config.joinDefaults,
  stats,
});
const server = createHttpServer({ sessions, adminToken: config.adminToken, webDir: config.webDir, join: config.join, stats });

await new Promise<void>((done) => server.listen(config.port, "127.0.0.1", done));
console.log(`Session Manager: http://127.0.0.1:${config.port}`);

if (config.tunnel) {
  console.log("外へ公開するトンネルを張っている…");
  try {
    if (config.tunnelToken) {
      if (!config.publicUrl) throw new Error("TUNNEL_TOKEN を使うときは PUBLIC_URL（トンネルに割り当てた https://〇〇）も要る");
      const tunnel = await startNamedTunnel(config.tunnelToken);
      process.on("exit", () => tunnel.process.kill());
    } else {
      const tunnel = await startQuickTunnel(config.port);
      publicUrl = tunnel.url;
      process.on("exit", () => tunnel.process.kill());
    }
  } catch (error) {
    // トンネルが張れなくても、同じネットワークからは使える。URL はローカルのままにして続ける。
    console.warn(`警告: 外部公開のトンネルを張れなかった。${error instanceof Error ? error.message : error}`);
    console.warn(`      このまま ${publicUrl} で動かす（同じネットワークからのみ）`);
  }
}

console.log(`管理画面: ${publicUrl}/#admin=${config.adminToken}`);
if (config.join) console.log(`\n=== 参加 URL（開いた人に端末を 1 台ずつ割り当てる。同時に ${config.maxSessions} 台まで）===\n${publicUrl}/\n`);

if (config.autoSession) {
  console.log("端末を準備している（20 秒ほどかかる）…");
  await sessions.whenAvailable();
  const info = await sessions.create(config.autoSession);
  console.log(`\n=== デモ URL（この URL を開くと操作できる）===\n${info.url}\n`);
}

const shutdown = () => {
  stats.flush();
  sessions.shutdown();
  server.close();
  process.exit(0);
};
process.on("SIGINT", shutdown);
process.on("SIGTERM", shutdown);
