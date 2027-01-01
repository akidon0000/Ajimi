import { useCallback, useEffect, useState } from "react";
import type { GitHubAppStatus } from "@wis/protocol";
import { api } from "../../services/api";
import { CopyBox } from "./CopyBox";

type Props = {
  token: string;
  busy: boolean;
  /** 操作する。失敗したら理由を画面に出す */
  act: (action: () => Promise<unknown>) => Promise<void>;
};

/** GitHub App の作成と状態（ADR 0029） */
export function GitHubAppSection({ token, busy, act }: Props) {
  const [status, setStatus] = useState<GitHubAppStatus>();
  const [org, setOrg] = useState("");
  /** GitHub のページへ移る途中。もう一度押されないようにする */
  const [leaving, setLeaving] = useState(false);

  const refresh = useCallback(
    async (force = false) => {
      try {
        setStatus(await api.githubApp(token, force));
      } catch {
        // 取れなければ、この欄を出さない
      }
    },
    [token],
  );

  useEffect(() => void refresh(), [refresh]);

  /** GitHub の作成ページへ、設定を POST で渡して移る */
  async function create() {
    const { actionUrl, manifest } = await api.createGitHubManifest(token, { org: org.trim() || undefined });
    const form = document.createElement("form");
    form.method = "POST";
    form.action = actionUrl;
    const input = document.createElement("input");
    input.type = "hidden";
    input.name = "manifest";
    input.value = manifest;
    form.appendChild(input);
    document.body.appendChild(form);
    setLeaving(true);
    form.submit();
  }

  function disconnect() {
    if (!window.confirm("この Mac に保存した GitHub App の秘密鍵と設定を削除します。よろしいですか？")) return;
    void act(async () => {
      await api.clearGitHubApp(token);
      await refresh(true);
    });
  }

  if (!status) return null;
  return (
    <section>
      <h2>GitHub App（PR プレビュー連携）</h2>
      {status.configured ? (
        <>
          <p className="muted">
            <strong>{status.name ?? status.slug ?? `App #${status.appId}`}</strong>（ID: {status.appId} /{" "}
            {status.source === "env" ? "環境変数で設定" : "ファイルに保存"}）
          </p>
          {status.repo && (
            <p className="muted">
              対象リポジトリ <code>{status.repo}</code>:{" "}
              {status.installed ? "インストール済み（Webhook・Check Run・Bot コメント有効）" : "未インストール — 下のボタンから対象リポジトリを許可してください"}
            </p>
          )}
          {status.error && <p className="error">{status.error}</p>}
          <CopyBox text={status.webhookUrl} label="Webhook" />
          <div className="row">
            {status.installUrl && (
              <a className="button" href={status.installUrl} target="_blank" rel="noreferrer">
                リポジトリにインストール / 設定
              </a>
            )}
            <button disabled={busy || leaving} onClick={() => void refresh(true)}>
              状態を再確認
            </button>
            {status.source === "file" && (
              <button className="danger" disabled={busy || leaving} onClick={disconnect}>
                連携を解除
              </button>
            )}
          </div>
        </>
      ) : (
        <>
          <p className="muted">
            PR の自動検知（Webhook）・Check Run・Bot 名義コメントを使うための自前 GitHub App を数クリックで作成します（公開 URL で動かしてから作成してください）。
          </p>
          <label>
            Organization 名（任意。個人アカウントに作る場合は空欄）
            <input value={org} onChange={(e) => setOrg(e.target.value)} placeholder="my-org" />
          </label>
          <button className="primary" disabled={busy || leaving} onClick={() => void act(create)}>
            GitHub App を自動作成する
          </button>
        </>
      )}
    </section>
  );
}
