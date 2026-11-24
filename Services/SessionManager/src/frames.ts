// Agent → Session Manager のバイナリのメッセージ。1 バイト目が種類。
//   0: JPEG       … [0][JPEG]
//   1: H.264      … [1][キーフレームなら 1][撮影時刻 ms の UInt64（ビッグエンディアン）][Annex-B]
// Agent 側の実装は Services/SimulatorAgent/Sources/sim-agent/Server.swift。

export type AgentFrame =
  | { kind: "jpeg"; jpeg: Buffer }
  | { kind: "h264"; data: Buffer; keyframe: boolean; timestampMs: number };

const jpegKind = 0;
const h264Kind = 1;
const h264HeaderBytes = 10;

export function parseAgentFrame(buffer: Buffer): AgentFrame {
  if (buffer.length < 1) throw new Error("空のバイナリ");
  const kind = buffer[0];
  if (kind === jpegKind) return { kind: "jpeg", jpeg: buffer.subarray(1) };
  if (kind === h264Kind) {
    if (buffer.length <= h264HeaderBytes) throw new Error("H.264 のヘッダーが短い");
    return {
      kind: "h264",
      keyframe: buffer[1] === 1,
      timestampMs: Number(buffer.readBigUInt64BE(2)),
      data: buffer.subarray(h264HeaderBytes),
    };
  }
  throw new Error(`知らないバイナリの種類: ${kind}`);
}

export function encodeJpegFrame(jpeg: Buffer): Buffer {
  return Buffer.concat([Buffer.from([jpegKind]), jpeg]);
}

export function encodeH264Frame(frame: { data: Buffer; keyframe: boolean; timestampMs: number }): Buffer {
  const header = Buffer.alloc(h264HeaderBytes);
  header[0] = h264Kind;
  header[1] = frame.keyframe ? 1 : 0;
  header.writeBigUInt64BE(BigInt(frame.timestampMs), 2);
  return Buffer.concat([header, frame.data]);
}
