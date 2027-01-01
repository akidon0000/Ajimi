// PR のコメント、Check Run、画面に出すプレビューの文言（ADR 0028、0029）。
import { homedir } from "node:os";
import type { PrPreviewInfo } from "@wis/protocol";
import type { CheckRunInput } from "../github/pullRequests.ts";
import type { Preview } from "./previews.ts";

/** この Mac のフォルダ名を、PR のコメントや画面に出さない */
export function sanitizeError(error: string): string {
  return error
    .split("\n")
    .filter((line) => !line.startsWith("全部のログ"))
    .map((line) => line.replace(/\/\S*?\/repository\//g, "").replaceAll(homedir(), "~"))
    .join("\n")
    .slice(0, 1500);
}

const short = (sha: string) => sha.slice(0, 7);
const codeBlock = (text: string) => `\`\`\`\n${text}\n\`\`\``;

export function toInfo(preview: Preview): PrPreviewInfo {
  const { number, title, branch, sha, updatedAt, state, builtSha, builtAt, error } = preview;
  return { number, title, branch, sha: short(sha), updatedAt, state, builtSha: builtSha && short(builtSha), builtAt, error: error ? sanitizeError(error) : undefined };
}

export const closedComment = "この PR は閉じたので、確認用のアプリを消しました。";

// このリポジトリは非公開なので、ボタンの絵は読める人にだけ出る。出ない人には alt の文字がリンクになる。
const buttonImages = "https://github.com/akidon0000/ajimi/blob/main/Docs/images/preview-buttons";

/** コメントでは見た目を指定できないので、絵にリンクを付ける。明るい画面では黒、暗い画面では白にする */
function button(image: string, label: string, url: string): string {
  const source = (theme: string) => `${buttonImages}/${image}-${theme}.png?raw=true`;
  return `<a href="${url}"><picture><source media="(prefers-color-scheme: dark)" srcset="${source("dark")}"><img src="${source("light")}" alt="${label}" height="44"></picture></a>`;
}

/** ビルドが終わったときのコメント。途中の状態では書かない */
export function commentFor(preview: Preview, link: string, repository: string): string | undefined {
  if (preview.state === "ready") {
    return [
      `${button("browser", "ブラウザで味見", link)} ${button("mac", "Mac アプリで味見", `${link}/mac`)}`,
      `<sub><a href="https://github.com/${repository}/commit/${preview.builtSha}"><code>${short(preview.builtSha!)}</code></a> ・ Mac アプリで味見するには Xcode も要ります</sub>`,
    ].join("\n\n");
  }
  if (preview.state === "failed") return `⚠️ \`${short(preview.sha)}\` をビルドできませんでした。\n\n${codeBlock(sanitizeError(preview.error!))}`;
  return undefined;
}

/** 休止中（asleep）は、前の報告を残すので undefined */
export function checkFor(preview: Preview, detailsUrl: string): CheckRunInput | undefined {
  const { state, number } = preview;
  const sha = (state === "ready" && preview.builtSha) || preview.sha;
  const check = (title: string, summary: string) => ({ sha, detailsUrl, title, summary });
  switch (state) {
    case "waiting":
      return { state, ...check("ビルドの順番を待っています…", `PR #${number}（\`${short(sha)}\`）のビルド順番待ちです。`) };
    case "building":
      return { state, ...check("iOS Simulator 用アプリをビルド中…", `PR #${number}（\`${short(sha)}\`）をビルドしています。`) };
    case "ready":
      return { state, ...check("ブラウザで今すぐ試せます", `📱 **[ブラウザで PR #${number} を開く](${detailsUrl})**（\`${short(sha)}\`）`) };
    case "failed":
      return { state, ...check("ビルドに失敗しました", codeBlock(sanitizeError(preview.error ?? "ビルドエラー"))) };
    default:
      return undefined;
  }
}
