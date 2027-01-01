const retryMs = 100;

/** 遅い相手には途中の画面を捨てて遅延をためず、最後の 1 枚は必ず届ける */
export class LatestFrameSender {
  private readonly buffered: () => number;
  private readonly send: (frame: Buffer) => void;
  private readonly maxBuffered: number;
  private pending?: Buffer;
  private timer?: NodeJS.Timeout;

  constructor(options: { buffered: () => number; send: (frame: Buffer) => void; maxBuffered?: number }) {
    this.buffered = options.buffered;
    this.send = options.send;
    this.maxBuffered = options.maxBuffered ?? 1_000_000;
  }

  push(frame: Buffer): void {
    this.pending = frame;
    if (!this.timer) this.flush();
  }

  /** 残っている画面を捨てる（映像に切り替わった、相手がいなくなった） */
  cancel(): void {
    clearTimeout(this.timer);
    this.timer = undefined;
    this.pending = undefined;
  }

  private flush(): void {
    this.timer = undefined;
    if (!this.pending) return;
    if (this.buffered() < this.maxBuffered) {
      const frame = this.pending;
      this.pending = undefined;
      this.send(frame);
    } else {
      this.timer = setTimeout(() => this.flush(), retryMs);
    }
  }
}
