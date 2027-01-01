import assert from "node:assert/strict";
import { after, test } from "node:test";
import { cleanup, PeerConnection, RtcpReceivingSession } from "node-datachannel";
import type { ServerEvent } from "@wis/protocol";
import { createViewerPeer, toNativeIceServers } from "../src/hosts/peer.ts";

/** 受け手（ブラウザの代わり）。offer を受けて answer を返し、届いた RTP の数を数える。 */
function createReceiver(sendSignal: (signal: { type: "answer"; sdp: string } | { type: "candidate"; candidate: string; mid: string }) => void) {
  const pc = new PeerConnection("receiver", { iceServers: [], bindAddress: "127.0.0.1" });
  let packets = 0;
  pc.onLocalDescription((sdp, type) => {
    if (type === "answer") sendSignal({ type: "answer", sdp });
  });
  pc.onLocalCandidate((candidate, mid) => sendSignal({ type: "candidate", candidate, mid }));
  pc.onTrack((track) => {
    track.setMediaHandler(new RtcpReceivingSession());
    track.onMessage(() => {
      packets += 1;
    });
  });
  return { pc, packets: () => packets };
}

// libdatachannel のスレッドが残ると、テストのプロセスが終わらない
after(() => cleanup());

// libdatachannel のスレッドが残ると、テストのプロセスが終わらない
after(() => cleanup());

const idr = (size: number) => Buffer.concat([Buffer.from([0, 0, 0, 1, 0x65]), Buffer.alloc(size, 7)]);

test("offer と answer が済んでも、最初のキーフレームを送るまでは connected にしない。送ると connected になり、RTP が届く（I1）", async () => {
  const states: string[] = [];
  let opened = false;
  const receiver = createReceiver((signal) => peer.handleSignal(signal));
  const logs: string[] = [];
  const peer = createViewerPeer(
    {
      onSignal: (event: ServerEvent) => {
        if (event.type === "offer") receiver.pc.setRemoteDescription(event.sdp, "offer");
        if (event.type === "candidate") receiver.pc.addRemoteCandidate(event.candidate, event.mid);
      },
      onOpen: () => {
        opened = true;
      },
      onState: (state) => states.push(state),
    },
    [],
    { bindAddress: "127.0.0.1", log: (line) => logs.push(line) },
  );
  peer.start();
  await waitFor(() => opened, 5000);
  assert.equal(peer.isConnected(), false, "映像のフレームを送るまでは、JPEG を止めない");
  assert.ok(!states.includes("connected"));

  peer.sendFrame({ data: idr(3000), keyframe: true, timestampMs: 1000 });
  assert.equal(peer.isConnected(), true);
  assert.ok(states.includes("connected"));
  await waitFor(() => receiver.packets() > 0, 3000);
  assert.ok(receiver.packets() >= 2, "3000 バイトの NAL は複数の RTP パケットに分かれる");
  assert.ok(logs.some((l) => l.includes("[webrtc] 経路")), "使われた経路（直接か中継か）をログに残す（I4）");

  peer.close();
  receiver.pc.close();
});

test("不正な answer や candidate を渡しても例外にならず、failed を知らせる（C1）", async () => {
  const states: string[] = [];
  const peer = createViewerPeer({ onSignal: () => {}, onOpen: () => {}, onState: (s) => states.push(s) }, [], { bindAddress: "127.0.0.1" });
  peer.start();
  assert.doesNotThrow(() => peer.handleSignal({ type: "answer", sdp: "x" }));
  assert.doesNotThrow(() => peer.handleSignal({ type: "candidate", candidate: "a=end-of-candidates", mid: "0" }));
  assert.ok(states.includes("failed"));
  peer.close();
});

test("最初のフレームがキーフレームでないときは、キーフレームが来るまで送らない", async () => {
  let opened = false;
  const receiver = createReceiver((signal) => peer.handleSignal(signal));
  const peer = createViewerPeer(
    {
      onSignal: (event: ServerEvent) => {
        if (event.type === "offer") receiver.pc.setRemoteDescription(event.sdp, "offer");
        if (event.type === "candidate") receiver.pc.addRemoteCandidate(event.candidate, event.mid);
      },
      onOpen: () => {
        opened = true;
      },
      onState: () => {},
    },
    [],
    { bindAddress: "127.0.0.1" },
  );
  peer.start();
  await waitFor(() => opened, 5000);

  peer.sendFrame({ data: Buffer.concat([Buffer.from([0, 0, 0, 1, 0x41]), Buffer.alloc(50, 1)]), keyframe: false, timestampMs: 1000 });
  await sleep(300);
  assert.equal(receiver.packets(), 0, "キーフレームの前の差分は捨てる");

  peer.sendFrame({ data: idr(50), keyframe: true, timestampMs: 1033 });
  await waitFor(() => receiver.packets() > 0, 3000);
  peer.close();
  receiver.pc.close();
});

test("close のあとは sendFrame を呼んでも例外にならない", () => {
  const peer = createViewerPeer({ onSignal: () => {}, onOpen: () => {}, onState: () => {} }, [], { bindAddress: "127.0.0.1" });
  peer.start();
  peer.close();
  assert.doesNotThrow(() => peer.sendFrame({ data: idr(10), keyframe: true, timestampMs: 1 }));
  assert.equal(peer.isConnected(), false);
});

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));
async function waitFor(condition: () => boolean, timeoutMs: number): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  while (!condition()) {
    if (Date.now() > deadline) throw new Error("待ちが時間切れ");
    await sleep(20);
  }
}
test("STUN は文字列、TURN はユーザー名つきの形に直す", () => {
  const result = toNativeIceServers([
    { urls: ["stun:stun.cloudflare.com:3478"] },
    { urls: ["turn:turn.cloudflare.com:3478?transport=udp", "turns:turn.cloudflare.com:5349?transport=tcp"], username: "u", credential: "p" },
    { urls: ["turn:no-credential.example.com:3478"] },
  ]);
  assert.deepEqual(result, [
    "stun:stun.cloudflare.com:3478",
    { hostname: "turn.cloudflare.com", port: 3478, username: "u", password: "p", relayType: "TurnUdp" },
    { hostname: "turn.cloudflare.com", port: 5349, username: "u", password: "p", relayType: "TurnTls" },
  ]);
});

