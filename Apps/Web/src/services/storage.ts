/** ブラウザに覚えておくもの。覚えられない設定のブラウザでも、画面は使えるようにする（再読み込みで順番などが変わるだけ）。 */
const keys = {
  /** 前に使っていたセッション。再読み込みで同じ端末に戻るため */
  session: "wis-session",
  /** 待機列の札 */
  ticket: "wis-ticket",
  adminToken: "wis-admin-token",
} as const;

export type StorageName = keyof typeof keys;

export function recall(name: StorageName): string | undefined {
  try {
    return localStorage.getItem(keys[name]) ?? undefined;
  } catch {
    return undefined;
  }
}

export function remember(name: StorageName, value: string | undefined): void {
  try {
    if (value === undefined) localStorage.removeItem(keys[name]);
    else localStorage.setItem(keys[name], value);
  } catch {
    // 覚えられなくても使える
  }
}
