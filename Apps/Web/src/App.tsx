import { AdminPage } from "./pages/AdminPage";
import { SessionPage } from "./pages/SessionPage";

/** /s/<id> が参加者の画面、それ以外が主催者の画面。 */
export function App() {
  const match = window.location.pathname.match(/^\/s\/([\w-]+)/);
  return match ? <SessionPage sessionId={match[1]!} /> : <AdminPage />;
}
