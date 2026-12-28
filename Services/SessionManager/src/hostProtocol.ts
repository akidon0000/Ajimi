// 受付と、端末を載せる Mac の間のメッセージ（ADR 0025）。Mac 側から /hosts/connect へ WebSocket でつなぐ。
// JPEG だけはバイナリで、先頭の 16 バイトが貸し出しの ID、残りが JPEG。
import type { AgentEvent, ClientSignal, InputEvent, MachineStatus, RtcIceServer, ServerEvent, SlotInfo } from "@wis/protocol";

/** 形を変えたら上げる。合わない Mac は断る */
export const hostProtocolVersion = 1;
export const hostPath = "/hosts/connect";
export const joinTokenHeader = "x-wis-join-token";

/** Mac → 受付 */
export type HostMessage =
  /** つないだら最初に送る。leases は、まだ続いている貸し出し */
  | { type: "hello"; version: number; name: string; deviceType: string; leases: { lease: string; slot: number }[]; slots: SlotInfo[]; machine: MachineStatus }
  /** ack は、最後に処理した命令（lease、release）の番号。slots は、その命令を反映している */
  | { type: "status"; slots: SlotInfo[]; machine: MachineStatus; ack: number }
  | { type: "event"; lease: string; event: AgentEvent }
  | { type: "lost"; lease: string; message: string }
  | { type: "peerEvent"; lease: string; peer: string; event: ServerEvent }
  | { type: "peerState"; lease: string; peer: string; state: "connected" | "failed" };

/** 受付 → Mac */
export type HostCommand =
  /** つながった。これを受けるまで、ほかのメッセージは送らない */
  | { type: "welcome" }
  | { type: "lease"; seq: number; lease: string; slot: number }
  | { type: "release"; seq: number; lease: string }
  | { type: "start"; lease: string; bundleId?: string }
  | { type: "input"; lease: string; event: InputEvent }
  | { type: "jpeg"; lease: string; enabled: boolean }
  | { type: "peerOpen"; lease: string; peer: string; iceServers: RtcIceServer[] }
  | { type: "peerSignal"; lease: string; peer: string; signal: ClientSignal }
  | { type: "peerClose"; lease: string; peer: string }
  | { type: "retry"; slot: number };

/** 受付が接続を断る理由。この番号で切れたら、Mac はつなぎ直さない */
export const closeCodes = { incompatible: 4001, revoked: 4003 } as const;

const leaseIdBytes = 16;

export function encodeJpeg(lease: string, jpeg: Buffer): Buffer {
  return Buffer.concat([Buffer.from(lease, "latin1"), jpeg]);
}

export function decodeJpeg(data: Buffer): { lease: string; jpeg: Buffer } {
  return { lease: data.subarray(0, leaseIdBytes).toString("latin1"), jpeg: data.subarray(leaseIdBytes) };
}

const isRecord = (value: unknown): value is Record<string, unknown> => typeof value === "object" && value !== null;

/** 台帳に入れる前に、形を確かめる。壊れた値が、あとの割り当ての計算で例外にならないように */
export function isStatus(value: unknown): value is { slots: SlotInfo[]; machine: MachineStatus } {
  if (!isRecord(value) || !Array.isArray(value.slots) || !isRecord(value.machine)) return false;
  const { cores, memoryGB, cpu, memoryFree, battery } = value.machine;
  return (
    [cores, memoryGB, cpu, memoryFree, battery ?? 0].every((n) => typeof n === "number") &&
    value.slots.every((s: unknown, i) => isRecord(s) && s.slot === i && typeof s.state === "string" && typeof s.deviceName === "string")
  );
}

export function isHello(value: unknown): value is Extract<HostMessage, { type: "hello" }> {
  return (
    isRecord(value) &&
    value.type === "hello" &&
    typeof value.version === "number" &&
    typeof value.name === "string" &&
    typeof value.deviceType === "string" &&
    Array.isArray(value.leases) &&
    value.leases.every((l: unknown) => isRecord(l) && typeof l.lease === "string" && typeof l.slot === "number") &&
    isStatus(value)
  );
}
