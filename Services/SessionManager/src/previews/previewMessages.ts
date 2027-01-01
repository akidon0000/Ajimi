// PR のコメント、Check Run、画面に出すプレビューの文言（ADR 0028、0029、0039）。
import type { PrPreviewInfo } from "@wis/protocol";
import type { CheckRunInput } from "../github/pullRequests.ts";
import type { Preview } from "./previews.ts";

const short = (sha: string) => sha.slice(0, 7);

export function toInfo(preview: Preview): PrPreviewInfo {
  const { number, title, branch, sha, updatedAt, state, builtSha, expiresAt, buildUrl, error } = preview;
  return { number, title, branch, sha: short(sha), updatedAt, state, builtSha: builtSha && short(builtSha), expiresAt, buildUrl, error };
}

// このリポジトリは非公開なので、絵は読める人にだけ出る。出ない人には alt の文字が出る。
const imageDirectory = "https://github.com/akidon0000/ajimi/blob/main/Docs/images/preview-buttons";

/** コメントでは見た目を指定できないので、絵で出す。GitHub の明るい画面と暗い画面で切り替える */
function picture(image: string, label: string, height: number): string {
  const source = (theme: string) => `${imageDirectory}/${image}-${theme}.png?raw=true`;
  return `<picture><source media="(prefers-color-scheme: dark)" srcset="${source("dark")}"><img src="${source("light")}" alt="${label}" height="${height}"${height < 48 ? ' align="absmiddle"' : ""}></picture>`;
}

const button = (image: string, label: string, url: string) => `<a href="${url}">${picture(image, label, 48)}</a>`;

/** 件名は書式として読まれないようにし、リンクの中に入れる。リンクの中なら、@名前 や #番号 があっても通知や参照にならない */
function commitLink(repository: string, sha: string, subject = ""): string {
  const text = subject.replace(/[!-/:-@[-`{-~]/g, "\\$&");
  return `[${`\`${short(sha)}\` ${text}`.trim()}](https://github.com/${repository}/commit/${sha})`;
}

/** PR が閉じたときのコメント。一度もビルドできていなければ、コミット番号は出さない */
export function closedCommentFor(preview: Preview, repository: string): string {
  const tag = picture("closed", "ごちそうさまでした", 48);
  return preview.builtSha ? `${tag}\n\n最後にビルドしたコミット: ${commitLink(repository, preview.builtSha, preview.builtSubject)}` : tag;
}

/** 「2027年1月15日（金）16:58 JST」。サーバーや見る人の場所によらず、日本時間で書く */
export function japanTime(iso: string): string {
  const parts = new Intl.DateTimeFormat("ja-JP", {
    timeZone: "Asia/Tokyo", year: "numeric", month: "numeric", day: "numeric", weekday: "short", hour: "2-digit", minute: "2-digit", hourCycle: "h23",
  }).formatToParts(new Date(iso));
  const part = (type: Intl.DateTimeFormatPartTypes) => parts.find((item) => item.type === type)!.value;
  return `${part("year")}年${part("month")}月${part("day")}日（${part("weekday")}）${part("hour")}:${part("minute")} JST`;
}

/** 押すと GitHub Actions の画面が開く。コメントからは、直接ビルドを始められない */
function rebuild(preview: Preview): string {
  if (preview.state === "building") return picture("rebuilding", "ビルド中…", 28);
  return preview.buildUrl ? `<a href="${preview.buildUrl}">${picture("rebuild", "ビルドし直す", 28)}</a>` : "";
}

/** 試せるもの、または期限が切れたものがあるとき、ビルドできなかったときのコメント。それまでは書かない */
export function commentFor(preview: Preview, link: string, repository: string): string | undefined {
  const line = (...items: string[]) => items.filter(Boolean).join(" &nbsp;");
  if (preview.state === "failed") {
    const log = preview.buildUrl ? `（[GitHub Actions のログ](${preview.buildUrl})）` : "";
    return [
      picture("failed", "ビルドできませんでした", 48),
      `失敗したコミット: ${commitLink(repository, preview.sha, preview.failedSubject)}`,
      line(`${preview.error}${log}`, rebuild(preview)),
    ].join("\n\n");
  }
  // push の直後（waiting）と、上限で消したもの（asleep）は、前のコメントを残す
  if (!preview.builtSha || !preview.expiresAt || !["ready", "building", "expired"].includes(preview.state)) return undefined;
  const until = japanTime(preview.expiresAt);
  return [
    preview.path
      ? `${button("browser", "ブラウザで味見", link)} &nbsp; ${button("mac", "Mac アプリで味見", `${link}/mac`)}`
      : `${picture("browser-expired", "ブラウザで味見（期限切れ）", 48)} &nbsp; ${picture("mac-expired", "Mac アプリで味見（期限切れ）", 48)}`,
    `ビルドしたコミット: ${commitLink(repository, preview.builtSha, preview.builtSubject)}`,
    line(preview.path ? `期限: **${until}** まで` : `${until} に期限が切れました`, rebuild(preview)),
  ].join("\n\n");
}

/** まだ始まっていないものと、休止中は、前の報告を残すので undefined */
export function checkFor(preview: Preview, detailsUrl: string): CheckRunInput | undefined {
  const { state, number, sha } = preview;
  const check = (title: string, summary: string) => ({ sha, detailsUrl, title, summary });
  switch (state) {
    case "building":
      return { state, ...check("GitHub Actions でビルド中…", `PR #${number}（\`${short(sha)}\`）のアプリを待っています。`) };
    case "ready":
      return { state, ...check("ブラウザで今すぐ試せます", `📱 **[ブラウザで PR #${number} を開く](${detailsUrl})**（\`${short(sha)}\`）`) };
    case "expired":
      // ビルドは成功していたので、失敗にはしない
      return { state: "ready", ...check("保存期限が切れました", "GitHub Actions でビルドし直すと、また開けます。") };
    case "failed":
      return { state, ...check("ビルドに失敗しました", preview.error ?? "ビルドエラー") };
    default:
      return undefined;
  }
}
