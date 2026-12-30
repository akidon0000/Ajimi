import assert from "node:assert/strict";
import { test } from "node:test";
import { createConverter, encodeFrame, frameBytes, type BrowserMotion } from "./motion.ts";

const g = 9.80665;
const near = (actual: number[], expected: number[], tolerance = 1e-6) =>
  actual.forEach((value, i) => assert.ok(Math.abs(value - expected[i]!) < tolerance, `${actual} は ${expected} に近くない`));
const sample = (over: Partial<BrowserMotion>): BrowserMotion => ({ t: 0, alpha: 0, beta: 0, gamma: 0, acc: null, accG: null, ...over });

test("机に置いた端末の重力は、画面の裏向き（z = -1）", () => {
  near(createConverter()(sample({})).gravity, [0, 0, -1]);
});

test("縦に立てると y = -1、右の辺を下げると x がプラス", () => {
  near(createConverter()(sample({ beta: 90 })).gravity, [0, -1, 0]);
  near(createConverter()(sample({ gamma: 90 })).gravity, [1, 0, 0]);
});

test("iPhone と Android で符号が逆の加速度を、同じ値にそろえる", () => {
  // 机に置いて、右（+x）へ 0.2 g で押したところ。
  const ios = createConverter()(sample({ acc: [0.2 * g, 0, 0], accG: [0.2 * g, 0, -g] }));
  const android = createConverter()(sample({ acc: [-0.2 * g, 0, 0], accG: [-0.2 * g, 0, g] }));
  near(ios.user, [0.2, 0, 0]);
  near(android.user, [0.2, 0, 0]);
});

test("回る速さは、向きの変化から求める（z 軸まわりに 1 秒 90 度）", () => {
  const convert = createConverter();
  convert(sample({ t: 0, alpha: 350 }));
  near(convert(sample({ t: 100, alpha: 359 })).rate, [0, 0, Math.PI / 2], 1e-3);
  // 360 度をまたいでも飛ばない
  near(convert(sample({ t: 200, alpha: 8 })).rate, [0, 0, Math.PI / 2], 1e-3);
});

test("前後に傾けると、x 軸まわりの速さになる", () => {
  const convert = createConverter();
  convert(sample({ t: 0, beta: 10 }));
  near(convert(sample({ t: 100, beta: 19 })).rate, [Math.PI / 2, 0, 0], 1e-3);
});

test("書き出す並びは dylib の struct と同じ大きさで、前後の番号がそろう", () => {
  const bytes = encodeFrame(createConverter()(sample({ beta: 90 })), 7n);
  assert.equal(bytes.length, frameBytes);
  assert.equal(bytes.readUInt32LE(0), 0x4d534957);
  assert.equal(bytes.readBigUInt64LE(8), 7n);
  assert.equal(bytes.readBigUInt64LE(frameBytes - 8), 7n);
  assert.ok(Math.abs(bytes.readDoubleLE(24) - -1) < 1e-9);
});
