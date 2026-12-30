// 動作確認用: 2 台以上の Mac がつながった受付で、振り分け、操作、WebRTC の映像、返却を通しで確かめる。
// 使い方: node scripts/fleet-check.ts <ベース URL> <管理トークン>
import { PeerConnection } from "node-datachannel";
import WebSocket from "ws";
import type { ServerEvent, SessionInfo } from "@wis/protocol";
import { adminClient, sleep } from "./admin.ts";

const [base, token] = process.argv.slice(2);
if (!base || !token) throw new Error("使い方: node scripts/fleet-check.ts <ベース URL> <管理トークン>");
const admin = adminClient(base, token);

/** ブラウザの代わりにつなぎ、WebRTC の映像を受ける */
async function watch(id: string) {
  const url = new URL(`/ws/${id}`, base);
  url.protocol = url.protocol.replace("http", "ws");
  const ws = new WebSocket(url);
  const seen = { jpegs: 0, rtcBytes: 0, rtc: "なし", path: "" };
  const pc = new PeerConnection("viewer", { iceServers: [] });
  const say = (message: unknown) => ws.send(JSON.stringify(message));
  pc.onLocalDescription((sdp, type) => type === "answer" && say({ type, sdp }));
  pc.onLocalCandidate((candidate, mid) => say({ type: "candidate", candidate, mid }));
  pc.onTrack((track) => track.onMessage((data) => (seen.rtcBytes += data.length)));
  ws.on("message", (data, binary) => {
    if (binary) return void seen.jpegs++;
    const event = JSON.parse(data.toString()) as ServerEvent;
    if (event.type === "offer") pc.setRemoteDescription(event.sdp, "offer");
    if (event.type === "candidate") pc.addRemoteCandidate(event.candidate, event.mid);
    if (event.type === "rtc") seen.rtc = event.state;
  });
  await new Promise((open, reject) => ws.once("open", open).once("error", reject));
  const start = Date.now();
  while (seen.jpegs === 0 && Date.now() - start < 30_000) await sleep(50);
  const first = (Date.now() - start) / 1000;
  say({ type: "rtcStart" });
  await sleep(2_000);
  for (let i = 0; i < 4; i++) {
    say({ type: "touch", action: "swipe", x: i % 2 ? 0.15 : 0.85, y: 0.5, x2: i % 2 ? 0.85 : 0.15, y2: 0.5 });
    await sleep(1_000);
  }
  const jpegsBefore = seen.jpegs;
  const bytesBefore = seen.rtcBytes;
  say({ type: "touch", action: "swipe", x: 0.85, y: 0.5, x2: 0.15, y2: 0.5 });
  await sleep(1_500);
  const result = { first, rtc: seen.rtc, rtcKB: Math.round((seen.rtcBytes - bytesBefore) / 1024), jpegsDuringRtc: seen.jpegs - jpegsBefore };
  pc.close();
  ws.close();
  return result;
}

const total = (await admin.slots()).length;
const ids: string[] = [];
let ok = true;
try {
  for (let i = 0; i < total; i++) ids.push(await admin.join());
  const sessions = (await (await fetch(new URL("/api/sessions", base), { headers: { authorization: `Bearer ${token}` } })).json()) as SessionInfo[];
  const results = await Promise.all(ids.map(watch));
  results.forEach((r, i) => {
    const good = r.rtc === "connected" && r.rtcKB > 0 && r.jpegsDuringRtc === 0;
    ok &&= good;
    console.log(`${good ? "OK" : "NG"} ${sessions.find((s) => s.id === ids[i])?.device}: 最初の画面 ${r.first.toFixed(1)} 秒、WebRTC ${r.rtc}、映像 ${r.rtcKB} KB、その間の JPEG ${r.jpegsDuringRtc} 枚`);
  });
} finally {
  await Promise.all(ids.map((id) => admin.terminate(id)));
}
const after = await admin.slots();
ok &&= after.every((s) => s.state !== "AVAILABLE" && s.state !== "IN_USE");
console.log(`返却の直後: ${after.map((s) => s.state).join(", ")}`);
process.exit(ok ? 0 : 1);
