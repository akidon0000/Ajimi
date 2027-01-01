// 手元のスマホの傾きとカメラを、Simulator のアプリに送る試作のサーバー。
// 使い方: node Spikes/Motion/server.ts [--tunnel]
// 出てきた URL を iPhone の Safari か Android の Chrome で開く。傾きとカメラは HTTPS でないと読めないので、実機では --tunnel を付ける。

import { randomBytes, timingSafeEqual } from "node:crypto";
import { execFile, spawn, type ChildProcess } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer, type IncomingMessage } from "node:http";
import { createRequire } from "node:module";
import { join, resolve } from "node:path";
import { promisify } from "node:util";
import type { WebSocket as Socket, WebSocketServer as SocketServer } from "ws";
import type { InputEvent } from "../../Packages/Protocol/src/index.ts";
import { AgentClient } from "../../Services/SessionManager/src/hosts/agent.ts";
import { startQuickTunnel } from "../../Services/SessionManager/src/http/tunnel.ts";
import { createConverter, MotionFile, type BrowserMotion } from "./motion.ts";

const here = import.meta.dirname;
const root = resolve(here, "../..");
const require = createRequire(join(root, "Services/SessionManager/package.json"));
const { WebSocketServer } = require("ws") as { WebSocketServer: typeof SocketServer };
const run = promisify(execFile);

const port = Number(process.env.PORT ?? 8795);
const agentPort = Number(process.env.AGENT_PORT ?? 9310);
const deviceName = "WIS Motion Spike";
const recordings = join(here, ".build/recordings");
/** URL を知っている人だけが使えるようにする */
const token = process.env.SPIKE_TOKEN ?? randomBytes(12).toString("base64url");
mkdirSync(recordings, { recursive: true });

const agent = new AgentClient(agentPort, join(root, "Services/SimulatorAgent/.build/release/sim-agent"));
/** つないでいるページ */
const viewers = new Set<Socket>();
let lastFrame: Buffer | undefined;
let udid: string | undefined;
let file: MotionFile | undefined;
let convert = createConverter();
let recording: { startedAt: number; samples: BrowserMotion[] } | undefined;
let camera: ChildProcess | undefined;
let replay: { cancelled: boolean } | undefined;

agent.handlers = {
  onEvent(event) {
    if (event.type === "ready") udid = event.udid;
    if (event.type === "error") console.warn("[agent]", event.message);
  },
  onFrame(frame) {
    if (frame.kind !== "jpeg") return;
    lastFrame = frame.jpeg;
    // 送りきれていない人には、この 1 枚を飛ばす
    for (const viewer of viewers) if (viewer.bufferedAmount < 200_000) viewer.send(frame.jpeg);
  },
  onClose() {
    console.error("sim-agent との接続が切れた");
    process.exit(1);
  },
};

function apply(sample: BrowserMotion): void {
  file?.write(convert(sample));
}

/** カメラの映像 1 枚。書き込みが追いつかないときは、ためずに捨てる */
function showCamera(jpeg: Buffer): void {
  const input = camera?.stdin;
  if (!input || input.writableLength > 300_000 || jpeg.length < 4 || jpeg.readUInt16BE(0) !== 0xffd8) return;
  const length = Buffer.alloc(4);
  length.writeUInt32LE(jpeg.length);
  input.write(Buffer.concat([length, jpeg]));
}

/** 録った動きを、録ったときと同じ間隔で流す */
async function play(name: string): Promise<void> {
  if (replay) replay.cancelled = true;
  const current = (replay = { cancelled: false });
  const samples = JSON.parse(readFileSync(join(recordings, name), "utf8")) as BrowserMotion[];
  convert = createConverter();
  // 起動の間も、録画の最初の向きにしておく
  apply(samples[0]!);
  broadcast({ type: "replay", active: true });
  await launch(true);
  const start = performance.now();
  for (const sample of samples) {
    const wait = sample.t - samples[0]!.t - (performance.now() - start);
    if (wait > 1) await new Promise((done) => setTimeout(done, wait));
    if (current.cancelled) return;
    apply(sample);
  }
  replay = undefined;
  convert = createConverter();
  broadcast({ type: "replay", active: false });
}

/** 端末に入れたアプリ */
let installedBundleId: string | undefined;

/** 前のデータを残さないよう、消してから入れる */
async function install(path: string): Promise<void> {
  const { stdout } = await run("plutil", ["-extract", "CFBundleIdentifier", "raw", join(path, "Info.plist")]);
  const bundleId = stdout.trim();
  await run("xcrun", ["simctl", "uninstall", udid!, bundleId]).catch(() => {});
  await run("xcrun", ["simctl", "install", udid!, path]);
  installedBundleId = bundleId;
}

/** アプリを、動きとカメラの dylib を差し込んで起動し直す。アプリ自体は変えない */
async function launch(waitForMotion = false): Promise<void> {
  if (!installedBundleId) return;
  const started = `/tmp/wis-motion/${udid}.started`;
  rmSync(started, { force: true });
  await run("xcrun", ["simctl", "launch", "--terminate-running-process", udid!, installedBundleId, "-log"], {
    env: { ...process.env, SIMCTL_CHILD_DYLD_INSERT_LIBRARIES: ["motion", "camera"].map((name) => join(here, `.build/${name}-agent.dylib`)).join(":") },
  });
  // 再生のときは、アプリがセンサーを使い始めるまで待つ。使わないアプリもあるので、5 秒で先へ進む
  for (let waited = 0; waitForMotion && waited < 5000 && !existsSync(started); waited += 4) await new Promise((done) => setTimeout(done, 4));
}

const latestRecording = () => readdirSync(recordings).filter((name) => name.endsWith(".json")).sort().at(-1);

function broadcast(message: object): void {
  for (const viewer of viewers) viewer.send(JSON.stringify(message));
}

const isVector = (value: unknown) => value === null || (Array.isArray(value) && value.length === 3 && value.every(Number.isFinite));
const isSample = (value: BrowserMotion) =>
  [value.t, value.alpha, value.beta, value.gamma].every(Number.isFinite) && isVector(value.acc) && isVector(value.accG);

function receive(viewer: Socket, message: { type?: string } & Record<string, unknown>): void {
  switch (message.type) {
    case "motion": {
      const sample = message.sample as BrowserMotion;
      if (!sample || !isSample(sample)) return;
      // 再生の間は、手元の傾きを混ぜない
      if (!replay) apply(sample);
      if (recording && recording.samples.length < 60 * 60 * 5) recording.samples.push(sample);
      return;
    }
    case "touch":
      return agent.send(message as unknown as InputEvent);
    case "ping":
      return viewer.send(JSON.stringify({ type: "pong", at: message.at }));
    case "record":
      recording = { startedAt: Date.now(), samples: [] };
      return broadcast({ type: "recording", active: true });
    case "stop": {
      const done = recording;
      recording = undefined;
      if (done && done.samples.length > 1) writeFileSync(join(recordings, `${done.startedAt}.json`), JSON.stringify(done.samples));
      return broadcast({ type: "recording", active: false, has: latestRecording() !== undefined });
    }
    case "play": {
      const name = latestRecording();
      if (name) play(name).catch((error) => console.error("再生できない", error));
      return;
    }
    case "restart":
      launch().catch((error) => console.error("起動できない", error));
  }
}

const same = (value: string | null | undefined) => {
  const given = Buffer.from(value ?? "");
  const wanted = Buffer.from(token);
  return given.length === wanted.length && timingSafeEqual(given, wanted);
};
/** 鍵付きの URL を 1 回開くと Cookie に残る */
const allowed = (request: IncomingMessage, url: URL) => same(url.searchParams.get("k")) || same(request.headers.cookie?.match(/(?:^|; )wis_key=([\w-]+)/)?.[1]);

const server = createServer((request, response) => {
  const url = new URL(request.url ?? "/", "http://localhost");
  if (!allowed(request, url) || url.pathname !== "/") {
    response.writeHead(404).end();
    return;
  }
  const headers = {
    "content-type": "text/html; charset=utf-8",
    "cache-control": "no-store",
    "referrer-policy": "no-referrer",
    "set-cookie": `wis_key=${token}; Path=/; Max-Age=31536000; HttpOnly; SameSite=Lax${tunnel || process.env.PUBLIC_URL ? "; Secure" : ""}`,
  };
  // 鍵を履歴やスクリーンショットに残さない
  if (url.searchParams.has("k")) return void response.writeHead(302, { ...headers, location: url.pathname }).end();
  response.writeHead(200, headers);
  response.end(readFileSync(join(here, "page.html")));
});
const sockets = new WebSocketServer({ noServer: true, maxPayload: 1024 * 1024 });
server.on("upgrade", (request, socket, head) => {
  const url = new URL(request.url ?? "/", "http://localhost");
  // Cookie はよそのページからの接続にも付くので、同じ場所のページからだけ受ける
  const origin = request.headers.origin;
  if (url.pathname !== "/ws" || !allowed(request, url) || (origin && new URL(origin).host !== request.headers.host)) return socket.destroy();
  sockets.handleUpgrade(request, socket, head, (viewer) => {
    viewers.add(viewer);
    viewer.on("close", () => viewers.delete(viewer));
    viewer.on("message", (data, isBinary) => {
      if (isBinary) return showCamera(data as Buffer);
      try {
        receive(viewer, JSON.parse(data.toString()));
      } catch {
        // 読めないメッセージは捨てる
      }
    });
    viewer.send(JSON.stringify({ type: "recording", active: recording !== undefined, has: latestRecording() !== undefined }));
    if (lastFrame) viewer.send(lastFrame);
  });
});

function shutdown(): void {
  agent.close();
  file?.close();
  camera?.stdin?.end();
  tunnel?.process.kill();
  process.exit(0);
}
let tunnel: Awaited<ReturnType<typeof startQuickTunnel>> | undefined;
process.on("SIGINT", shutdown);
process.on("SIGTERM", shutdown);

const app = join(here, ".build/Ball.app");
if (!existsSync(app)) throw new Error("先に Spikes/Motion/build.sh を実行してください");
await agent.connect();
agent.send({ type: "start", deviceName, deviceType: "iPhone 17 Pro", fps: 30, maxLongSide: 1100 });
for (let waited = 0; !udid; waited += 100) {
  if (waited > 120_000) throw new Error("端末が用意できなかった");
  await new Promise((done) => setTimeout(done, 100));
}
file = new MotionFile(udid);
camera = spawn(join(here, ".build/camera-writer"), [`/tmp/wis-motion/${udid}-camera.bin`], { stdio: ["pipe", "inherit", "inherit"] });
camera.stdin!.on("error", () => {});
camera.once("exit", (code) => console.warn(`camera-writer が終わった（コード ${code}）`));
await install(app);
await launch();
await new Promise<void>((done) => server.listen(port, "127.0.0.1", done));
console.log(`この Mac で開く: http://localhost:${port}/?k=${token}`);
if (process.argv.includes("--tunnel")) {
  tunnel = await startQuickTunnel(port);
  console.log(`スマホで開く: ${tunnel.url}/?k=${token}`);
}
