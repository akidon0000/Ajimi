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
  const preview = { number: 7, state: "ready", sha: "abcdef1234", builtSha: "abcdef1234" } as Preview;
  const comment = commentFor(preview, "https://example.com/pr/7", "owner/app")!;

  assert.match(comment, /<a href="https:\/\/example\.com\/pr\/7">.*alt="ブラウザで味見"/);
  assert.match(comment, /<a href="https:\/\/example\.com\/pr\/7\/mac">.*alt="Mac アプリで味見"/);
  assert.match(comment, /<a href="https:\/\/github\.com\/owner\/app\/commit\/abcdef1234"><code>abcdef1<\/code><\/a>/);
  assertImagesExist(comment, 4);
});

test("閉じた PR のコメントは、味見の終わりと、最後にビルドできたコミットを出す", () => {
  const closed = closedCommentFor({ number: 7, sha: "9999999", builtSha: "abcdef1234" } as Preview, "owner/app");
  assert.match(closed, /alt="ごちそうさまでした"/);
  assert.match(closed, /commit\/abcdef1234"><code>abcdef1</);
  assert.doesNotMatch(closed, /\/pr\/7/, "もう開けないリンクを残さない");
  assertImagesExist(closed, 2);

  assert.doesNotMatch(closedCommentFor({ number: 7, sha: "9999999" } as Preview, "owner/app"), /<code>/);
});
