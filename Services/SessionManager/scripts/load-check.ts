// 動作確認用: 端末を N 台借りて操作し続け、Mac の負荷と、返却から空きに戻るまでの時間を測る。
// 使い方: node scripts/load-check.ts <ベース URL> <管理トークン> <台数> [秒数（既定 20）]
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import WebSocket from "ws";
import { adminClient, sleep } from "./admin.ts";

const [base, token, count, duration] = process.argv.slice(2);
if (!base || !token || !count) throw new Error("使い方: node scripts/load-check.ts <ベース URL> <管理トークン> <台数> [秒数]");
const admin = adminClient(base, token);
const run = promisify(execFile);
const memoryFree = async () => Number((await run("/usr/bin/memory_pressure", ["-Q"])).stdout.match(/free percentage: (\d+)%/)?.[1]);
const cpuIdle = async () => Number((await run("/usr/bin/top", ["-l", "2", "-s", "2", "-n", "0"])).stdout.match(/.*CPU usage.*?([\d.]+)% idle/gs)?.join("").match(/([\d.]+)% idle/g)?.at(-1)?.split("%")[0]);

const frames: number[] = [];
const ids: string[] = [];
const sockets: WebSocket[] = [];
const timers: NodeJS.Timeout[] = [];
try {
  for (let i = 0; i < Number(count); i++) {
    const id = await admin.join();
    ids.push(id);
    frames[i] = 0;
    const url = new URL(`/ws/${id}`, base);
    url.protocol = url.protocol.replace("http", "ws");
    const ws = new WebSocket(url);
    sockets.push(ws);
    ws.on("message", (_, binary) => binary && frames[i]!++);
    await new Promise((open, reject) => ws.once("open", open).once("error", reject));
    ws.send(JSON.stringify({ type: "rtcStart" })); // 相手はいないが、H.264 の変換も動かして負荷に含める
    let left = true;
    timers.push(setInterval(() => {
      ws.send(JSON.stringify({ type: "touch", action: "swipe", x: left ? 0.85 : 0.15, y: 0.5, x2: left ? 0.15 : 0.85, y2: 0.5 }));
      left = !left;
    }, 1000));
  }
  const joined = Date.now();
  while (frames.some((n) => n < 2) && Date.now() - joined < 30_000) await sleep(100);
  console.log(`全員に画面が出るまで ${((Date.now() - joined) / 1000).toFixed(1)} 秒`);
  frames.fill(0);
  const start = Date.now();
  const idle: number[] = [];
  const free: number[] = [];
  while (Date.now() - start < Number(duration ?? 20) * 1000) {
    idle.push(await cpuIdle());
    free.push(await memoryFree());
    if (free.at(-1)! < 40) {
      console.log("メモリの空きが 40% を切ったので止める");
      break;
    }
  }
  const seconds = (Date.now() - start) / 1000;
  console.log(`${count} 台: CPU の空き ${idle.map((v) => v.toFixed(0)).join(", ")} %、メモリの空き ${free.join(", ")} %、JPEG ${frames.map((n) => (n / seconds).toFixed(1)).join(", ")} 枚/秒`);
} finally {
  timers.forEach(clearInterval);
  sockets.forEach((ws) => ws.close());
  await Promise.all(ids.map((id) => admin.terminate(id)));
}
if (process.argv[6] === "--no-wait") process.exit(0);
console.log(`全部が空きに戻るまで ${(await admin.waitForSlots((slots) => slots.every((s) => s.state === "AVAILABLE"), 1_000_000)).toFixed(1)} 秒`);
