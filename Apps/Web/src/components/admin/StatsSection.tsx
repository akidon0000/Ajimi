import type { StatsResponse } from "@wis/protocol";

/** 訪問と利用の集計（ADR 0021） */
export function StatsSection({ stats }: { stats: StatsResponse }) {
  return (
    <section>
      <h2>アクセス数</h2>
      <p className="muted">
        訪問 {stats.total.visits} 回（人数 {stats.total.uniqueVisitors}）／ 利用 {stats.total.sessions} 回（人数 {stats.total.uniqueUsers}）。人数は日ごとの重複を除いた合計です。
      </p>
      <table>
        <thead>
          <tr>
            <th>日付</th>
            <th>訪問</th>
            <th>訪問人数</th>
            <th>利用</th>
            <th>利用人数</th>
          </tr>
        </thead>
        <tbody>
          {stats.days.slice(0, 14).map((d) => (
            <tr key={d.date}>
              <td>{d.date}</td>
              <td>{d.visits}</td>
              <td>{d.uniqueVisitors}</td>
              <td>{d.sessions}</td>
              <td>{d.uniqueUsers}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </section>
  );
}
