import assert from "node:assert/strict";
import { test } from "node:test";
import { cpuUsage, parseBattery, parseMemoryFree, readMachine } from "../src/hosts/machine.ts";

test("電池で動いているときだけ、残りを返す", () => {
  assert.equal(parseBattery("Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t57%; discharging; 3:10 remaining present: true"), 0.57);
  assert.equal(parseBattery("Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t57%; charging; 1:10 remaining present: true"), undefined);
  assert.equal(parseBattery("Now drawing from 'AC Power'\n"), undefined);
});

test("memory_pressure の空きの割合を読む", () => {
  assert.equal(parseMemoryFree("The system has 34359738368\nSystem-wide memory free percentage: 78%\n"), 0.78);
  assert.equal(parseMemoryFree("こわれた出力"), undefined);
});

test("CPU の使用率は、前回からの差で出す", () => {
  const cpu = (busy: number, idle: number) => ({ times: { user: busy, nice: 0, sys: 0, irq: 0, idle } });
  assert.equal(cpuUsage([cpu(100, 100), cpu(0, 0)], [cpu(150, 150), cpu(100, 0)]), 0.75);
  assert.equal(cpuUsage([cpu(1, 1)], [cpu(1, 1)]), 0);
});

test("この Mac の状態を読める", async () => {
  const machine = await readMachine();
  assert.ok(machine.cores > 0 && machine.memoryGB > 0);
  assert.ok(machine.cpu >= 0 && machine.cpu <= 1);
  assert.ok(machine.memoryFree > 0 && machine.memoryFree <= 1);
});
