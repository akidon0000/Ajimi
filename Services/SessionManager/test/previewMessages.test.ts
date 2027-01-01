import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { test } from "node:test";
import { commentFor } from "../src/previews/previewMessages.ts";
import type { Preview } from "../src/previews/previews.ts";

test("コメントのボタンは、ブラウザと Mac アプリを開き、使う絵がリポジトリにある", () => {
  const preview = { number: 7, state: "ready", sha: "abcdef1234", builtSha: "abcdef1234" } as Preview;
  const comment = commentFor(preview, "https://example.com/pr/7")!;

  assert.match(comment, /<a href="https:\/\/example\.com\/pr\/7">.*alt="ブラウザで味見"/);
  assert.match(comment, /<a href="https:\/\/example\.com\/pr\/7\/mac">.*alt="Mac アプリで味見"/);
  assert.match(comment, /abcdef1</);
  const images = [...comment.matchAll(/blob\/main\/(\S+?\.png)/g)].map((match) => match[1]!);
  assert.equal(images.length, 4);
  for (const image of images) assert.ok(existsSync(new URL(`../../../${image}`, import.meta.url)), image);
});
