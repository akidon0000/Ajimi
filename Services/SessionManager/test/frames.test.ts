import assert from "node:assert/strict";
import { test } from "node:test";
import { encodeH264Frame, encodeJpegFrame, parseAgentFrame } from "../src/hosts/frames.ts";

test("JPEG は、先頭の 1 バイトを外して返す", () => {
  const frame = parseAgentFrame(encodeJpegFrame(Buffer.from([0xff, 0xd8, 0x01])));
  assert.equal(frame.kind, "jpeg");
  assert.deepEqual(frame.kind === "jpeg" ? [...frame.jpeg] : [], [0xff, 0xd8, 0x01]);
});

test("H.264 は、キーフレームの印と時刻と Annex-B を取り出す", () => {
  const data = Buffer.from([0, 0, 0, 1, 0x67, 0x42]);
  const frame = parseAgentFrame(encodeH264Frame({ data, keyframe: true, timestampMs: 1_730_000_000_123 }));
  assert.equal(frame.kind, "h264");
  if (frame.kind !== "h264") return;
  assert.equal(frame.keyframe, true);
  assert.equal(frame.timestampMs, 1_730_000_000_123);
  assert.deepEqual([...frame.data], [...data]);
});

test("キーフレームでない H.264 は keyframe が false", () => {
  const frame = parseAgentFrame(encodeH264Frame({ data: Buffer.from([1]), keyframe: false, timestampMs: 5 }));
  assert.equal(frame.kind === "h264" && frame.keyframe, false);
});

test("短すぎる、知らない種類のバイナリは例外にする", () => {
  assert.throws(() => parseAgentFrame(Buffer.alloc(0)));
  assert.throws(() => parseAgentFrame(Buffer.from([1, 1, 0])));
  assert.throws(() => parseAgentFrame(Buffer.from([9, 1, 2])));
});
