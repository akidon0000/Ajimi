// 動作確認用のスクリプトが共通で使う、Session Manager の API。
import type { JoinResult, HostInfo, SlotInfo } from "@wis/protocol";

export const sleep = (ms: number) => new Promise((done) => setTimeout(done, ms));

export function adminClient(base: string, token: string) {
  const call = async <T>(path: string, method = "GET"): Promise<T> => {
    const response = await fetch(new URL(path, base), {
      method,
      headers: { authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) throw new Error(`${method} ${path}: HTTP ${response.status} ${await response.text()}`);
    return (await response.json()) as T;
  };
  /** 全部の Mac の端末を並べたもの */
  const slots = async () => (await call<HostInfo[]>("/api/hosts")).flatMap((h) => h.slots);
  return {
    slots,
    terminate: (id: string) => call(`/api/sessions/${id}`, "DELETE"),
    /** 端末を 1 台借りて、セッション ID を返す。待つことになったら失敗にする */
    async join(): Promise<string> {
      const result = await call<JoinResult>("/api/join", "POST");
      if (result.kind !== "session") throw new Error("空いている端末がない");
      return result.session.id;
    },
    async waitForSlots(condition: (slots: SlotInfo[]) => boolean, timeoutMs = 180_000): Promise<number> {
      const start = Date.now();
      while (Date.now() - start < timeoutMs) {
        if (condition(await slots())) return (Date.now() - start) / 1000;
        await sleep(500);
      }
      throw new Error("端末の状態が、時間内に期待どおりにならなかった");
    },
  };
}
