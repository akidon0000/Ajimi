# Ajimi の文書

- 読み手: Ajimi を開発する人、サーバーを動かす人、エージェント
- 目的: 読みたい文書をすぐ開けるようにする。Mac アプリの使い方は [リポジトリの README](../README.md)

| したいこと | 文書 |
|---|---|
| Ajimi のコードを変える | [Development.md](Development.md) |
| ブラウザで試すためのサーバーを動かす | [server/](server/README.md) |
| なぜこの作りにしたかを知る | [adr/](adr/README.md) |

```text
Docs/
  Development.md     ビルド、フォルダの構成、テスト
  server/            サーバーの使い方、構築、公開、構成図
  adr/               設計判断の記録
    app/             Mac アプリ
    server/          サーバーとブラウザの画面
    repository/      名前、フォルダ、文書とスキルの管理
  images/            README と PR のコメントに出す画像
```

置くのは、今の姿を説明する文書だけにする。役目を終えた計画や、置き換えた決定は消す。過去の内容は git の履歴で読める（[ADR 0041](adr/repository/0041-keep-only-current-docs.md)）。
