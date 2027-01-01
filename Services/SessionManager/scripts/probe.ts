// 動作確認用: セッションの URL（または ID）へつないで、画面の受信とフレームレートを測り、タップを送る。
// 使い方: node scripts/probe.ts <セッション URL または ID> [--tap x,y] [--swipe x,y,x2,y2] [--text 文字列] [--home] [--out frame.jpg] [--seconds 秒] [--wait 秒]
// --wait は、測り終えても 1 枚も届いていないとき、最初の 1 枚を待つ上限
import { writeFileSync } from "node:fs";
import WebSocket from "ws";

const args = process.argv.slice(2);
const target = args[0] ?? "";
const flag = (name: string) => {
  const index = args.indexOf(name);
  return index >= 0 ? args[index + 1] : undefined;
};
const url = new URL(target.includes("://") ? target : `http://localhost:8787/s/${target}`);
const id = url.pathname.split("/").pop()!;
const ws = new WebSocket(`${url.protocol === "https:" ? "wss" : "ws"}://${url.host}/ws/${id}`);

let frames = 0;
let bytes = 0;
let first: Buffer | undefined;
let startedAt = 0;
const out = flag("--out");

ws.on("message", (data, isBinary) => {
  if (isBinary) {
    const buffer = data as Buffer;
    frames += 1;
    bytes += buffer.length;
    first = buffer;
    if (!startedAt) startedAt = Date.now();
  } else {
    console.log("event", data.toString());
  }
});
ws.on("open", () => {
  setTimeout(() => {
    const tap = flag("--tap");
    if (tap) {
      const [x, y] = tap.split(",").map(Number);
      ws.send(JSON.stringify({ type: "touch", action: "tap", x, y }));
      console.log("tap を送った", x, y);
    }
    const swipe = flag("--swipe");
    if (swipe) {
      const [x, y, x2, y2] = swipe.split(",").map(Number);
      ws.send(JSON.stringify({ type: "touch", action: "swipe", x, y, x2, y2 }));
    }
    const text = flag("--text");
    if (text) ws.send(JSON.stringify({ type: "textInput", text }));
    const home = args.includes("--home");
    if (home) ws.send(JSON.stringify({ type: "button", name: "home" }));
  }, 2000);
  const report = () => {
    const seconds = Math.max((Date.now() - (startedAt || Date.now())) / 1000, 0.001);
    console.log(`受信 ${frames} 枚 / ${seconds.toFixed(1)} 秒 = ${(frames / seconds).toFixed(1)} fps、${Math.round(bytes / Math.max(frames, 1) / 1024)} KB/枚`);
    if (out && first) writeFileSync(out, first);
    ws.close();
    process.exit(frames > 0 ? 0 : 1);
  };
  const deadline = Date.now() + Number(flag("--wait") ?? 0) * 1000;
  const finish = () => (frames > 0 || Date.now() >= deadline ? report() : void setTimeout(finish, 500));
  setTimeout(finish, Number(flag("--seconds") ?? 8) * 1000);
});
ws.on("error", (error) => {
  console.error("接続できない", error.message);
  process.exit(1);
});
