// 動作確認用: sim-agent に直接つないで H.264 を有効にし、フレームの数・キーフレームの間隔・NAL の種類を出す。
// 使い方: node scripts/agent-video.ts <ポート> --device "WebIOSSim iPhone 17 Pro #9" [--seconds 8] [--keyframe-at 3] [--out out.h264]
// 先に sim-agent を `sim-agent --port <ポート>` で動かしておく。稼働中のサービスの端末（#1）を使わないよう、--device は必ず指定する。
import { writeFileSync } from "node:fs";
import WebSocket from "ws";
import { parseAgentFrame } from "../src/hosts/frames.ts";

const args = process.argv.slice(2);
const flag = (name: string) => (args.includes(name) ? args[args.indexOf(name) + 1] : undefined);
const port = Number(args.find((a) => /^\d+$/.test(a)));
const device = flag("--device");
if (!port || !device) {
  console.error("使い方: node scripts/agent-video.ts <ポート> --device <端末の名前>");
  process.exit(2);
}
const seconds = Number(flag("--seconds") ?? 8);
const keyframeAt = flag("--keyframe-at") ? Number(flag("--keyframe-at")) : undefined;
const out = flag("--out");

const ws = new WebSocket(`ws://127.0.0.1:${port}`);
const keyTimes: number[] = [];
const chunks: Buffer[] = [];
let frames = 0;
let bytes = 0;
let firstNals = "";
const startedAt = Date.now();

const nalTypes = (data: Buffer) => {
  const types: number[] = [];
  for (let i = 0; i + 4 < data.length; i++) {
    if (data[i] === 0 && data[i + 1] === 0 && data[i + 2] === 0 && data[i + 3] === 1) types.push(data[i + 4]! & 0x1f);
  }
  return types;
};

ws.on("open", () => {
  ws.send(JSON.stringify({ type: "start", deviceName: device, deviceType: "iPhone 17 Pro" }));
  ws.send(JSON.stringify({ type: "video", enabled: true }));
  if (keyframeAt !== undefined) setTimeout(() => ws.send(JSON.stringify({ type: "keyframe" })), keyframeAt * 1000);
  setTimeout(() => {
    const gaps = keyTimes.slice(1).map((t, i) => ((t - keyTimes[i]!) / 1000).toFixed(1));
    console.log(`H.264 ${frames} 枚 / ${seconds} 秒、${Math.round(bytes / 1024)} KB、キーフレーム ${keyTimes.length} 回（間隔 ${gaps.join(", ")} 秒）`);
    console.log(`最初のフレームの NAL の種類: ${firstNals}（7 = SPS、8 = PPS、5 = IDR、1 = 非 IDR）`);
    if (out) writeFileSync(out, Buffer.concat(chunks));
    ws.close();
    process.exit(frames > 0 ? 0 : 1);
  }, seconds * 1000);
});
ws.on("message", (data, isBinary) => {
  if (!isBinary) return console.log("event", data.toString());
  const frame = parseAgentFrame(data as Buffer);
  if (frame.kind !== "h264") return;
  frames += 1;
  bytes += frame.data.length;
  chunks.push(frame.data);
  if (frames === 1) firstNals = nalTypes(frame.data).join(",");
  if (frame.keyframe) keyTimes.push(Date.now() - startedAt);
});
ws.on("error", (error) => {
  console.error("つながらない", error.message);
  process.exit(1);
});
