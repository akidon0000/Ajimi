import { execFile } from "node:child_process";
import { cpus, totalmem } from "node:os";
import { promisify } from "node:util";
import type { MachineStatus } from "@wis/protocol";

const run = promisify(execFile);
type CpuTimes = { times: { user: number; nice: number; sys: number; irq: number; idle: number } };

/** `pmset -g batt` の出力から、電池で動いているときの残り（0〜1）を読む */
export function parseBattery(output: string): number | undefined {
  if (!output.includes("'Battery Power'")) return undefined;
  const percent = output.match(/(\d+)%/)?.[1];
  return percent === undefined ? undefined : Number(percent) / 100;
}

/** `memory_pressure -Q` の出力から、メモリの空き（0〜1）を読む */
export function parseMemoryFree(output: string): number | undefined {
  const percent = output.match(/free percentage: (\d+)%/)?.[1];
  return percent === undefined ? undefined : Number(percent) / 100;
}

/** 2 回の読み取りの間の CPU の使用率（0〜1） */
export function cpuUsage(before: CpuTimes[], after: CpuTimes[]): number {
  const sum = (list: CpuTimes[], pick: (t: CpuTimes["times"]) => number) => list.reduce((total, c) => total + pick(c.times), 0);
  const all = (t: CpuTimes["times"]) => t.user + t.nice + t.sys + t.irq + t.idle;
  const total = sum(after, all) - sum(before, all);
  return total > 0 ? 1 - (sum(after, (t) => t.idle) - sum(before, (t) => t.idle)) / total : 0;
}

let previous = cpus();

/** この Mac の状態。CPU は、前に呼んだときからの平均 */
export async function readMachine(): Promise<MachineStatus> {
  const output = (command: string, args: string[]) => run(command, args, { timeout: 3_000 }).then((r) => r.stdout, () => "");
  const [memory, battery] = await Promise.all([output("/usr/bin/memory_pressure", ["-Q"]), output("/usr/bin/pmset", ["-g", "batt"])]);
  const current = cpus();
  const cpu = cpuUsage(previous, current);
  previous = current;
  return {
    cores: current.length,
    memoryGB: Math.round(totalmem() / 1024 ** 3),
    cpu,
    // 読めないときは、割り当てを止めない
    memoryFree: parseMemoryFree(memory) ?? 1,
    battery: parseBattery(battery),
  };
}
