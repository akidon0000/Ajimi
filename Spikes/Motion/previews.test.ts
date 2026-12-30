import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test, type TestContext } from "node:test";
import { Previews, type PullRequest } from "./previews.ts";

function setup(t: TestContext, options: { keep?: number } = {}) {
  const root = mkdtempSync(join(tmpdir(), "wis-previews-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  let open: PullRequest[] = [];
  let offline = false;
  const broken = new Set<string>();
  const built: string[] = [];
  const removed: number[] = [];
  let running = 0;
  let most = 0;
  /** ビルドの途中で何かを起こす */
  const during = new Map<string, () => void | Promise<void>>();
  const create = () =>
    new Previews({
      directory: join(root, "prs"),
      keep: options.keep,
      list: async () => {
        if (offline) throw new Error("GitHub につながらない");
        return structuredClone(open);
      },
      build: async (pr) => {
        most = Math.max(most, ++running);
        built.push(`${pr.number}:${pr.sha}`);
        await during.get(pr.sha)?.();
        await new Promise((done) => setImmediate(done));
        running -= 1;
        if (broken.has(pr.sha)) throw new Error("ビルドできなかった");
        const path = join(root, "out/Sample.app");
        rmSync(path, { recursive: true, force: true });
        mkdirSync(path, { recursive: true });
        writeFileSync(join(path, "sha"), pr.sha);
        return { path, commit: pr.sha };
      },
      onRemoved: (preview) => void removed.push(preview.number),
    });
  return {
    root, built, removed, broken, during, create,
    previews: create(),
    open: (...prs: PullRequest[]) => void (open = prs),
    offline: (value: boolean) => void (offline = value),
    most: () => most,
    stored: (number: number) => existsSync(join(root, "prs", String(number))),
  };
}
const pr = (number: number, sha = `s${number}`, updatedAt = `2026-12-30T00:${String(number).padStart(2, "0")}:00Z`): PullRequest => ({ number, sha, updatedAt, title: `PR ${number}`, branch: `b${number}` });
const shaOf = (path: string | undefined) => readFileSync(join(path!, "sha"), "utf8");

test("開いている PR を、最近更新されたものから 1 つずつビルドして置く", async (t) => {
  const s = setup(t);
  s.open(pr(1), pr(3), pr(2));
  await s.previews.sync();
  await s.previews.idle();
  assert.deepEqual(s.built, ["3:s3", "2:s2", "1:s1"]);
  assert.equal(s.most(), 1);
  assert.equal(shaOf(s.previews.get(2)?.path), "s2");
});

test("マージされて一覧から消えたら、置いてあるアプリも消す", async (t) => {
  const s = setup(t);
  s.open(pr(1), pr(2));
  await s.previews.sync();
  await s.previews.idle();
  s.open(pr(2));
  await s.previews.sync();
  assert.equal(s.previews.get(1), undefined);
  assert.equal(s.stored(1), false);
  assert.equal(s.stored(2), true);
  assert.deepEqual(s.removed, [1]);
});

test("一覧を取れなかったときは、何も消さない", async (t) => {
  const s = setup(t);
  s.open(pr(1));
  await s.previews.sync();
  await s.previews.idle();
  s.offline(true);
  await assert.rejects(s.previews.sync());
  assert.equal(shaOf(s.previews.get(1)?.path), "s1");
});

test("ビルドの途中でマージされたら、できたものを置かない", async (t) => {
  const s = setup(t);
  s.open(pr(1));
  s.during.set("s1", async () => {
    s.open();
    await s.previews.sync();
  });
  await s.previews.sync();
  await s.previews.idle();
  assert.equal(s.previews.get(1), undefined);
  assert.equal(s.stored(1), false);
});

test("続けて push されたら、間を飛ばして最後だけをビルドする。できるまでは前のアプリを使える", async (t) => {
  const s = setup(t);
  s.open(pr(1, "a"));
  await s.previews.sync();
  await s.previews.idle();
  let whileBuilding: string | undefined;
  s.during.set("b", async () => {
    whileBuilding = shaOf(s.previews.get(1)?.path);
    s.open(pr(1, "c"));
    await s.previews.sync();
    s.open(pr(1, "d"));
    await s.previews.sync();
  });
  s.open(pr(1, "b"));
  await s.previews.sync();
  await s.previews.idle();
  assert.equal(whileBuilding, "a");
  assert.deepEqual(s.built, ["1:a", "1:b", "1:d"]);
  assert.equal(shaOf(s.previews.get(1)?.path), "d");
});

test("失敗した PR は、次の push までやり直さない。ほかの PR は止めない", async (t) => {
  const s = setup(t);
  s.broken.add("s2");
  s.open(pr(1), pr(2));
  await s.previews.sync();
  await s.previews.idle();
  await s.previews.sync();
  await s.previews.idle();
  assert.deepEqual(s.built, ["2:s2", "1:s1"]);
  assert.equal(s.previews.get(2)?.state, "failed");
  assert.match(s.previews.get(2)!.error!, /ビルドできなかった/);
  s.open(pr(1), pr(2, "fixed"));
  await s.previews.sync();
  await s.previews.idle();
  assert.equal(s.previews.get(2)?.state, "ready");
  assert.equal(s.previews.get(2)?.error, undefined);
});

test("起動し直しても、置いてあるものはビルドし直さない。止まっている間に閉じた PR は消す", async (t) => {
  const s = setup(t);
  s.open(pr(1), pr(2));
  await s.previews.sync();
  await s.previews.idle();
  s.open(pr(2));
  const next = s.create();
  await next.sync();
  await next.idle();
  assert.equal(s.built.length, 2);
  assert.equal(shaOf(next.get(2)?.path), "s2");
  assert.equal(s.stored(1), false);
});

test("100 件あっても 1 つずつ全部置く。開こうとした PR は順番を飛ばす", async (t) => {
  const s = setup(t);
  const many = Array.from({ length: 100 }, (_, i) => pr(i + 1, `s${i + 1}`, new Date(1_800_000_000_000 + i * 1000).toISOString()));
  s.open(...many);
  s.during.set("s100", () => void s.previews.request(1));
  await s.previews.sync();
  await s.previews.idle();
  assert.deepEqual(s.built.slice(0, 3), ["100:s100", "1:s1", "99:s99"]);
  assert.equal(s.built.length, 100);
  assert.equal(s.most(), 1);
  assert.ok(many.every(({ number, sha }) => shaOf(s.previews.get(number)?.path) === sha));
});

test("置く数の上限を超えたら、古いものは置かず、開こうとしたときにビルドする", async (t) => {
  const s = setup(t, { keep: 2 });
  s.open(pr(1), pr(2), pr(3));
  await s.previews.sync();
  await s.previews.idle();
  assert.deepEqual(s.built, ["3:s3", "2:s2"]);
  assert.equal(s.previews.get(1)?.state, "asleep");
  s.previews.request(1);
  await s.previews.idle();
  assert.equal(shaOf(s.previews.get(1)?.path), "s1");
  // 上限は守る。いちばん古い 2 が代わりに外れる
  assert.equal(s.stored(2), false);
  assert.equal(s.previews.get(2)?.state, "asleep");
  await s.previews.sync();
  await s.previews.idle();
  assert.equal(s.built.length, 3);
});
