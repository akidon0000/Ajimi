import { useState } from "react";
import type { CreateSessionRequest } from "@wis/protocol";

/** セッションを作る欄 */
export function NewSessionSection({ busy, onCreate }: { busy: boolean; onCreate: (request: CreateSessionRequest) => void }) {
  const [bundleId, setBundleId] = useState("");
  const [appPath, setAppPath] = useState("");
  return (
    <section>
      <h2>新しいセッション</h2>
      <label>
        バンドル ID（任意）
        <input value={bundleId} onChange={(e) => setBundleId(e.target.value)} placeholder="com.example.app" />
      </label>
      <label>
        .app のパス（任意。Simulator 向けビルド）
        <input value={appPath} onChange={(e) => setAppPath(e.target.value)} placeholder="/path/to/MyApp.app" />
      </label>
      <button className="primary" disabled={busy} onClick={() => onCreate({ appPath: appPath || undefined, bundleId: bundleId || undefined })}>
        セッションを作る
      </button>
    </section>
  );
}
