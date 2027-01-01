function escapeHtml(text: string): string {
  return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;");
}

/** GitHub App を作ったあとに見せるページ */
export function manifestSuccessHtml(appName: string, installUrl: string): string {
  const safeName = escapeHtml(appName);
  const safeInstall = escapeHtml(installUrl);
  return `<!doctype html>
<html lang="ja">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>GitHub App を作成しました</title>
  <style>
    body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #0f1115; color: #f3f4f6; display: grid; place-items: center; min-height: 100vh; margin: 0; padding: 24px; }
    main { max-width: 520px; background: #181b22; border: 1px solid #2a2f3a; border-radius: 14px; padding: 28px; }
    h1 { font-size: 20px; margin: 0 0 12px; }
    p { color: #9ca3af; line-height: 1.6; margin: 0 0 20px; }
    .actions { display: flex; flex-wrap: wrap; gap: 12px; }
    a.btn { display: inline-block; padding: 10px 16px; border-radius: 8px; text-decoration: none; font-weight: 600; font-size: 14px; }
    a.primary { background: #2563eb; color: #fff; }
    a.secondary { background: #262b36; color: #e5e7eb; }
  </style>
</head>
<body>
  <main>
    <h1>GitHub App「${safeName}」を作成しました</h1>
    <p>秘密鍵と Webhook Secret をこの Mac に保存しました。続けて、PR プレビューを有効にしたいリポジトリへこの App をインストールしてください。</p>
    <div class="actions">
      <a class="btn primary" href="${safeInstall}" target="_blank" rel="noreferrer">1. リポジトリにインストールする</a>
      <a class="btn secondary" href="/">2. 管理画面へ戻る</a>
    </div>
  </main>
</body>
</html>`;
}
