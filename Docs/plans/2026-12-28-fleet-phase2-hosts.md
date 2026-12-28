# 段階 2: 複数の Mac への振り分け 実装計画

- 読み手: 実装するエージェント、レビューする人
- 目的: 性能の違う Mac（Mac mini と MacBook）で端末を貸し、空きと負荷を見て振り分ける

**設計:** [設計書](../specs/2026-12-28-fleet-design.md) の 4、8、10 章。振り分けの基準は [ADR 0024](../adr/0024-balance-by-load-across-macs.md)

## 部品

| ファイル（`Services/SessionManager/src/`） | 受け持ち |
|---|---|
| `lease.ts` | 借りた端末（`Lease`）と、端末を持つ Mac（`DeviceHost`）の型。セッションは、この型だけを使う |
| `localHost.ts` | 同じ Mac の端末。`SlotPool`、sim-agent、WebRTC の送信を束ねる |
| `balance.ts` | どの Mac から貸すかを決める。通信も時刻も使わない関数 |
| `machine.ts` | CPU、メモリ、電池の状態を読む |
| `fleet.ts` | Mac の一覧。`balance.ts` で選んで貸す |
| `remoteHost.ts` | 受付から見た、つながっている Mac |
| `hostRegistry.ts` | Mac の登録、鍵、割り当て停止の保存 |
| `hostLink.ts`、`join.ts` | 端末を載せる Mac で動く側。受付へつなぎ、`localHost.ts` を動かす |

## 決まり

- 映像（H.264）は、端末のある Mac からブラウザへ直接送る。受付を通る JPEG は、見る人がいて WebRTC が流れていない間だけ送る。
- 受付が貸した端末は、Mac からの報告が古くても、もう一度貸さない。Mac は最後に処理した命令の番号を報告に付け、受付はそれより新しい命令を出した端末を空きとみなさない。
- 接続が切れたら、すぐに新しい割り当てを止める。60 秒以内に戻れば続ける。戻らなければ、受付はセッションを終え、Mac は端末を自分でリセットする。
- 受付が知らない貸し出し（受付の再起動など）は、つないだときにリセットさせる。
- Mac の登録は、参加用トークンで一度だけ。以後は Mac ごとの鍵を使う。受付には鍵のハッシュだけを置く。
- `ws://` でつなげるのは同じ Mac の中だけ。
- 通信の版と機種が合わない Mac は断り、理由を出す。

## Review Focus

1. 1 つの端末を 2 人に渡さない（古い報告、つなぎ直し、受付の再起動）。
2. リセットの済んでいない端末を貸さない。
3. Mac が 1 台落ちても、別の Mac のセッションと待機列が続く。
4. 不正な Mac、不正なメッセージで、受付が落ちない。
5. 参加者に、Mac の名前や鍵、参加用トークンが見えない。

## 作業

- [x] 1. `lease.ts`、`localHost.ts` を作り、`sessions.ts` から端末と WebRTC の処理を移す。既存のテストの確かめる内容は変えない
- [x] 2. `balance.ts` と `machine.ts`
- [x] 3. `fleet.ts`。`sessions.ts` は `Fleet` から借りる
- [x] 4. `hostRegistry.ts`、`remoteHost.ts`、`hostLink.ts`、`join.ts`。本物の WebSocket で受付と Mac をつなぐテスト。偽の Mac 10 台、100 端末で、同じ端末を 2 人に渡さないことを確かめる
- [x] 5. API（`/api/hosts`、割り当て停止、無効化）と管理画面
- [x] 6. 同じ Mac で受付とホストを別々に動かし、実機の端末で確かめる。記録を直す
