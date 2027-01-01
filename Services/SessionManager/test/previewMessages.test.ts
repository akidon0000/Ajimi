import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { test } from "node:test";
import { closedCommentFor, commentFor } from "../src/previews/previewMessages.ts";
import type { Preview } from "../src/previews/previews.ts";

function assertImagesExist(comment: string, count: number): void {
  const images = [...comment.matchAll(/blob\/main\/(\S+?\.png)/g)].map((match) => match[1]!);
  assert.equal(images.length, count);
  for (const image of images) assert.ok(existsSync(new URL(`../../../${image}`, import.meta.url)), image);
}

test("コメントから、ブラウザ、Mac アプリ、コミットを開ける。ボタンの絵はリポジトリにある", () => {
  const preview = { number: 7, state: "ready", sha: "abcdef1234", builtSha: "abcdef1234", builtSubject: "[一覧] を*直す*" } as Preview;
  const comment = commentFor(preview, "https://example.com/pr/7", "owner/app")!;

  assert.match(comment, /<a href="https:\/\/example\.com\/pr\/7">.*alt="ブラウザで味見"/);
  assert.match(comment, /<a href="https:\/\/example\.com\/pr\/7\/mac">.*alt="Mac アプリで味見"/);
  assert.match(comment, /^ビルドしたコミット: \[`abcdef1` \\\[一覧\\\] を\\\*直す\\\*\]\(https:\/\/github\.com\/owner\/app\/commit\/abcdef1234\)$/m);
  assertImagesExist(comment, 4);
});

test("閉じた PR のコメントは、味見の終わりと、最後にビルドできたコミットを出す", () => {
  const closed = closedCommentFor({ number: 7, sha: "9999999", builtSha: "abcdef1234" } as Preview, "owner/app");
  assert.match(closed, /alt="ごちそうさまでした"/);
  assert.match(closed, /^最後にビルドしたコミット: \[`abcdef1`\]\(https:\/\/github\.com\/owner\/app\/commit\/abcdef1234\)$/m);
  assert.doesNotMatch(closed, /\/pr\/7/, "もう開けないリンクを残さない");
  assertImagesExist(closed, 2);

  assert.doesNotMatch(closedCommentFor({ number: 7, sha: "9999999" } as Preview, "owner/app"), /コミット/);
});

test("ビルドに失敗したコメントは、失敗したコミットとエラーを出す。前のビルドのコミットと取り違えない", () => {
  const preview = { number: 7, state: "failed", sha: "fa11ed1234", builtSha: "abcdef1234", failedSubject: "一覧を直す", error: "Main.swift:12: error: missing symbol" } as Preview;
  const comment = commentFor(preview, "https://example.com/pr/7", "owner/app")!;
  assert.match(comment, /alt="ビルドできませんでした"/);
  assert.match(comment, /^失敗したコミット: \[`fa11ed1` 一覧を直す\]\(https:\/\/github\.com\/owner\/app\/commit\/fa11ed1234\)$/m);
  assert.match(comment, /```\nMain\.swift:12: error: missing symbol\n```/);
  assertImagesExist(comment, 2);
});
