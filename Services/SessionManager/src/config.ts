import { randomBytes } from "node:crypto";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { hostname } from "node:os";
import { defaultDeviceType } from "./hosts/lease.ts";

/** リポジトリの直下 */
export const repositoryRoot = resolve(dirname(fileURLToPath(import.meta.url)), "../../..");

const env = process.env;
const dataFile = (name: string) => join(repositoryRoot, "Services/SessionManager/.data", name);

/** 数字の設定。打ち間違いを NaN のまま使うと、時間切れや台数の判定が黙って効かなくなるので、起動を止める */
function number<T>(name: string, fallback: T): number | T {
  const value = env[name];
  if (!value) return fallback;
  const parsed = Number(value);
  if (Number.isNaN(parsed)) throw new Error(`${name} は数字で指定する: ${value}`);
  return parsed;
}

/**
 * 環境変数から読む設定。主なものの意味は Docs/server/README.md の「設定」にある。
 * 値だけを持つ。部品は、使うコマンド（main.ts、join.ts、updateApp.ts）が組み立てる。
 * 秘密と、片方だけだと困る組（Cloudflare Access、GitHub App）は、それぞれのファイルが読んで確かめる。
 */
export const config = {
  port: number("PORT", 8787),
  adminToken: env.ADMIN_TOKEN ?? randomBytes(18).toString("base64url"),
  publicUrl: env.PUBLIC_URL,
  tunnel: env.TUNNEL === "1",
  webDir: env.WEB_DIST ?? join(repositoryRoot, "Apps/Web/dist"),
  idleSeconds: number("IDLE_SECONDS", 60),
  /** この Mac に載せる端末の数。0 なら、受付だけをして、端末は別の Mac に任せる（ADR 0024） */
  maxSessions: number("MAX_SESSIONS", 1),
  /** 端末 1 台の準備（消去、起動、アプリの導入）を待つ上限。遅い Mac で延ばす */
  prepareSeconds: number("PREPARE_SECONDS", 300),
  /** Cloudflare の TURN（ADR 0020）。両方あれば使う。無ければ STUN だけ。 */
  turnKeyId: env.CLOUDFLARE_TURN_KEY_ID,
  turnApiToken: env.CLOUDFLARE_TURN_API_TOKEN,
  /** 集計の保存先（ADR 0021） */
  statsFile: env.STATS_FILE ?? dataFile("stats.json"),
  /** 利用時間の保存先と、1 人が 1 か月に使える分数。0 なら記録だけ（ADR 0043） */
  usageFile: env.USAGE_FILE ?? dataFile("usage.json"),
  usageMinutesPerMonth: number("USAGE_MINUTES_PER_MONTH", 0),
  /** 登録した Mac と、参加用トークンの保存先（ADR 0025） */
  hostsFile: env.HOSTS_FILE ?? dataFile("hosts.json"),
  /** make join で載せる端末の数。省くと、コアとメモリから決める */
  devices: number("DEVICES", undefined),
  /** make join で使う、この Mac の鍵の保存先 */
  hostKeyFile: env.HOST_KEY_FILE ?? dataFile("host-key"),
  /** 1 にすると、トップ（/）を開いた人に端末を 1 台ずつ割り当てる */
  join: env.JOIN === "1",
  /** 名前付きトンネルのトークン（Cloudflare の Zero Trust で作る）。あれば PUBLIC_URL も要る（ADR 0012） */
  tunnelToken: env.TUNNEL_TOKEN,
  /** 管理画面に出す、この Mac の名前 */
  hostName: env.HOST_NAME ?? hostname().replace(/\.local$/, ""),
  /** スロットごとに sim-agent を 1 つ起動する。ポートは agentPort + スロット番号（ADR 0011） */
  agentPort: number("AGENT_PORT", 9100),
  agentBinary: env.SIM_AGENT_BIN ?? join(repositoryRoot, "Services/SimulatorAgent/.build/release/sim-agent"),
  /** 端末の名前の番号をずらす（既定 0）。稼働中のサービスと同じ Mac で開発するとき、別の端末を使うために使う */
  deviceSlotOffset: number("DEVICE_SLOT_OFFSET", 0),
  /** 端末に入れるアプリ。APP_PATH が無ければ、make app でビルドしたものを使う（ADR 0027） */
  appPath: env.APP_PATH,
  bundleId: env.BUNDLE_ID,
  appStoreDir: env.APP_STORE ?? dataFile("app"),
  deviceType: env.DEVICE_TYPE ?? defaultDeviceType,
  autoSession: env.AUTO_SESSION === "1"
    ? {
        appPath: env.APP_PATH,
        bundleId: env.BUNDLE_ID,
        ttlSeconds: number("TTL_SECONDS", 0),
      }
    : undefined,
  /** GitHub App の保存先（ADR 0029） */
  githubAppFile: env.GITHUB_APP_FILE ?? dataFile("github-app.json"),
  /** PR ごとのプレビュー（ADR 0028、0029、0039）。PR_REPO=owner/name を指定すると有効になる */
  previews: env.PR_REPO
    ? {
        repo: env.PR_REPO,
        comment: env.PR_COMMENT === "0" ? false : env.PR_COMMENT === "1" ? true : ("auto" as const),
        syncSeconds: number("PR_SYNC_SECONDS", 30),
        keep: number("PR_KEEP", 100),
        storeDir: env.PR_STORE ?? dataFile("previews"),
      }
    : undefined,
};
