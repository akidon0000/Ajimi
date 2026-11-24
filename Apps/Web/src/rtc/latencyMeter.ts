// タップから、次に画面が更新されるまでの時間を測る。JPEG の描画と、WebRTC の映像のフレームの両方から呼ぶ。
// 画面が変わらないタップ（何も起きない所）は、次の更新まで残る。測るときは、押すと画面が変わるところを押す。

type Snapshot = { count: number; lastMs: number | null; medianMs: number | null; fps: number };

const samples: number[] = [];
const frameTimes: number[] = [];
const listeners = new Set<() => void>();
let pendingTapAt: number | null = null;

function notify() {
  for (const listener of listeners) listener();
}

/** タッチを送った時刻を覚える。指を置いた瞬間（touchStart）に呼ぶ。 */
export function markTap(): void {
  if (pendingTapAt === null) pendingTapAt = performance.now();
}

/** 画面が 1 枚更新されたときに呼ぶ。タップの後の最初の更新なら、遅延として記録する。 */
export function markFrame(): void {
  const now = performance.now();
  frameTimes.push(now);
  while (frameTimes.length > 0 && now - frameTimes[0]! > 1000) frameTimes.shift();
  if (pendingTapAt !== null) {
    samples.push(now - pendingTapAt);
    if (samples.length > 50) samples.shift();
    pendingTapAt = null;
  }
  notify();
}

export function snapshot(): Snapshot {
  const sorted = [...samples].sort((a, b) => a - b);
  const median = sorted.length ? sorted[Math.floor(sorted.length / 2)]! : null;
  return { count: samples.length, lastMs: samples.at(-1) ?? null, medianMs: median, fps: frameTimes.length };
}

export function subscribe(listener: () => void): () => void {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

export const latencyMeter = { markTap, markFrame, snapshot, subscribe };
