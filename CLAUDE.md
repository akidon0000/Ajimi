# web-ios-simulator の作業メモ

- 読み手: このリポジトリで作業するエージェント
- 目的: 毎回調べ直していた手順を残す

## 記録の置き場

- 決めたことは `Docs/adr/`、手順は wiki-* スキル（`wiki-git`、`wiki-repo`）にある。変更のあとは `auto-create-documentation` で記録先を決める。
- スキルの正本は `.apm/skills/<名前>/`。直すときはそこを編集し、`apm install`（初回は `make setup`）で `.claude/skills/` などへ展開し直す。展開先は git に入れない。
