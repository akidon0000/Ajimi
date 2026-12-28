// この Mac の端末を、別の Mac で動いている受付に貸し出す（ADR 0025）。
// 使い方: node src/join.ts <受付の URL>。参加用トークンは、初めての登録のときだけ環境変数 JOIN_TOKEN で渡す（Tools/join.sh が尋ねる）
import { randomBytes } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { cpus, totalmem } from "node:os";
import { dirname } from "node:path";
import { recommendedDevices } from "./balance.ts";
import { config } from "./config.ts";
import { HostLink, hostUrl } from "./hostLink.ts";
import { LocalHost } from "./localHost.ts";
import { readMachine } from "./machine.ts";

const url = process.argv[2];
const usage = (message: string): never => {
  console.error(message);
  process.exit(1);
};
if (!url) usage("使い方: make join URL=<受付の URL>");
try {
  hostUrl(url!);
} catch (error) {
  usage(error instanceof Error ? error.message : String(error));
}

function loadKey(file: string): string {
  if (existsSync(file)) return readFileSync(file, "utf8").trim();
  const key = randomBytes(32).toString("base64url");
  mkdirSync(dirname(file), { recursive: true });
  writeFileSync(file, key, { mode: 0o600 });
  return key;
}

const size = config.devices ?? recommendedDevices(cpus().length, totalmem() / 1024 ** 3);
const host = (() => {
  try {
    return new LocalHost({ ...config.localHost, size, readMachine });
  } catch (error) {
    return usage(error instanceof Error ? error.message : String(error));
  }
})();
const link = new HostLink({
  url: url!,
  key: loadKey(config.hostKeyFile),
  joinToken: process.env.JOIN_TOKEN,
  host,
  deviceType: config.deviceType,
  onFatal: (message) => {
    console.error(`終了する: ${message}`);
    process.exit(1);
  },
});
console.log(`この Mac の端末 ${size} 台を、${new URL(url!).origin} に貸し出す。準備は 1 台ずつ、1 分半ほどかかる`);
host.start();
link.start();

const shutdown = () => {
  link.stop();
  process.exit(0);
};
process.on("SIGINT", shutdown);
process.on("SIGTERM", shutdown);
