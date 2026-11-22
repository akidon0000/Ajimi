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
  idleSeconds: number(env.IDLE_SECONDS, 600),
  autoSession: env.AUTO_SESSION === "1"
    ? {
        appPath: env.APP_PATH,
        bundleId: env.BUNDLE_ID,
        deviceType: env.DEVICE_TYPE,
        ttlSeconds: number(env.TTL_SECONDS, 0),
      }
    : undefined,
};
