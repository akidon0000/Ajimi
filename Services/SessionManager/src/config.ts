import { randomBytes } from "node:crypto";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

/** リポジトリの直下 */
export const repositoryRoot = resolve(dirname(fileURLToPath(import.meta.url)), "../../..");

const env = process.env;
const number = (value: string | undefined, fallback: number) => (value ? Number(value) : fallback);

/** 環境変数から読む設定。一覧と意味は README の「動かす」にある。 */
export const config = {
  port: number(env.PORT, 8787),
  agentPort: number(env.AGENT_PORT, 9100),
  agentBinary: env.SIM_AGENT_BIN ?? join(repositoryRoot, "Services/SimulatorAgent/.build/release/sim-agent"),
  adminToken: env.ADMIN_TOKEN ?? randomBytes(18).toString("base64url"),
  publicUrl: env.PUBLIC_URL,
  tunnel: env.TUNNEL === "1",
  webDir: env.WEB_DIST ?? join(repositoryRoot, "Apps/Web/dist"),
  idleSeconds: number(env.IDLE_SECONDS, 60),
  /** 同時に動かせるセッション（端末）の数。1 台あたり数 GB のメモリを使う（ADR 0011） */
  maxSessions: number(env.MAX_SESSIONS, 1),
  /** 端末の名前の番号をずらす（既定 0）。稼働中のサービスと同じ Mac で開発するとき、別の端末を使うために使う */
  deviceSlotOffset: number(env.DEVICE_SLOT_OFFSET, 0),
  /** Cloudflare の TURN（ADR 0021）。両方あれば使う。無ければ STUN だけ。 */
  turnKeyId: env.CLOUDFLARE_TURN_KEY_ID,
  turnApiToken: env.CLOUDFLARE_TURN_API_TOKEN,
  /** 1 にすると、トップ（/）を開いた人に端末を 1 台ずつ割り当てる */
  /** 集計の保存先（ADR 0021） */
  statsFile: env.STATS_FILE ?? join(repositoryRoot, "Services/SessionManager/.data/stats.json"),
  join: env.JOIN === "1",
  /** 名前付きトンネルのトークン（Cloudflare の Zero Trust で作る）。あれば PUBLIC_URL も要る（ADR 0012） */
  tunnelToken: env.TUNNEL_TOKEN,
  joinDefaults: { appPath: env.APP_PATH, bundleId: env.BUNDLE_ID, deviceType: env.DEVICE_TYPE },
  autoSession: env.AUTO_SESSION === "1"
    ? {
        appPath: env.APP_PATH,
        bundleId: env.BUNDLE_ID,
        deviceType: env.DEVICE_TYPE,
        ttlSeconds: number(env.TTL_SECONDS, 0),
      }
    : undefined,
};
