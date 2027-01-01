# 手元のスマホの傾きとカメラを Simulator に送る（試作）

- 読み手: この試作を続ける人
- 目的: 「アプリのコードを変えずに、スマホの傾きとカメラを Simulator に届けられるか」を確かめる。製品のコードからは使わない

スマホのブラウザで開くと、傾きとカメラの映像が Simulator のアプリに届き、アプリの画面がスマホに映る。画面は触って操作できる。動きは録画して再生できる（カメラの録画はまだ無い）。

```text
スマホのブラウザ ─ WebSocket ─→ server.ts ─ 共有ファイル ─→ motion-agent.dylib ─→ アプリの CMMotionManager
        ↑                          ├─ camera-writer ─ 共有ファイル ─→ camera-agent.dylib ─→ アプリの AVCaptureSession
        ↑                          │
        └────── 画面（JPEG）───────┘ sim-agent
```

## 動かす

```bash
make agent
Spikes/Motion/build.sh
node Spikes/Motion/server.ts --tunnel   # 「スマホで開く」の URL を開き、「傾きを使う」「カメラを使う」を押す
```

`--tunnel` を付けると、Cloudflare のクイックトンネルで外から開けるようになる。URL の鍵を知っている人だけが使える。使い終わったら Ctrl+C で止める。

スマホと Mac が同じ Tailscale に入っていれば、トンネルの代わりにこちらでも開ける。見えるのは自分の端末だけになる。

```bash
tailscale serve --bg --https=8446 http://127.0.0.1:8795          # 終わったら tailscale serve --https=8446 off
PUBLIC_URL=https://<この Mac の名前>.<tailnet>.ts.net:8446 node Spikes/Motion/server.ts   # 出てきた ?k=… を PUBLIC_URL に付けて開く
```

2026-12-30 は、クイックトンネルの URL を 4 回作っても、名前が DNS に載らず 530 になった（`cloudflared` は「接続済み」と出す）。待っても直らないときは、Tailscale で開く。

テスト: `node --test Spikes/Motion/*.test.ts`

## 分かったこと（2026-12-30、Mac mini M4、iOS 27.3 の Simulator）

| 確かめたこと | 結果 |
|---|---|
| アプリを変えずに `CMMotionManager` へ届く | 届いた。差し込まないと「センサーがありません」、差し込むとボールが転がる |
| 値を書いてからアプリに届くまで | 中央値 8.5 ms、最大 18.4 ms（337 回） |
| 傾け始めてから、ページの画面が動くまで | 94〜174 ms（8 回、同じ Mac の Chrome。ボールが動き出すまでの時間も含む） |
| 同じ録画を 2 回再生した差 | ボールの位置の差は最大で画面の幅の 0.08 %（235 点） |
| アプリを変えずに `AVCaptureSession` へ映像が届く | 届いた。差し込まないと「カメラがありません」。アプリが映像の中の QR コードを読めた |
| カメラの前の色が変わってから、ページの iPhone に映るまで | 中央値 129 ms、82〜164 ms（16 回、同じ Mac の Chrome） |
| iPhone の実機から、傾きとカメラを送る | 動いた（Tailscale 経由、本人が確認。遅れは測っていない） |

時間の値は、画面を出さない Chrome に作り物の傾きと映像を流して測ったもの。次は**未確認**。

- Android の Chrome の実機（向きの符号、1 秒あたりの回数、許可の画面）
- iPhone の実機での、1 秒あたりの回数と遅れ
- トンネル越しの遅れ（映像は 1 枚ずつの JPEG で送っている。遅ければ WebRTC にする）
- 実機の CoreMotion の値との比較（特に yaw と、`multiplyByInverseOfAttitude`）
- 自作のボールとサンプルアプリ以外のアプリ（大きいアプリ）

## 対応していないもの

磁力計、`heading`、歩数（`CMPedometer`）、活動の種類（`CMMotionActivityManager`）、気圧、端末を振ったときの `motionEnded`、画面の回転、写真の撮影（`AVCapturePhotoOutput`）、`AVCaptureMetadataOutput` の読み取り結果、`UIImagePickerController`、ARKit。

加速度の符号は機種で逆になるので、向きから分かる重力と比べてそろえる。回る速さは、向きの変化から求める。
