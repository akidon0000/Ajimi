# 別の Mac の端末を足す

- 読み手: サーバーで貸し出す端末を、別の Mac にも載せて増やす人
- 目的: Mac の登録から、外すまでの手順を示す

受付（`make tunnel`）を動かしている Mac とは別の Mac（MacBook など）の端末も、同じ参加 URL で貸し出せる（[ADR 0025](../adr/server/0025-hosts-connect-out-to-the-server.md)）。受付は https の URL で公開しておく。両方の Mac で、同じ版のリポジトリを使う。

1. 足す Mac で、リポジトリを取り、`make bootstrap` を流す（[Setup.md](Setup.md) の「流れ」の 1 と 2）。
2. 受付の Mac で、参加用トークンを確かめる。秘密なので、チャットやリポジトリに書かない。

   ```bash
   jq -r .joinToken Services/SessionManager/.data/hosts.json
   ```

3. 足す Mac で参加する。初めてのときだけ、トークンを聞かれる。

   ```bash
   make join URL=https://ios.example.com
   ```

   「受付 つながった」と出て、1 台につき 1 分半ほどで、管理画面の「Mac と端末」に空きとして並ぶ。

- 載せる台数は、コアとメモリから決まる（10 コア・32 GB で 4 台、10 コア・16 GB で 2 台）。変えるときは `DEVICES=2 make join URL=…`。
- MacBook を電池で使っている間は、ほかの Mac が埋まってから使われる。残り 30% を切ると、新しい人は来ない。
- 外すときは、管理画面で「割り当てを止める」を押し、使用中の人が終わってから Ctrl+C で止める。
- 蓋を閉じるとスリープし、使用中のセッションは 80 秒ほどで終わる（切れたと分かるまで最大 20 秒、戻るのを待つ 60 秒）。端末は、次に起きたときに消去する。
- 受付と同じ Mac で `make join` も動かすことは、ふつう要らない（`MAX_SESSIONS` を増やす）。試すときは `DEVICE_SLOT_OFFSET=20 AGENT_PORT=9300` を付けて、端末とポートをずらす。重なっていれば、理由を出して起動しない。
- `APP_PATH` でアプリを入れるときは、同じアプリを両方の Mac に置き、それぞれで指定する。
- `make app` でビルドしたアプリは、ほかの Mac には配られない。両方の Mac で、同じ `make app` を実行する。
