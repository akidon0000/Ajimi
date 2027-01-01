import type { JoinResult } from "@wis/protocol";

/** 頼んだ結果。retry は少し待ってもう一度頼む（ビルド中など）、stop は待っても変わらないのでやめる */
export type StartResult = JoinResult | { kind: "retry" } | { kind: "stop" };

export type WaitOptions = {
  /** 端末を頼む */
  start(): Promise<StartResult>;
  /** 待機列の順番を確かめる。時間切れなら例外 */
  status(ticket: string): Promise<JoinResult>;
  /** 前に受け取った札。あれば、頼み直さずに続きから待つ */
  ticket?: string;
  pollMs: number;
  /** 札が変わった（無くなったら undefined） */
  onTicket?(ticket: string | undefined): void;
  onWaiting(ahead: number): void;
  onSession(sessionId: string): void;
  onError(error: unknown): void;
};

/** 端末を頼み、空いていなければ順番を待って、セッションをもらう（ADR 0014）。戻り値を呼ぶとやめる。 */
export function waitForSession(options: WaitOptions): () => void {
  let cancelled = false;
  let timer: ReturnType<typeof setTimeout> | undefined;

  const later = (next: () => Promise<void>) => {
    timer = setTimeout(() => void next(), options.pollMs);
  };

  const handle = (result: StartResult) => {
    if (result.kind === "session") {
      options.onTicket?.(undefined);
      options.onSession(result.session.id);
    } else if (result.kind === "waiting") {
      options.onTicket?.(result.ticket);
      options.onWaiting(result.ahead);
      later(() => check(result.ticket, () => later(start)));
    } else if (result.kind === "retry") {
      later(start);
    }
  };

  const start = async () => {
    try {
      const result = await options.start();
      if (!cancelled) handle(result);
    } catch (error) {
      if (!cancelled) options.onError(error);
    }
  };

  /** 札が時間切れなら、expired で頼み直す */
  const check = async (ticket: string, expired: () => void) => {
    let result: JoinResult;
    try {
      result = await options.status(ticket);
    } catch {
      if (cancelled) return;
      options.onTicket?.(undefined);
      expired();
      return;
    }
    if (!cancelled) handle(result);
  };

  // 覚えていた札が古いだけなら、待たせずにすぐ頼み直す
  if (options.ticket) void check(options.ticket, () => void start());
  else void start();

  return () => {
    cancelled = true;
    clearTimeout(timer);
  };
}
