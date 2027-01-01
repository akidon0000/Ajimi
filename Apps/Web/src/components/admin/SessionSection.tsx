import type { SessionInfo } from "@wis/protocol";
import { CopyBox } from "./CopyBox";

export const stateLabel: Record<string, string> = {
  CREATED: "作成済み",
  STARTING: "起動中",
  READY: "接続待ち",
  CONNECTED: "接続中",
  DISCONNECTED: "切断中",
  TERMINATED: "終了",
  FAILED: "失敗",
};

/** 使っている途中のセッション 1 つ */
export function SessionSection({ session, busy, onEnd }: { session: SessionInfo; busy: boolean; onEnd: () => void }) {
  return (
    <section>
      <h2>
        セッション <span className={`badge ${session.state}`}>{stateLabel[session.state] ?? session.state}</span>
      </h2>
      {session.user && <p className="muted">使っている人: {session.user}</p>}
      {session.device && <p className="muted">端末: {session.device}</p>}
      {session.message && <p className="muted">{session.message}</p>}
      <CopyBox text={session.url} />
      <div className="row">
        <a className="button" href={session.url} target="_blank" rel="noreferrer">
          自分で開く
        </a>
        <a className="button" href={`${session.url}?watch=1`} target="_blank" rel="noreferrer" title="入力は送らない。操作している人に影響しない">
          見るだけ
        </a>
        <button className="danger" disabled={busy} onClick={onEnd}>
          終了する
        </button>
      </div>
    </section>
  );
}
