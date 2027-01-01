import { remember } from "../../services/storage";

/** 管理トークンの入力。起動したときの「管理画面」の URL から開けば、ここは出ない */
export function TokenForm({ onSubmit }: { onSubmit: (token: string) => void }) {
  return (
    <main className="panel">
      <h1>Hidouzo</h1>
      <p className="muted">管理トークンを入力してください。起動したときに端末へ出る「管理画面」の URL を開けば自動で入ります。</p>
      <form
        onSubmit={(e) => {
          e.preventDefault();
          const value = new FormData(e.currentTarget).get("token");
          if (typeof value === "string" && value) {
            remember("adminToken", value);
            onSubmit(value);
          }
        }}
      >
        <input name="token" type="password" placeholder="管理トークン" autoFocus />
        <button type="submit">開く</button>
      </form>
    </main>
  );
}
