import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { test } from "node:test";
import { closedCommentFor, commentFor, japanTime } from "../src/previews/previewMessages.ts";
import type { Preview } from "../src/previews/previews.ts";

function assertImagesExist(comment: string, count: number): void {
  const images = [...comment.matchAll(/blob\/main\/(\S+?\.png)/g)].map((match) => match[1]!);
  assert.equal(images.length, count);
  for (const image of images) assert.ok(existsSync(new URL(`../../../${image}`, import.meta.url)), image);
}

const ready = {
  number: 7, state: "ready", path: "/a.app", sha: "abcdef1234", builtSha: "abcdef1234", builtSubject: "[一覧] を*直す*",
  expiresAt: "2027-01-15T07:58:53Z", buildUrl: "https://github.com/owner/app/actions/runs/5",
} as Preview;
const link = "https://example.com/pr/7";

test("コメントから、ブラウザ、Mac アプリ、コミット、ビルドし直す画面を開ける。期限は日本時間で書く", () => {
  const comment = commentFor(ready, link, "owner/app")!;
  assert.match(comment, /<a href="https:\/\/example\.com\/pr\/7">.*alt="ブラウザで味見"/);
  assert.match(comment, /<a href="https:\/\/example\.com\/pr\/7\/mac">.*alt="Mac アプリで味見"/);
  assert.match(comment, /^ビルドしたコミット: \[`abcdef1` \\\[一覧\\\] を\\\*直す\\\*\]\(https:\/\/github\.com\/owner\/app\/commit\/abcdef1234\)$/m);
  assert.match(comment, /^期限: \*\*2027年1月15日（金）16:58 JST\*\* まで &nbsp;<a href="https:\/\/github\.com\/owner\/app\/actions\/runs\/5">.*alt="ビルドし直す"/m);
  assertImagesExist(comment, 6);
  assert.equal(japanTime("2027-01-14T15:05:00Z"), "2027年1月15日（金）00:05 JST", "日付は日本時間で変わる");
});

test("ビルドし直している間は前のビルドを開ける。期限が切れたら、開くリンクを外す", () => {
  const building = commentFor({ ...ready, state: "building" }, link, "owner/app")!;
  assert.match(building, /href="https:\/\/example\.com\/pr\/7"/);
  assert.match(building, /alt="ビルド中…"/);
  assert.doesNotMatch(building, /actions\/runs/);
  assertImagesExist(building, 6);

  const expired = commentFor({ ...ready, state: "expired", path: undefined }, link, "owner/app")!;
  assert.doesNotMatch(expired, /example\.com/);
  assert.match(expired, /^2027年1月15日（金）16:58 JST に期限が切れました &nbsp;<a href="[^"]*\/runs\/5">/m);
  assertImagesExist(expired, 6);

  assert.equal(commentFor({ ...ready, state: "waiting" }, link, "owner/app"), undefined, "push の直後は、前のコメントを残す");
  assert.equal(commentFor({ number: 7, state: "building", sha: "abcdef1234" } as Preview, link, "owner/app"), undefined, "初めてのビルドは、終わるまで書かない");
});

test("閉じた PR のコメントは、味見の終わりと、最後にビルドできたコミットを出す", () => {
  const closed = closedCommentFor({ number: 7, sha: "9999999", builtSha: "abcdef1234" } as Preview, "owner/app");
  assert.match(closed, /alt="ごちそうさまでした"/);
  assert.match(closed, /^最後にビルドしたコミット: \[`abcdef1`\]\(https:\/\/github\.com\/owner\/app\/commit\/abcdef1234\)$/m);
  assert.doesNotMatch(closed, /\/pr\/7/, "もう開けないリンクを残さない");
  assertImagesExist(closed, 2);

  assert.doesNotMatch(closedCommentFor({ number: 7, sha: "9999999" } as Preview, "owner/app"), /コミット/);
});

test("ビルドに失敗したコメントは、失敗したコミットとログを出す。前のビルドのコミットと取り違えない", () => {
  const comment = commentFor({ ...ready, state: "failed", sha: "fa11ed1234", failedSubject: "一覧を直す", error: "失敗しました" }, link, "owner/app")!;
  assert.match(comment, /alt="ビルドできませんでした"/);
  assert.match(comment, /^失敗したコミット: \[`fa11ed1` 一覧を直す\]\(https:\/\/github\.com\/owner\/app\/commit\/fa11ed1234\)$/m);
  assert.match(comment, /^失敗しました（\[GitHub Actions のログ\]\(https:\/\/github\.com\/owner\/app\/actions\/runs\/5\)）/m);
  assertImagesExist(comment, 4);
});
