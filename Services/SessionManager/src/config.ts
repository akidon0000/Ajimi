import { randomBytes } from "node:crypto";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { hostname } from "node:os";
import { loadAccessFromEnv } from "./access.ts";
import { AgentClient } from "./agent.ts";
import { AppStore } from "./appStore.ts";
import { loadGitHubAppFromEnv } from "./githubApp.ts";
import { defaultDeviceType } from "./localHost.ts";

/** リポジトリの直下 */
export const repositoryRoot = resolve(dirname(fileURLToPath(import.meta.url)), "../../..");

const env = process.env;
const number = (value: string | undefined, fallback: number) => (value ? Number(value) : fallback);

const agentPort = number(env.AGENT_PORT, 9100);
const agentBinary = env.SIM_AGENT_BIN ?? join(repositoryRoot, "Services/SimulatorAgent/.build/release/sim-agent");

const appStore = new AppStore(env.APP_STORE ?? join(repositoryRoot, "Services/SessionManager/.data/app"));

/** 環境変数から読む設定。一覧と意味は README の「動かす」にある。 */
export const config = {
  port: number(env.PORT, 8787),
  adminToken: env.ADMIN_TOKEN ?? randomBytes(18).toString("base64url"),
  publicUrl: env.PUBLIC_URL,
  tunnel: env.TUNNEL === "1",
  webDir: env.WEB_DIST ?? join(repositoryRoot, "Apps/Web/dist"),
  idleSeconds: number(env.IDLE_SECONDS, 60),
  /** この Mac に載せる端末の数。0 なら、受付だけをして、端末は別の Mac に任せる（ADR 0024） */
  maxSessions: number(env.MAX_SESSIONS, 1),
  /** Cloudflare の TURN（ADR 0021）。両方あれば使う。無ければ STUN だけ。 */
  turnKeyId: env.CLOUDFLARE_TURN_KEY_ID,
  turnApiToken: env.CLOUDFLARE_TURN_API_TOKEN,
  /** 集計の保存先（ADR 0021） */
  statsFile: env.STATS_FILE ?? join(repositoryRoot, "Services/SessionManager/.data/stats.json"),
  /** 登録した Mac と、参加用トークンの保存先（ADR 0025） */
  hostsFile: env.HOSTS_FILE ?? join(repositoryRoot, "Services/SessionManager/.data/hosts.json"),
  /** make join で載せる端末の数。省くと、コアとメモリから決める */
  devices: env.DEVICES ? Number(env.DEVICES) : undefined,
  /** make join で使う、この Mac の鍵の保存先 */
  hostKeyFile: env.HOST_KEY_FILE ?? join(repositoryRoot, "Services/SessionManager/.data/host-key"),
  /** 1 にすると、トップ（/）を開いた人に端末を 1 台ずつ割り当てる */
  join: env.JOIN === "1",
  /** 名前付きトンネルのトークン（Cloudflare の Zero Trust で作る）。あれば PUBLIC_URL も要る（ADR 0012） */
  tunnelToken: env.TUNNEL_TOKEN,
  /** この Mac の端末。スロットごとに sim-agent を 1 つ起動する。ポートは AGENT_PORT + スロット番号（ADR 0011） */
  localHost: {
    name: env.HOST_NAME ?? hostname().replace(/\.local$/, ""),
    createAgent: (slot: number) => new AgentClient(agentPort + slot, agentBinary),
    exclusive: (slot: number) => `agent-port ${agentPort + slot}`,
    deviceType: env.DEVICE_TYPE,
    /** 端末の名前の番号をずらす（既定 0）。稼働中のサービスと同じ Mac で開発するとき、別の端末を使うために使う */
    deviceSlotOffset: number(env.DEVICE_SLOT_OFFSET, 0),
    /** APP_PATH があればそれを使い、PR プレビュー時は未設定、無ければ make app でビルドしたものを使う（ADR 0027、0028） */
    app: env.APP_PATH
      ? { path: () => env.APP_PATH }
      : env.PR_REPO
        ? undefined
        : { path: () => appStore.current()?.path, watch: (onChange: () => void) => appStore.watch(onChange) },
    bundleId: env.BUNDLE_ID,
  },
  appStore,
  deviceType: env.DEVICE_TYPE ?? defaultDeviceType,
  autoSession: env.AUTO_SESSION === "1"
    ? {
        appPath: env.APP_PATH,
        bundleId: env.BUNDLE_ID,
        ttlSeconds: number(env.TTL_SECONDS, 0),
      }
    : undefined,
  /** Cloudflare Access のログイン（ADR 0030）。ACCESS_TEAM_DOMAIN と ACCESS_AUD の両方で有効になる */
  access: loadAccessFromEnv(env),
  /** GitHub App の保存先と環境変数（ADR 0029） */
  githubAppFile: env.GITHUB_APP_FILE ?? join(repositoryRoot, "Services/SessionManager/.data/github-app.json"),
  githubAppEnv: loadGitHubAppFromEnv(env),
  /** PR ごとのプレビュー（ADR 0028、0029）。PR_REPO=owner/name を指定すると有効になる */
  previews: env.PR_REPO
    ? {
        repo: env.PR_REPO,
        dir: env.PR_DIR ?? ".",
        scheme: env.PR_SCHEME,
        comment: env.PR_COMMENT === "0" ? false : env.PR_COMMENT === "1" ? true : ("auto" as const),
        syncSeconds: number(env.PR_SYNC_SECONDS, 30),
        keep: number(env.PR_KEEP, 100),
        storeDir: env.PR_STORE ?? join(repositoryRoot, "Services/SessionManager/.data/previews"),
      }
    : undefined,
};
