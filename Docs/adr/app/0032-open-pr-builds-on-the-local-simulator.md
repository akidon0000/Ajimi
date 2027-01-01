---
title: "PR のアプリを、Mac アプリで手元の Simulator に開けるようにする"
status: Accepted
proposed: 2026-12-31
accepted: 2026-12-31
supersedes:
---

# PR のアプリを、Mac アプリで手元の Simulator に開けるようにする

## Decision（決定事項）

**ブラウザ用にビルドした `.app` を、そのまま Mac アプリ（`Apps/Mac`、SwiftUI）にも配る。`/pr/<番号>/mac` を開くと、サーバーが 1 回だけ、5 分以内に使える鍵を出し、`ajimi://open` のリンクで Mac アプリを起動する。Mac アプリは鍵と引き換えに zip を受け取り、`xcrun simctl` で入れて開く。**

- 鍵を出す `POST /api/prs/<番号>/mac` は、Access のログイン（ADR 0030）の内側に置く。受け取りの `GET /api/mac/app` は、Mac アプリがブラウザのログインを使えないので、Access の外に置いて鍵だけで守る。
- `ajimi://` はどの Web ページからも送れる。Simulator のアプリは Mac の中で動くので、初めてのサーバーでは必ず人に確かめる。送り先は https に限り（手元の localhost だけは http でよい）、転送には従わない。
- ブラウザ用の端末は割り当てない。
- Xcode 27 には Simulator.app が無いので、無ければ Device Hub（`devices://device/open?id=<UDID>`）で画面を出す。

## Context（経緯・背景情報）

Mac を持つエンジニアには、手元の Simulator のほうが遅れが無く、端末の空きも待たない。PM、デザイナー、営業には、何も入れずに済むブラウザのほうが合う（2026-12-31）。どちらのためにもビルドは 1 回で済ませたい。

## Consideration（比較・検討内容）

| 案 | 判定 |
|----|------|
| 案1: 現状維持（ブラウザだけ） | 不採用。Mac があっても、空きと通信の遅れを待つ |
| 案2: zip をブラウザでダウンロードし、手で入れる | 不採用。手順が多く、`simctl` を知らないと使えない |
| 案3: Mac アプリが Access にログインする | 不採用。アプリの中にログイン画面と期限の管理が要る。ブラウザでは済んでいる |
| 案4: ログイン済みのブラウザから、1 回限りの鍵を渡す | 採用 |

## Consequences（影響・結果）

- Access を使うときは、`/api/mac/app` を Public path overrides に足す。足していないと、Mac アプリがその旨を表示する。
- 受け取る Mac には Xcode と、アプリが求める以上の iOS の Simulator が要る。ビルドは arm64 だけなので、Intel の Mac では動かない。
- `devices://` は公開された仕様ではなく、Xcode の更新で変わることがある。
- いまの署名はその場限り（ad-hoc）で、作った Mac で使うもの。ほかの Mac に配るには、Developer ID での署名と公証が要る。

## References（参考）

- [ADR 0028](../server/0028-pr-previews.md)、[ADR 0029](../server/0029-integrate-pr-previews-with-github-app.md)、[ADR 0030](../server/0030-require-cloudflare-access-login.md)
- [Expo CLI の Device Hub 対応](https://github.com/expo/expo/blob/main/packages/%40expo/cli/src/start/platforms/ios/ensureSimulatorAppRunning.ts): `devices://` のリンクの形
