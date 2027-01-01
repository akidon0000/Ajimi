import { randomBytes } from "node:crypto";
import type { AgentEvent, SlotInfo, SlotState } from "@wis/protocol";
import { messageOf } from "../shared/errors.ts";
import type { AgentClient } from "./agent.ts";

type Slot = {
  slot: number;
  state: SlotState;
  since: Date;
  agent: AgentClient;
  message?: string;
  /** 最後に準備したときのアプリ */
  appPath?: string;
  /** 続けて失敗した回数。成功したら 0 に戻す */
  failures: number;
  /** 進めている準備。番号が違う返事は、時間切れになった古い準備のものなので無視する */
  attempt?: { requestId: string; timer: NodeJS.Timeout };
};

export type SlotPoolOptions = {
  size: number;
  createAgent: (slot: number) => AgentClient;
  deviceName: (slot: number) => string;
  deviceType?: string;
  /** 準備のときに入れるアプリ。変わったら appChanged を呼ぶ */
  appPath?: () => string | undefined;
  /** 端末の状態が変わるたびに呼ぶ */
  onChange: () => void;
  /** 同時に準備する台数。準備中の端末は CPU を何コアも使うので、既定は 1 */
  maxPreparing?: number;
  maxFailures?: number;
  prepareTimeoutMs?: number;
};

/**
 * 1 台の Mac の端末の状態を持つ（ADR 0023）。返却された端末は必ず消去し、準備の済んだ端末だけを貸す。
 * セッションやブラウザのことは知らない。
 */
export class SlotPool {
  private readonly slots: Slot[];
  private readonly options: SlotPoolOptions;
  private readonly maxPreparing: number;
  private readonly maxFailures: number;
  private readonly prepareTimeoutMs: number;
  private stopped = false;

  constructor(options: SlotPoolOptions) {
    this.options = options;
    this.maxPreparing = options.maxPreparing ?? 1;
    this.maxFailures = options.maxFailures ?? 3;
    this.prepareTimeoutMs = options.prepareTimeoutMs ?? 300_000;
    this.slots = Array.from({ length: options.size }, (_, slot) => ({
      slot,
      state: "RESETTING" as const,
      since: new Date(),
      agent: options.createAgent(slot),
      failures: 0,
    }));
  }

  /** 全部の端末を準備に回す。前回の終わり方が分からないので、起動のときも消去から始める */
  start(): void {
    for (const slot of this.slots) this.watch(slot);
    this.schedule();
  }

  /** 準備の済んだ端末を 1 台貸す。番号を指定すると、その端末が空いているときだけ貸す。借りた側は agent.handlers を置き換えて使い、release で返す */
  acquire(index?: number): { slot: number; agent: AgentClient; appPath?: string } | undefined {
    if (this.stopped) return undefined;
    const free = this.slots.filter((s) => s.state === "AVAILABLE" && (index === undefined || s.slot === index));
    const slot = free.find((s) => !this.isStale(s)) ?? free[0];
    if (!slot) return undefined;
    this.setState(slot, "IN_USE");
    return { slot: slot.slot, agent: slot.agent, appPath: slot.appPath };
  }

  /** 入れるアプリが変わった。空いている端末から 1 台ずつ準備し直す。使用中の端末は、返却されたときに新しくなる */
  appChanged(): void {
    if (this.stopped) return;
    // 前のアプリのせいで故障したのかもしれないので、やり直す
    for (const slot of this.slots.filter((s) => s.state === "BROKEN" && this.isStale(s))) this.retry(slot.slot);
    this.schedule();
  }

  /** 返す。消去と準備が終わるまで、次の人には貸さない */
  release(index: number): void {
    const slot = this.slots.find((s) => s.slot === index);
    if (slot?.state !== "IN_USE" || this.stopped) return;
    this.watch(slot);
    // 準備の順番を待つ間も、映像と入力は止めておく
    slot.agent.send({ type: "stop" });
    this.requeue(slot);
  }

  /** 故障した端末を、もう一度準備に回す */
  retry(index: number): boolean {
    const slot = this.slots.find((s) => s.slot === index);
    if (slot?.state !== "BROKEN" || this.stopped) return false;
    slot.failures = 0;
    this.requeue(slot);
    return true;
  }

  list(): SlotInfo[] {
    return this.slots.map((s) => ({
      slot: s.slot,
      state: s.state,
      deviceName: this.options.deviceName(s.slot),
      since: s.since.toISOString(),
      message: s.message,
    }));
  }

  shutdown(): void {
    this.stopped = true;
    for (const slot of this.slots) {
      this.endAttempt(slot);
      slot.agent.handlers = { onEvent() {}, onFrame() {}, onClose() {} };
      slot.agent.close();
    }
  }

  private watch(slot: Slot): void {
    slot.agent.handlers = {
      onEvent: (event) => this.onEvent(slot, event),
      onFrame: () => {},
      onClose: () => {
        if (slot.attempt) this.fail(slot, "Simulator Agent との接続が切れた");
        else if (slot.state === "AVAILABLE") this.requeue(slot);
      },
    };
  }

  private onEvent(slot: Slot, event: AgentEvent): void {
    if ((event.type !== "prepared" && event.type !== "prepareFailed") || event.requestId !== slot.attempt?.requestId) return;
    if (event.type === "prepareFailed") return this.fail(slot, event.message);
    this.endAttempt(slot);
    slot.failures = 0;
    this.setState(slot, "AVAILABLE");
    this.schedule();
  }

  private requeue(slot: Slot, message?: string): void {
    this.setState(slot, "RESETTING", message);
    this.schedule();
  }

  private isStale(slot: Slot): boolean {
    return slot.appPath !== this.options.appPath?.();
  }

  /** 順番を待っている端末を、同時に maxPreparing 台まで準備する。返却の古いものから。手が空いたら、アプリの古い空き端末を準備し直す */
  private schedule(): void {
    if (this.stopped) return;
    const waiting = this.slots.filter((s) => s.state === "RESETTING").sort((a, b) => a.since.getTime() - b.since.getTime());
    const room = this.maxPreparing - this.slots.filter((s) => s.state === "PREPARING").length;
    // 今のアプリで故障した端末があるなら、残りの空き端末まで壊さない
    const failed = this.slots.some((s) => s.state === "BROKEN" && !this.isStale(s));
    const stale = failed ? [] : this.slots.filter((s) => s.state === "AVAILABLE" && this.isStale(s));
    for (const slot of [...waiting, ...stale].slice(0, Math.max(0, room))) void this.prepare(slot);
  }

  private async prepare(slot: Slot): Promise<void> {
    const requestId = randomBytes(8).toString("hex");
    const timer = setTimeout(() => {
      // 返事をしない Agent は信用できないので閉じ、次の準備で起動し直す。
      // 先に失敗を記録する（閉じたときの onClose で二重に数えないため）
      this.endAttempt(slot);
      slot.agent.close();
      this.fail(slot, "端末の準備が時間内に終わらなかった");
    }, this.prepareTimeoutMs);
    slot.attempt = { requestId, timer };
    slot.appPath = this.options.appPath?.();
    this.setState(slot, "PREPARING", slot.message);
    try {
      await slot.agent.connect();
    } catch (error) {
      if (slot.attempt?.requestId === requestId) this.fail(slot, messageOf(error));
      return;
    }
    if (slot.attempt?.requestId !== requestId) return;
    const { deviceName, deviceType } = this.options;
    slot.agent.send({ type: "prepare", requestId, deviceName: deviceName(slot.slot), deviceType, appPath: slot.appPath });
  }

  private fail(slot: Slot, message: string): void {
    this.endAttempt(slot);
    slot.failures++;
    console.warn(`[slot ${slot.slot + 1}] 準備に失敗した（${slot.failures} 回目）: ${message}`);
    if (slot.failures < this.maxFailures) return this.requeue(slot, message);
    this.setState(slot, "BROKEN", message);
    this.schedule();
  }

  private endAttempt(slot: Slot): void {
    clearTimeout(slot.attempt?.timer);
    slot.attempt = undefined;
  }

  private setState(slot: Slot, state: SlotState, message?: string): void {
    if (slot.state !== state) slot.since = new Date();
    slot.state = state;
    slot.message = message;
    console.log(`[slot ${slot.slot + 1}] ${state}${message ? ` — ${message}` : ""}`);
    this.options.onChange();
  }
}
