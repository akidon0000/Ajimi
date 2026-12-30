# 手元のスマホの傾きを Simulator に送る（試作）

- 読み手: この試作を続ける人
- 目的: 「アプリのコードを変えずに、スマホの傾きを Simulator に届けられるか」を確かめる。製品のコードからは使わない

スマホのブラウザで開くと、傾きが Simulator のアプリに届き、アプリの画面がスマホに映る。動きは録画して再生できる。

```text
スマホのブラウザ ─ WebSocket ─→ server.ts ─ 共有ファイル ─→ motion-agent.dylib ─→ アプリの CMMotionManager
        ↑                          │
        └────── 画面（JPEG）───────┘ sim-agent
```

## 動かす

```bash
make agent
Spikes/Motion/build.sh
node Spikes/Motion/server.ts --tunnel   # 「スマホで開く」の URL を開き、「傾きを送る」を押す
```

`--tunnel` を付けると、Cloudflare のクイックトンネルで外から開けるようになる。URL の鍵を知っている人だけが使える。使い終わったら Ctrl+C で止める。

テスト: `node --test Spikes/Motion/motion.test.ts`

## 分かったこと（2026-12-30、Mac mini M4、iOS 27.3 の Simulator）

| 確かめたこと | 結果 |
|---|---|
| アプリを変えずに `CMMotionManager` へ届く | 届いた。差し込まないと「センサーがありません」、差し込むとボールが転がる |
| 値を書いてからアプリに届くまで | 中央値 8.5 ms、最大 18.4 ms（337 回） |
| 傾け始めてから、ページの画面が動くまで | 94〜174 ms（8 回、同じ Mac の Chrome。ボールが動き出すまでの時間も含む） |
| 同じ録画を 2 回再生した差 | ボールの位置の差は最大で画面の幅の 0.08 %（235 点） |

ブラウザの確認は、画面を出さない Chrome に作り物のイベントを流したもの。次は**未確認**。

- iPhone の Safari と Android の Chrome の実機（向きの符号、1 秒あたりの回数、許可の画面）
- トンネル越しの遅れ
- 実機の CoreMotion の値との比較（特に yaw と、`multiplyByInverseOfAttitude`）
- 自作のボール以外のアプリ

## 対応していないもの

磁力計、`heading`、歩数（`CMPedometer`）、活動の種類（`CMMotionActivityManager`）、気圧、端末を振ったときの `motionEnded`、画面の回転、ARKit。

加速度の符号は機種で逆になるので、向きから分かる重力と比べてそろえる。回る速さは、向きの変化から求める。
