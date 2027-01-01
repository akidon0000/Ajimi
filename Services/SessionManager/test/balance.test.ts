import assert from "node:assert/strict";
import { test } from "node:test";
import { chooseHost, recommendedDevices, type Candidate } from "../src/hosts/balance.ts";

const mac = (id: string, over: Partial<Candidate> = {}, machine: Partial<Candidate["machine"]> = {}): Candidate => ({
  id,
  accepting: true,
  total: 4,
  inUse: 0,
  free: 4,
  ...over,
  machine: { cores: 10, memoryGB: 32, cpu: 0.1, memoryFree: 0.8, battery: undefined, ...machine },
});

test("使用中の割合が低い Mac から選ぶ（台数の多い Mac に、多く割り当てる）", () => {
  assert.equal(chooseHost([mac("mini", { inUse: 2, free: 2 }), mac("book", { total: 2, inUse: 1, free: 1 })])?.id, "mini");
  assert.equal(chooseHost([mac("mini", { inUse: 3, free: 1 }), mac("book", { total: 2, inUse: 0, free: 2 })])?.id, "book");
});

test("4 台の Mac mini と 2 台の MacBook に 6 人来ると、4 人と 2 人に分かれる", () => {
  const hosts = [mac("mini"), mac("book", { total: 2, free: 2 })];
  for (let i = 0; i < 6; i++) {
    const chosen = chooseHost(hosts)!;
    chosen.inUse++;
    chosen.free--;
    if (i === 2) assert.deepEqual(hosts.map((h) => h.inUse), [2, 1], "途中でも偏らない");
  }
  assert.deepEqual(hosts.map((h) => h.inUse), [4, 2]);
  assert.equal(chooseHost(hosts), undefined);
});

test("使用中の割合が同じなら、CPU が空いている Mac を選ぶ", () => {
  assert.equal(chooseHost([mac("a", {}, { cpu: 0.9 }), mac("b", {}, { cpu: 0.2 })])?.id, "b");
});

test("空きが無い Mac と、受け付けていない Mac は選ばない", () => {
  assert.equal(chooseHost([mac("a", { free: 0 }), mac("b", { accepting: false })]), undefined);
});

test("メモリの空きが 15% を切った Mac は選ばない", () => {
  assert.equal(chooseHost([mac("a", {}, { memoryFree: 0.14 })]), undefined);
});

test("電池で動いている Mac は、電源につながった Mac が埋まってから使う", () => {
  const book = mac("book", {}, { battery: 0.9, cpu: 0 });
  assert.equal(chooseHost([book, mac("mini", { inUse: 3, free: 1 }, { cpu: 0.9 })])?.id, "mini");
  assert.equal(chooseHost([book, mac("mini", { inUse: 4, free: 0 })])?.id, "book");
});

test("電池の残りが 30% を切った Mac は選ばない", () => {
  assert.equal(chooseHost([mac("book", {}, { battery: 0.29 })]), undefined);
});

test("載せる台数の目安は、コアとメモリの少ない方で決め、1 台は載せる", () => {
  assert.equal(recommendedDevices(10, 32), 4);
  assert.equal(recommendedDevices(10, 16), 2);
  assert.equal(recommendedDevices(16, 128), 6);
  assert.equal(recommendedDevices(8, 8), 1);
});
