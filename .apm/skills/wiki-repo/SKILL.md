---
name: wiki-repo
description: ajimi のリポジトリの構成、フォルダの名前の付け方、ADR と手順を更新する基準、Agent Skills（apm）の足し方と名前の付け方、確かめられていない事項（要確認）。構成を変える、フォルダを足す、スキルを足す・名前を変える、ドキュメントを更新するときに読む。
---

# wiki-repo

リポジトリの保守をまとめる。判断の理由は `Docs/adr/` にある。

## リポジトリの保守

- 読み手: このリポジトリの構成を変える人、記録を更新するエージェント
- 目的: リポジトリの構成と、ADR と wiki スキルを更新する基準を示す

### 構成

| 領域 | 場所 | 内容 |
|------|------|------|
| 設計書 | `Docs/Architecture.md` | 基本設計書（Version 0.1） |
| 説明資料 | `Docs/Overview.md` など | 実装の構成図、通信の流れ、状態遷移（Mermaid） |
| 構築の手順 | `Docs/Setup.md` | 新しい Mac に入れてデモ URL を出すまで |
| 利用者向けの説明 | `README.md` | Mac アプリを使う人だけに向けて書く。開発とサーバーの話は `Docs/` に置く |
| 開発の手引き | `Docs/Development.md` | ビルド、フォルダの構成、テスト |
| サーバーの使い方 | `Docs/Server.md` | 起動、アプリの指定、環境変数 |
| 進み具合 | `Docs/milestones/` | マイルストーンとタスク |
| 設計と計画 | `Docs/specs/`、`Docs/plans/` | 機能ごとの設計書と実装の計画。書いた時点の記録で、実装に合わせて直さない |
| 道具 | `Tools/` | `bootstrap.sh`（`make bootstrap`）など、構築と運用のスクリプト |
| Simulator Agent | `Services/SimulatorAgent/` | Swift。画面・入力・Simulator の操作 |
| Session Manager | `Services/SessionManager/` | Node。HTTP、セッション、トンネル。フォルダの間の依存の向きは ADR 0034 |
| Web クライアント | `Apps/Web/` | React + TypeScript |
| Mac アプリ | `Apps/Mac/` | SwiftUI。PR のアプリを手元の Simulator で開く |
| サンプルアプリ | `Apps/Sample/` | SwiftUI。PR プレビューで触ってもらうアプリ |
| メッセージの型 | `Packages/Protocol/` | Agent・Manager・ブラウザで共有 |
| 試作 | `Spikes/` | 確かめるためのコード。製品のコードからは使わない。使い方と結果は、それぞれの `README.md` |
| 意思決定 | `Docs/adr/` | 長く残る判断と理由 |
| 自前のスキル | `.apm/skills/` | エージェントが使う手順の正本 |
| 外部スキルの定義 | `apm.yml`、`apm.lock.yaml` | 取り込み元と版、展開先のエージェント |
| 初期設定 | `Makefile` | `make setup` で apm を入れ、スキルと作業メモを展開する。展開し直すだけなら `make apm` |
| 作業メモ | `.apm/instructions/ajimi.instructions.md` | エージェントが最初に読む短いメモの正本。手順の本体は wiki-* に置き、ここからは名前で指す |
| ライセンス | `LICENSE` | Apache License 2.0 |

### フォルダの名前

- リポジトリの直下のフォルダは、大文字で始まるキャメルケースにする（例: `Docs`、`Tools`、`Sources`）（ADR 0003）。
- `.` で始まるフォルダ（`.apm`、`.github` など）は、ツールが決める名前なので対象外。
- 新しいフォルダを足すときは、この形にする。

### ADR に残す変更

次のどれかに当たる判断は、ADR にする（[write-adr](../write-adr/SKILL.md)）。

- アーキテクチャと、モジュールの境界（どのモジュールに何を置くか、依存の向き）
- 外部依存の採用と不採用
- 守るべき規則（グラウンドルール）の変更
- 条件が変わったら見直す割り切り（再評価の条件を伴うもの）

ファイルを動かしただけで、意味も運用も変わらない変更は ADR にしない。

判断は、した時点で ADR に書く。実装が終わってからまとめて書かない。

### 説明資料を Docs/ に残す変更

構成、通信の流れ、状態の遷移が変わったら、`Docs/` の説明資料（図を含む）を同じ変更で更新する。新しい仕組みを入れたら、仕組みを説明する資料を足す。図は Mermaid で書き、GitHub 上でそのまま読めるようにする。

- 全体の構成と通信の流れ: [Docs/Overview.md](../../../Docs/Overview.md)
- 基本設計: [Docs/Architecture.md](../../../Docs/Architecture.md)（設計の意図。実装と食い違ったら、実装に合わせて直す）

### wiki-* に残す変更

作業者が辿るパス、コマンド、ワークフローが変わるときは、該当する `wiki-*` スキルを更新する（[write-wiki](../write-wiki/SKILL.md)）。

- Git と PR の決まり、コミットの前の検証（`wiki-git`）
- リポジトリの構成、フォルダの名前、スキルの足し方（`wiki-repo`）

### 変更の記録

PR を作る前に [auto-create-documentation](../auto-create-documentation/SKILL.md) を呼ぶ。手で変更するときも、同じ基準で記録する。

- 判断は ADR に、手順は wiki-* に書く。
- 文は、採用した内容と理由を肯定の形で書く。選ばなかった案との比較は ADR の Consideration に書く。禁止の決まりは禁止のまま書く。
- 迷ったものは、この skill の「要確認」に書く。ADR には書かない。
- 記録しないときは、理由を一文で最後の報告に書く。

## Agent Skills

- 読み手: スキルを足す・直す・名前を変える人
- 目的: スキルの正本、取り込み、生成先、命名の決まりを示す

### 正本と生成先

| パス | 役割 |
|------|------|
| `.apm/skills/` | 自前のスキルの正本。編集とコミットはここで行う |
| `.apm/instructions/` | 作業メモの正本。`applyTo` は書かない。書くと Claude Code では、対象のファイルを開くまで読まれない |
| `apm.yml` | 取り込む外部スキルと、展開先のエージェント（`cursor`、`claude`、`codex`） |
| `apm.lock.yaml` | 解決済みの版と、生成したファイルの記録。コミットする |
| `.agents/`、`.claude/`、`.cursor/`、`AGENTS.md` など | `make apm` が生成する。作業メモは、Claude Code には `.claude/rules/`、Codex と Cursor には `AGENTS.md` で届く。Git 管理外（`.gitignore`） |

ほかのリポジトリからは、`apm.yml` の `dependencies.apm` に `akidon0000/Ajimi/.apm/skills/<名前>#<コミット>` と書いて取り込む。

### 命名の決まり

- 接頭辞（`wiki-`、`auto-`、`write-`）の違いと、新しいスキルの名前の付け方は [guideline.md](guideline.md) にある。
- 利用者が頼む作業そのものを表すスキルは、接頭辞を付けず、作業の名前にする。
- `auto-` は、作業の途中で他のスキルの手順から呼ばれ、利用者が直接呼ぶことを想定しないスキルに付ける（例: `auto-create-documentation`、`auto-create-pr`）。
- 旧い名前は残さない。名前を変えたら、[名前を変える](#名前を変える)の手順で、旧い名前の展開先と `apm.lock.yaml` の行を消す。

### スキルを足す・変える

1. `.apm/skills/<名前>/SKILL.md` を作るか、直す。
2. `make apm` を実行する（初回は `make setup`）。
3. `.claude/skills/<名前>/SKILL.md` と `.agents/skills/<名前>/SKILL.md` が生成されたことを確かめる。名前を変えたときは、旧い名前が残っていないことも確かめる。
4. `apm audit --ci` が通ることを確かめる。
5. `git status` で、コミットするファイルに想定外のものがないか確かめる。`apm.lock.yaml` が変わっていれば、一緒にコミットする。

作業メモを直すときも、2 と 4、5 は同じ。

### 名前を変える

`git mv` で `.apm/skills/` の名前を変えて `make apm` を実行すると、旧い名前の展開先と `apm.lock.yaml` の行は自動で消える（「stale ... cleaned」とログに出る）。

1. `git mv .apm/skills/<旧い名前> .apm/skills/<新しい名前>`
2. 旧い名前を参照している他のスキル・Docs を直す（`rg <旧い名前>` で洗い出す）。
3. `make apm` を実行する。
4. `rg '<旧い名前>' apm.lock.yaml` が何も返さず、`apm audit --ci` が通ることを確かめる。

`apm.lock.yaml` を消して `apm install` で作り直す方法は使わない。作り直すと、既存の展開先が「apm の管理外」として扱われる。

## 要確認

記録すべきか迷った判断と、確かめられなかった事実を箇条書きにする。確かめて決まったら、ADR か該当ページに移し、ここから消す。

いまは無い。
