---
title: "参加 URL を開いた人ごとに、iPhone 17 Pro の専用端末を 1 台ずつ割り当てる"
status: Accepted
proposed: 2026-11-23
accepted: 2026-11-23
supersedes:
---

# 参加 URL を開いた人ごとに、iPhone 17 Pro の専用端末を 1 台ずつ割り当てる

## Decision（決定事項）

> **`JOIN=1`（`make tunnel`）のとき、トップ（`/`）を開いた人に、端末を 1 台ずつ割り当てる。端末は全部 iPhone 17 Pro で、名前は `WebIOSSim iPhone 17 Pro #1`、`#2` … とする。同時に動かせる数は `MAX_SESSIONS`（既定 2）で、超えたら「満員」を返す。**

- 端末のスロット（0 から）ごとに sim-agent を 1 つ起動する。ポートは `AGENT_PORT + スロット`。
- 参加者の API は `POST /api/join`（認証なし）。前のセッション ID（`resume`）を渡すと、生きていればそれを返す。再読み込みで別の端末を取らないため。ブラウザは ID を localStorage に覚える。
- 参加 URL から作ったセッションは、誰も入らないまま `IDLE_SECONDS`（既定 600 秒）が過ぎると終了し、端末を返す。参加者が全員抜けたあとも同じ。終了時の `erase` は ADR 0008 のまま。
- 機種は `DEVICE_TYPE` で変えられる。機種に対応した、いちばん新しい iOS を使う。対応する OS が無ければ起動に失敗する。

## Context（経緯・背景情報）

ADR 0008 は端末を 1 台（`WebIOSSim`）に決め、複数にするときは別の ADR を足すとした。複数の人が同時に開いたとき、それぞれ自分の画面を操作させたい。

端末の機種を決めていなかったため、「ランタイムの標準の iPhone（一覧の先頭）」が使われた。iOS 27.1 の一覧には iPhone Duo しか無く、2 つのディスプレイを持つ端末が作られた。大きいほうのディスプレイは何も描かれず、画面が黒いままになった（`FrameStream` が最大の画面を選んでいたため）。この Mac では iOS 27.1 に iPhone 17 Pro が入っていない。iOS 27.0 までは入っている。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: 全員が 1 台を共有 | 今の動作。メモリは 1 台分。操作が混ざる | 不採用 |
| 案2: 接続ごとに別の端末 | 操作が混ざらない。1 台あたり数 GB のメモリを使い、数に上限が要る | 採用 |
| 案3: Agent 1 つで複数の端末を扱う | プロセスは 1 つで済む。Agent の `Session` と接続を複数持つ作りに直す必要がある | 不採用 |
| 案4: スロットごとに Agent を 1 つ | Agent を変えずに済む。プロセスが端末の数だけ増える | 採用 |

## Consequences（結果）

- 初めて使うスロットは、端末を作って初回起動するので数分かかる（2 台同時だと、1 台のときより長い）。参加者の画面には「Simulator を起動している」と出る。
- 参加 URL を知っている人は誰でも、上限まで端末を使える。上限と、使われなければ返す仕組みで抑える。固定 URL にしたときは、URL を広げる相手に気をつける（ADR 0012）。
- 管理トークンでの `POST /api/sessions` は今までどおり使える。管理画面は動いているセッションを全部並べる。
- 古い端末 `WebIOSSim`（以前の既定の機種で作ったもの）は使わなくなる。`xcrun simctl delete` で消せる。
- 画面を持つ端末は、描画されている画面を選ぶ。アクセシビリティの画面と形が合うものを選ぶ（`FrameStream`）。iPhone Duo を使う場合のために残す。

## References（参照）

- 実装: `Services/SessionManager/src/sessions.ts`、`Services/SimulatorAgent/Sources/sim-agent/DeviceCatalog.swift`、`Apps/Web/src/pages/JoinPage.tsx`
- 関連 ADR: 0004、0007、0008（この ADR で複数端末に広げる）
