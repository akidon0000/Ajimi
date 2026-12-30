// 動作確認用: 端末に印を付けて返却し、準備が済んだあとに印が残っていないことを確かめる（ADR 0023）。
// 使い方: node scripts/reset-check.ts <ベース URL> <管理トークン>（Session Manager と同じ Mac で動かす）
// 残っていなければ終了コード 0、残っていれば 1。
import { execFileSync } from "node:child_process";
import { existsSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { adminClient, sleep } from "./admin.ts";

const [base, token] = process.argv.slice(2);
if (!base || !token) throw new Error("使い方: node scripts/reset-check.ts <ベース URL> <管理トークン>");
const admin = adminClient(base, token);
const simctl = (...args: string[]) => execFileSync("/usr/bin/xcrun", ["simctl", ...args], { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }).trim();

const before = await admin.slots();
const id = await admin.join();
const used = (await admin.slots()).find((s) => s.state === "IN_USE" && before[s.slot]!.state !== "IN_USE");
if (!used) throw new Error("借りた端末が分からない");
if (!used.deviceName.startsWith("WebIOSSim")) throw new Error(`専用の端末ではないので、書き込まない: ${used.deviceName}`);

const { devices } = JSON.parse(simctl("list", "devices", "-j")) as { devices: Record<string, { name: string; udid: string }[]> };
const matches = Object.values(devices).flat().filter((d) => d.name === used.deviceName);
if (matches.length !== 1) throw new Error(`${used.deviceName} が ${matches.length} 台ある`);
const udid = matches[0]!.udid;
await sleep(3000);

const readDefaults = () => {
  try {
    return simctl("spawn", udid, "defaults", "read", "com.example.wis", "leak");
  } catch {
    return undefined;
  }
};
const safariMarker = () => join(simctl("get_app_container", udid, "com.apple.mobilesafari", "data"), "Library", "wis-leak.txt");

simctl("spawn", udid, "defaults", "write", "com.example.wis", "leak", "secret");
writeFileSync(safariMarker(), "secret");
if (readDefaults() !== "secret" || !existsSync(safariMarker())) throw new Error("印を付けられなかった");
console.log(`${used.deviceName}（${udid}）に印を付けた。返却する`);

await admin.terminate(id);
const seconds = await admin.waitForSlots((slots) => slots[used.slot]!.state === "AVAILABLE");
const leaks = [readDefaults() && "設定（defaults）", existsSync(safariMarker()) && "Safari の保存先"].filter(Boolean);
console.log(`空きに戻るまで ${seconds.toFixed(1)} 秒。残った印: ${leaks.join("、") || "なし"}`);
process.exit(leaks.length > 0 ? 1 : 0);
