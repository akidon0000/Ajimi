import type { MachineStatus } from "@wis/protocol";

/** 割り当て先の候補。Mac 1 台 */
export type Candidate = {
  id: string;
  /** つながっていて、割り当て停止になっていない */
  accepting: boolean;
  total: number;
  inUse: number;
  /** 今すぐ貸せる端末の数 */
  free: number;
  machine: MachineStatus;
};

/** これを切った Mac には、新しく割り当てない（使用中の人は続けられる） */
const minMemoryFree = 0.15;
const minBattery = 0.3;

/**
 * 次の人を割り当てる Mac を選ぶ（ADR 0024）。
 * 1. 電源につながった Mac を先に使う。電池の Mac は、ほかが埋まってから
 * 2. 「割り当てたあとの使用中の割合 ＋ CPU の使用率」が小さい Mac。割合で比べるので、性能の違う Mac に、載せる台数に応じて分かれる
 */
export function chooseHost<T extends Candidate>(hosts: T[]): T | undefined {
  const usable = hosts.filter(
    (h) => h.accepting && h.free > 0 && h.machine.memoryFree >= minMemoryFree && (h.machine.battery ?? 1) >= minBattery,
  );
  const load = (h: T) => (h.inUse + 1) / h.total + h.machine.cpu;
  const onBattery = (h: T) => (h.machine.battery === undefined ? 0 : 1);
  return usable.sort((a, b) => onBattery(a) - onBattery(b) || load(a) - load(b) || b.total - a.total || a.id.localeCompare(b.id))[0];
}

/** 載せる台数の目安。コアは 10 個で 4 台、メモリは OS などの 8 GB を除いて 1 台 3 GB（15 章の実測から、余裕を見た値） */
export function recommendedDevices(cores: number, memoryGB: number): number {
  return Math.max(1, Math.min(Math.floor(cores * 0.4), Math.floor((memoryGB - 8) / 3)));
}
