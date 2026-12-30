import type { HostInfo, SlotState } from "@wis/protocol";

const slotLabel: Record<SlotState, string> = {
  AVAILABLE: "空き",
  IN_USE: "使用中",
  PREPARING: "準備中",
  RESETTING: "準備待ち",
  BROKEN: "故障",
};

const percent = (value: number) => `${Math.round(value * 100)}%`;

function hostState(host: HostInfo): string {
  if (!host.connected) return "切断中";
  return host.paused ? "割り当て停止" : "受付中";
}

type Props = {
  hosts: HostInfo[];
  busy: boolean;
  onPause: (id: string, paused: boolean) => void;
  onRevoke: (host: HostInfo) => void;
  onRetry: (id: string, slot: number) => void;
};

/** 端末を載せる Mac の一覧（ADR 0024、0025） */
export function HostList({ hosts, busy, onPause, onRevoke, onRetry }: Props) {
  const slots = hosts.filter((h) => h.connected).flatMap((h) => h.slots);
  const count = (...states: SlotState[]) => slots.filter((s) => states.includes(s.state)).length;
  return (
    <section>
      <h2>Mac と端末</h2>
      <p className="muted">
        使用中 {count("IN_USE")} ／ 空き {count("AVAILABLE")} ／ 準備中 {count("PREPARING", "RESETTING")} ／ 故障 {count("BROKEN")}
      </p>
      {hosts.map((host) => (
        <div key={host.id} className="host">
          <div className="row">
            <strong>{host.name || "（名前なし）"}</strong>
            <span className={`badge ${host.connected && !host.paused ? "CONNECTED" : "DISCONNECTED"}`}>{hostState(host)}</span>
            <button disabled={busy} onClick={() => onPause(host.id, !host.paused)} title="使用中の人は続けられる。新しい人には貸さない">
              {host.paused ? "割り当てを再開" : "割り当てを止める"}
            </button>
            {!host.local && (
              <button className="danger" disabled={busy} onClick={() => onRevoke(host)}>
                登録を取り消す
              </button>
            )}
          </div>
          {host.connected && (
            <p className="muted">
              CPU {percent(host.machine.cpu)} ／ メモリの空き {percent(host.machine.memoryFree)}
              {host.machine.battery !== undefined && ` ／ 電池 ${percent(host.machine.battery)}`}
            </p>
          )}
          {host.connected && (
            <ul className="slots">
              {host.slots.map((slot) => (
                <li key={slot.slot} className={slot.state} title={slot.message}>
                  #{slot.slot + 1} {slotLabel[slot.state]}
                  {slot.state === "BROKEN" && (
                    <button disabled={busy} onClick={() => onRetry(host.id, slot.slot)}>
                      やり直す
                    </button>
                  )}
                </li>
              ))}
            </ul>
          )}
        </div>
      ))}
    </section>
  );
}
