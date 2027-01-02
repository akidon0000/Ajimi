import { Fragment } from "react";
import type { UsageResponse } from "@wis/protocol";

const minutes = (seconds: number) => `${Math.ceil(seconds / 60)} 分`;

/** ログインした人ごとの利用時間。今月と先月だけを出す（ADR 0043） */
export function UsageSection({ usage }: { usage: UsageResponse }) {
  if (usage.months.length === 0) return null;
  return (
    <section>
      <h2>利用時間</h2>
      <p className="muted">
        ログインした人が端末につないでいた時間です。{usage.limitSeconds ? `上限は 1 人あたり月 ${minutes(usage.limitSeconds)}です。` : "上限はありません。"}
      </p>
      <table>
        <thead>
          <tr>
            <th>使った人</th>
            <th>時間</th>
            <th>回数</th>
          </tr>
        </thead>
        <tbody>
          {usage.months.slice(0, 2).map(({ month, users }) => (
            <Fragment key={month}>
              <tr>
                <th colSpan={3}>{month}</th>
              </tr>
              {users.map((u) => (
                <tr key={u.user}>
                  <td>{u.user}</td>
                  <td>{minutes(u.seconds)}</td>
                  <td>{u.sessions}</td>
                </tr>
              ))}
            </Fragment>
          ))}
        </tbody>
      </table>
    </section>
  );
}
