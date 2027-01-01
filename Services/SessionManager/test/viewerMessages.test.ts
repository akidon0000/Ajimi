import assert from "node:assert/strict";
import { test } from "node:test";
import { parseViewerMessage } from "../src/sessions/viewerMessages.ts";

const kind = (message: unknown) => parseViewerMessage(JSON.stringify(message))?.kind;

test("ブラウザからは、決めた種類の操作と、型の合う WebRTC の取り決めだけを通す", () => {
  assert.equal(kind({ type: "touch", action: "tap", x: 0.5, y: 0.5 }), "input");
  assert.equal(kind({ type: "rtcStart" }), "signal");
  assert.equal(kind({ type: "answer", sdp: "v=0" }), "signal");
  assert.equal(kind({ type: "candidate", candidate: "", mid: "0" }), "signal");

  assert.equal(kind({ type: "prepare" }), undefined); // 端末を消す命令
  assert.equal(kind({ type: "answer", sdp: 1 }), undefined);
  assert.equal(kind({ type: "candidate", candidate: "x" }), undefined);
  for (const broken of [null, 1, "touch", [], {}, { type: 1 }]) assert.equal(kind(broken), undefined);
  assert.equal(parseViewerMessage("{"), undefined);
});
