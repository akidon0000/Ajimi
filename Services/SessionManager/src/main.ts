import { messageOf } from "./shared/errors.ts";
import { AccessVerifier, loadAccessFromEnv } from "./http/access.ts";
import { config } from "./config.ts";
import { createLocalHost } from "./createLocalHost.ts";
import { createHttpServer } from "./http/http.ts";
import { cloudflareTurn, stunOnly } from "./sessions/ice.ts";
import { Fleet } from "./hosts/fleet.ts";
import { GitHubApp } from "./github/app.ts";
import { connectPullRequests } from "./github/connect.ts";
import { loadGitHubAppFromEnv } from "./github/credentials.ts";
import { HostGateway } from "./hosts/hostGateway.ts";
import { HostRegistry } from "./hosts/hostRegistry.ts";
import { PrService } from "./previews/prService.ts";
import { SessionManager } from "./sessions/sessions.ts";
import { Stats } from "./sessions/stats.ts";
import { Usage } from "./sessions/usage.ts";
import { startNamedTunnel, startQuickTunnel } from "./http/tunnel.ts";

// 組で要る設定の片方だけを渡していたら、何も始めずに止まる
const access = loadAccessFromEnv();
const githubAppCredentials = loadGitHubAppFromEnv();

// 誰が使ったか分からないと、上限が黙って効かなくなる
if (config.usageMinutesPerMonth > 0 && !access) throw new Error("USAGE_MINUTES_PER_MONTH を使うときは、ACCESS_TEAM_DOMAIN と ACCESS_AUD（ログイン）も要る");

const stats = new Stats(config.statsFile);
const usage = new Usage({ file: config.usageFile, limitMinutes: config.usageMinutesPerMonth });
let publicUrl = config.publicUrl ?? `http://localhost:${config.port}`;
const fleet = new Fleet();
const sessions = new SessionManager(fleet, () => publicUrl, {
  idleSeconds: config.idleSeconds,
  deviceType: config.deviceType,
  iceServers: config.turnKeyId && config.turnApiToken ? cloudflareTurn({ keyId: config.turnKeyId, apiToken: config.turnApiToken }) : stunOnly,
  stats,
  usage,
});
if (config.maxSessions > 0) fleet.add(createLocalHost(config, config.maxSessions).start());
const registry = new HostRegistry(config.hostsFile);
const gateway = new HostGateway({ fleet, registry, deviceType: config.deviceType });
gateway.setPaused("local", registry.isPaused("local"));
const githubApp = new GitHubApp({
  filePath: config.githubAppFile,
  publicUrl: () => publicUrl,
  envCredentials: githubAppCredentials,
});
const prService = config.previews
  ? new PrService({
      ...config.previews,
      sessions,
      publicUrl: () => publicUrl,
      github: connectPullRequests({ repo: config.previews.repo, app: githubApp, comment: config.previews.comment }),
    })
  : undefined;
const server = createHttpServer({ sessions, fleet, gateway, adminToken: config.adminToken, webDir: config.webDir, join: config.join, stats, usage, prService, githubApp, access: access && new AccessVerifier(access) });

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
    console.warn(`警告: 外部公開のトンネルを張れなかった。${messageOf(error)}`);
    console.warn(`      このまま ${publicUrl} で動かす（同じネットワークからのみ）`);
  }
}

console.log(
  access
    ? `ログイン: Cloudflare Access（${access.issuer}）。この Mac からも ${publicUrl} で開く`
    : "ログイン: なし（URL を知っている人は誰でも使える。Docs/server/Publish.md の「ログインした人だけに見せる」）",
);
console.log(`管理画面: ${publicUrl}/#admin=${config.adminToken}`);
if (config.join) console.log(`\n=== 参加 URL（開いた人に端末を 1 台ずつ割り当てる。この Mac の端末は ${config.maxSessions} 台）===\n${publicUrl}/\n`);
if (publicUrl.startsWith("https:")) {
  // トークンはログに残さず、置き場所だけを出す
  console.log(`別の Mac を足すには、その Mac で: make join URL=${publicUrl}\n  （初回だけ聞かれる参加用トークンは、この Mac で: jq -r .joinToken ${config.hostsFile}）\n`);
}

if (prService) {
  prService.start();
  const mode = githubApp.isConfigured() ? "GitHub App 連携済み（Webhook・Check Run・Bot コメント有効）" : "GitHub App 未設定（管理画面から自動作成できます。未設定の間は gh CLI を使用）";
  console.log(`\n=== PR プレビュー（${config.previews!.repo} — ${mode}）===\n${publicUrl}/prs\n`);
}

if (config.autoSession) {
  console.log("端末を準備している（1 分半ほどかかる）…");
  await sessions.whenAvailable(config.autoSession.appPath !== undefined);
  const info = await sessions.create(config.autoSession);
  console.log(`\n=== デモ URL（この URL を開くと操作できる）===\n${info.url}\n`);
}

const shutdown = () => {
  prService?.stop();
  stats.flush();
  sessions.shutdown();
  usage.flush(); // 終わらせたセッションの分まで数えてから
  server.close();
  process.exit(0);
};
process.on("SIGINT", shutdown);
process.on("SIGTERM", shutdown);
