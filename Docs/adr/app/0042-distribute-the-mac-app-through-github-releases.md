---
title: "Mac アプリは Developer ID で署名し、GitHub の Releases で配る"
status: Accepted
proposed: 2027-01-02
accepted: 2027-01-02
supersedes:
---

# Mac アプリは Developer ID で署名し、GitHub の Releases で配る

## Decision（決定事項）

> **Mac アプリは、Developer ID で署名し、Apple の公証を受けた zip を GitHub の Releases に置いて配る。署名と公証は、証明書のある Mac で `make release-mac` を実行して行う。**

- 版は `x.y.z` で付ける。タグは `v` を付ける（例: `v0.99.1`）。正式版（1.0.0）までは 0.99 台を使う。
  - `z`: 直しと小さな改善。`y`: 機能の追加。`x`: 使い方が変わる変更。
- ビルド番号（`CFBundleVersion`）は、コミットの数から付ける。
- 同じ版の zip を差し替えない。直したら、次の番号で出す。

## Context（経緯・背景情報）

配布する版が無く、使うには Xcode でビルドする必要があった。作者以外の人に使ってもらうことが目標である（ADR 0038）。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: 現状維持（各自がビルドする） | 手間が大きく、開発者しか使えない | 不採用 |
| 案2: App Store で配る | Apple の非公開の仕組みを使うので、審査に通らない | 不採用 |
| 案3: 署名と公証をした zip を Releases に置く | ダウンロードして開くだけで使える | 採用 |
| 案4: 署名と公証を GitHub Actions で行う | 手元の Mac が要らない。証明書を GitHub に預ける必要がある | 今は不採用。出す回数が増えたら見直す |

## Consequences（結果）

- 自動の更新は無い。新しい版は、利用者がダウンロードして入れ替える。
- 公証には、hq の `Docs/handbook/macos-release.md` にある証明書と API キーが要る。証明書は 2028-01-26 に切れる。

## References（参照）

- 関連 ADR: 0032、0037、0038
