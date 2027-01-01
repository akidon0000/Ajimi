---
title: "Agent Skills と作業メモを apm で管理し、正本を .apm/ に置く"
status: Accepted
proposed: 2027-01-01
accepted: 2027-01-01
supersedes: 0001
---

# Agent Skills と作業メモを apm で管理し、正本を .apm/ に置く

## Decision（決定事項）

> **スキルの正本は `.apm/skills/<名前>/`、作業メモの正本は `.apm/instructions/ajimi.instructions.md` に置き、`make apm` で各エージェントの置き場に展開する。展開先は git に入れない。** 手で書いていた `CLAUDE.md` はやめる。

作業メモは次のファイルで届ける。

| エージェント | 読むファイル | 作るコマンド |
|---|---|---|
| Claude Code | `.claude/rules/ajimi.md` | `apm install` |
| Codex、Cursor | `AGENTS.md` | `apm compile -t codex` |

`make apm` は、この 2 つのコマンドを続けて流す。`apm install` は `.cursor/rules/ajimi.mdc` も作るが、常に読む指定（`alwaysApply`）が付かないので、Cursor には `AGENTS.md` で届ける。

## Context（経緯・背景情報）

ADR 0001 では、スキルだけを apm で管理し、`CLAUDE.md` は手で書いて git に入れていた。Codex は `CLAUDE.md` を読まないので、作業メモが Codex に届かなかった。正本の場所も、スキルは `.apm/`、メモは直下と分かれていた。

## Consideration（比較・検討内容）

| 案 | 概要 | 判定 |
|----|------|------|
| 案1: 現状維持（`CLAUDE.md` を手で書き、git に入れる） | clone した直後から Claude Code が読めるが、Codex に届かない | 不採用 |
| 案2: `apm compile` で `CLAUDE.md` と `AGENTS.md` の両方を作る | apm の標準の形だが、`CLAUDE.md` が `AGENTS.md` を取り込むので、Claude Code は `.claude/rules/` と合わせて同じメモを 2 回読む | 不採用 |
| 案3: `.claude/rules/` と `AGENTS.md` だけを作る | Claude Code と Codex に 1 回ずつ届く | 採用 |

## Consequences（結果）

- Claude Code、Cursor、Codex が同じ作業メモを読む。
- clone した直後は、`make setup` を流すまでメモもスキルも読まれない。
- メモを直したら `make apm` を流す必要がある。手順は `wiki-repo` の「スキルを足す・変える」。
- 作業メモに `applyTo` を書くと、Claude Code では対象のファイルを開くまで読まれない。`applyTo` は書かない。`apm compile` は「No 'applyTo' pattern」と警告するが、そのままでよい。

## References（参照）

- 関連 ADR: 0001（置き換え）、0002
