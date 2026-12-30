import type { HostInfo } from "@wis/protocol";
import { chooseHost } from "./balance.ts";
import type { DeviceHost, Lease } from "./lease.ts";

/** 端末を載せる Mac の一覧。空きと負荷を見て、貸す Mac を選ぶ（ADR 0024） */
export class Fleet {
  private readonly hosts = new Map<string, DeviceHost>();
  /** どこかの Mac の状態が変わったときに呼ぶ */
  onChange: () => void = () => {};

  add(host: DeviceHost): void {
    this.hosts.set(host.id, host);
    host.onChange = () => this.onChange();
    this.onChange();
  }

  get(id: string): DeviceHost | undefined {
    return this.hosts.get(id);
  }

  remove(id: string): void {
    this.hosts.get(id)?.shutdown();
    this.hosts.delete(id);
    this.onChange();
  }

  list(): HostInfo[] {
    return [...this.hosts.values()].map((host) => host.info());
  }

  /** 貸せる端末があるか。空きがあっても、メモリや電池が足りない Mac しかなければ false */
  hasFree(localOnly = false): boolean {
    return this.choose(localOnly) !== undefined;
  }

  acquire(localOnly = false): Lease | undefined {
    const id = this.choose(localOnly);
    return id === undefined ? undefined : this.hosts.get(id)!.acquire();
  }

  shutdown(): void {
    for (const host of this.hosts.values()) host.shutdown();
  }

  private choose(localOnly: boolean): string | undefined {
    const candidates = this.list()
      .filter((h) => h.local || !localOnly)
      .map((h) => ({
        id: h.id,
        accepting: h.connected && !h.paused,
        total: h.slots.filter((s) => s.state !== "BROKEN").length,
        inUse: h.slots.filter((s) => s.state === "IN_USE").length,
        free: h.slots.filter((s) => s.state === "AVAILABLE").length,
        machine: h.machine,
      }));
    return chooseHost(candidates)?.id;
  }
}
