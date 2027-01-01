---
title: "PR のアプリは GitHub Actions で 1 回だけビルドし、ブラウザと Mac で同じものを使う"
status: Accepted
proposed: 2027-01-01
accepted: 2027-01-01
supersedes:
---

# PR のアプリは GitHub Actions で 1 回だけビルドし、ブラウザと Mac で同じものを使う

## Decision（決定事項）

**PR のアプリは GitHub Actions だけがビルドする。Session Manager は自分でビルドせず、GitHub に置かれた成果物（`ajimi-app`）を受け取って、ブラウザと Mac アプリの両方に渡す。**

- 30 秒ごとに、ワークフロー `ajimi.yml` の実行と成果物を見る。PR と同じリポジトリ、同じブランチ、同じコミットのものだけを使う。
- ビルドし直している間は、前のビルドを開ける。終わると入れ替わり、期限も延びる。
- GitHub の保存期限（14 日）が切れたら、受け取ったアプリも消す。
- PR のコメントに、期限を日本時間で書き、「ビルドし直す」を置く。開く先は GitHub Actions の画面にする。

ADR 0028 のうち、Session Manager が PR をビルドする部分を、この決定で置き換える。端末の割り当て、置く数の上限、閉じたら消すことは変わらない。

## Context（経緯・背景情報）

ブラウザ用は Session Manager の Mac が、Mac アプリの一覧用は GitHub Actions が（ADR 0038）、同じコミットを別々にビルドしていた。片方をビルドし直しても、もう片方は変わらない。期限も片方にしか無く、コメントで説明できなかった。

## Consideration（比較・検討内容）

| 案 | 判定 |
|----|------|
| 案1: 現状維持（2 か所でビルドする） | 不採用。「ビルドし直す」を押しても、両方は新しくならない |
| 案2: GitHub Actions に寄せる | 採用。ビルドが 1 つになり、Session Manager の Mac で PR のコードをビルドしなくて済む |
| 案3: Session Manager に寄せる | 不採用。ほかの人が使うのに、常に動く Mac が要る（ADR 0038 と逆になる） |

「ビルドし直す」の開く先は、ajimi のページにする案もあった。Session Manager が止まっていると使えず、GitHub App に Actions を書き換える権限も要るので、GitHub の画面にした。

## Consequences（影響・結果）

- ブラウザで試すリポジトリにも、`.github/workflows/ajimi.yml` が要る。`PR_DIR` と `PR_SCHEME` は無くし、ワークフローの `PROJECT_DIR` と `SCHEME` で指定する。
- GitHub App に Actions を読む権限が要る。前に作った App に権限が無い間は、その Mac の `gh` で読む。
- コンパイルのエラーは、コメントに出ない。GitHub Actions のログを開いて見る。
- ワークフローの対象にならない PR（このリポジトリでは `Apps/Sample` を変えない PR）には、コメントも Check Run も付かない。
- GitHub は、最初の実行から 30 日を過ぎるとビルドし直せない。そのときは、push するか PR を開き直す。
- Mac アプリに渡すときは、ブラウザから開いた場合だけ Session Manager を通る。GitHub にログインしていない人も開けるようにするため。中身は一覧から開くものと同じ。

## References（参考）

- [ADR 0028](0028-pr-previews.md)、[ADR 0029](0029-integrate-pr-previews-with-github-app.md)、[ADR 0032](0032-open-pr-builds-on-the-local-simulator.md)、[ADR 0038](0038-hand-over-pr-builds-through-github.md)
- [GitHub Docs: Re-running workflows and jobs](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs)
