# 映像を WebRTC で送る設計（Draft）

- 読み手: この移行を実装する人、エージェント
- 目的: 映像を JPEG の WebSocket から WebRTC（H.264）に替える範囲、手順、成功の基準を決める
- ステータス: Draft（実装前。最初の項目の検証が終わるまで、ライブラリは仮）
- 決定: [ADR 0020](adr/0020-send-video-over-webrtc.md)。いまの実装は [Overview.md](Overview.md)、前の判断は [ADR 0005](adr/0005-stream-jpeg-over-websocket-first.md)

## 1. 何を変えるか

タップから画面が変わるまでの遅延を減らす。映像だけを WebRTC に替え、操作とシグナリングは今の WebSocket のまま使う。

| | 今 | 移行後 |
|---|---|---|
| 映像 | JPEG を WebSocket のバイナリで送る | H.264 を WebRTC の映像トラックで送る |
| 操作（タッチ・キー） | WebSocket | WebSocket のまま（足りなければ DataChannel へ。別の ADR） |
| 接続の取り決め | 無し | 既存の `/ws/<ID>` に offer / answer / ICE を足す |
| 失敗時 | – | JPEG に戻す。JPEG は残す |

```mermaid
flowchart LR
  subgraph Mac["Mac mini"]
    SIM["iOS Simulator<br/>IOSurface"]
    AG["sim-agent<br/>VideoToolbox で H.264"]
    SM["Session Manager<br/>閲覧者ごとの WebRTC"]
  end
  BR["ブラウザ<br/>video 要素"]
  TURN["Cloudflare TURN<br/>直接つながらないときだけ"]

  SIM --> AG
  AG -- "H.264（WS・ローカル）" --> SM
  SM -- "RTP（UDP）" --> BR
  SM -. "中継" .-> TURN -.-> BR
  BR <-- "offer / answer / ICE と操作（WS）" --> SM
```

担当は今のまま分ける（ADR 0004）。Agent は端末と符号化、Session Manager は通信。Agent を変える範囲は、`FrameStream` の出力に H.264 を足すところだけにする。

## 2. 映像の経路

1. `FrameStream` が IOSurface の更新を受け、VideoToolbox のハードウェアエンコーダーで H.264 にする。B フレームなし、低遅延の設定。
2. Agent は NAL ユニットを、Agent と Session Manager の WebSocket にバイナリで送る。先頭に、キーフレームか否かと撮影時刻の小さなヘッダーを付ける。
3. Session Manager は、閲覧者ごとの WebRTC 接続の映像トラックへ、RTP にして流す。
4. ブラウザは `video` 要素に映す。再生の遅れを最小にするため、`jitterBufferTarget` を 0 に近づける。
5. 新しい閲覧者が入ったときは、Session Manager が Agent にキーフレームを要求する。Agent は、画面が止まっていても今の画面を 1 枚符号化する。加えて、2 秒ごとにキーフレームを出す。使うライブラリ（`node-datachannel`）はブラウザからの PLI（キーフレームの再要求）を受ける部品を公開していないので、取りこぼしはこの 2 秒の周期で回復する。

画面が止まっているときは IOSurface が更新されず、フレームは出ない。これは今と同じで、WebRTC 側で問題にならない。

## 3. シグナリング

- 既存の `/ws/<ID>` の WebSocket に、`offer`、`answer`、`candidate` の JSON を足す。型は `Packages/Protocol` に足す。
- 申し出（offer）は Session Manager から出す。
- 入力（タッチ・キー）は、今の WebSocket のまま送る。映像だけを替えて、遅延が縮むかを先に見る。

## 4. ICE と TURN

- STUN と TURN は Cloudflare のものを使う。
- TURN の資格情報は、Session Manager が Cloudflare の API で短命のものを発行し、offer と一緒にブラウザへ渡す。長期の鍵はブラウザに渡さない。
- Cloudflare の API トークンは、トンネルのトークンと同じ扱いにする。非公開ファイルに置き、起動スクリプトから環境変数で渡す。リポジトリにもチャットにも書かない。
- 使われた経路（直接か中継か）をログに残す。

## 5. 失敗時

| 状況 | 動き |
|---|---|
| 10 秒以内に WebRTC がつながらない | JPEG に切り替える。切り替えを画面に出す |
| 接続が切れた | JPEG に戻る。ブラウザが `rtcStart` からやり直せる（ICE の再起動はしない） |
| H.264 が出ない（エンコーダーの失敗） | JPEG |

JPEG の経路は、安定するまで残す。外すかどうかは、別の ADR で決める。

## 6. 成功の基準

遅延を減らすのが目的なので、基準は遅延で決める。

- 指標は 2 つ。
  - タップを送ってから、画面に変化が出るまでの時間（ミリ秒）。
  - 表示 fps と、1 秒あたりの受信バイト数。
- 条件は 2 つ。Mac と同じ LAN と、スマホ回線（Wi-Fi を切る）。
- 先に、今の JPEG 方式で測る。これがベースラインで、数値の目標は測ったあとにここへ書く。
- 目安は、スマホ回線のタップ遅延が JPEG より明確に短いこと。

## 7. 実装の順番

| 順 | 内容 | 終わりの条件 |
|---|---|---|
| 1 | ライブラリの検証。`node-datachannel` が Node 24 の arm64 で動き、H.264 の NAL を RTP にして送れるか | 済み（同じプロセスの受け手に、3000 バイトの NAL が 4 パケットで届いた）。ブラウザでの表示は、実装の中で確かめる |
| 2 | ベースラインの計測（今の JPEG） | 2 条件で、遅延と fps と帯域の数値がある |
| 3 | Agent の H.264 出力 | Session Manager が NAL を受け取れる |
| 4 | Session Manager の WebRTC とシグナリング | LAN のブラウザで、実機の画面が映る |
| 5 | TURN と失敗時の切り替え | スマホ回線で映る。JPEG に戻る動きを確認できる |
| 6 | 再計測と判断 | 基準を満たす。足りなければ、入力を DataChannel に移す案を別の ADR で検討する |

リポジトリにはテストの仕組みが無いので、Node 組み込みの `node:test` を足す。シグナリングと状態遷移は、偽の Agent と偽の peer で確かめる。`node-datachannel` を使う部分は、同じプロセスの受け手で RTP が届くことを確かめる。実際の映像と遅延は、実機で測る。

## 8. 未決・リスク

| 項目 | リスク | 対応 |
|---|---|---|
| Node 用 WebRTC ライブラリ | Node 24 の arm64 で動かない、H.264 を送れない | 順 1 で検証する |
| 自宅回線 | 直接つながらず、TURN 経由が多い | 経路をログに残し、TURN の遅延を測る |
| 符号化の遅延 | 設定次第でフレームが溜まる | 低遅延の設定にし、計測で確かめる |
| キーフレーム | 新しい閲覧者の最初の画面が遅れる | 入室時に要求する |
| 止まった画面 | フレームが出ず、再生側が待つように見える | 実機で確かめる。必要なら同じフレームを送る |

## 参考

- 前の判断: [ADR 0005](adr/0005-stream-jpeg-over-websocket-first.md)、[ADR 0004](adr/0004-split-agent-and-session-manager.md)
- 今の実装（コミット a48626b）: [sessions.ts の onFrame](https://github.com/akidon0000/web-ios-simulator/blob/a48626b26eef534b7168ed2342a10d2142042358/Services/SessionManager/src/sessions.ts#L356-L362)、[FrameStream.swift](https://github.com/akidon0000/web-ios-simulator/blob/a48626b26eef534b7168ed2342a10d2142042358/Services/SimulatorAgent/Sources/sim-agent/FrameStream.swift)、[ScreenCanvas.tsx](https://github.com/akidon0000/web-ios-simulator/blob/a48626b26eef534b7168ed2342a10d2142042358/Apps/Web/src/components/ScreenCanvas.tsx)
