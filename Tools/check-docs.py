#!/usr/bin/env python3
"""文書のずれを調べる。リンク切れ、無い ADR への参照、ADR の一覧の漏れ、配る ajimi.yml と自分で使う ajimi.yml の違い。"""
import re
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
tracked = [root / f for f in subprocess.run(["git", "ls-files"], cwd=root, capture_output=True, text=True, check=True).stdout.splitlines()]
tracked = [f for f in tracked if f.is_file()]
problems = []

for file in (f for f in tracked if f.suffix == ".md"):
    text = re.sub(r"```.*?```", "", file.read_text(), flags=re.S)
    for match in re.finditer(r'\]\(([^)\s]+)\)|src="([^"]+)"', text):
        link = (match[1] or match[2]).split("#")[0]
        # {{…}} や <名前> は、雛形の書き換える所
        if not link or re.match(r"[a-z]+:", link) or re.search(r"[<{]", link):
            continue
        if not (file.parent / link).exists():
            problems.append(f"{file.relative_to(root)}: リンク先が無い: {link}")

adrs = {f.name[:4]: f for f in (root / "Docs/adr").glob("*/0*.md")}
index = (root / "Docs/adr/README.md").read_text()
for number, file in adrs.items():
    if f"{file.parent.name}/{file.name}" not in index:
        problems.append(f"Docs/adr/README.md: 一覧に ADR {number} が無い")

for file in tracked:
    # 0041 は、消した ADR の番号を並べている
    if file.suffix not in {".md", ".ts", ".tsx", ".swift", ".h", ".m", ".sh", ".py", ".css", ".yml", ""} or file.name.startswith("0041-"):
        continue
    for number, line in enumerate(file.read_text(errors="ignore").splitlines(), 1):
        # 別のリポジトリ（ax-simulator）の ADR は除く
        if re.search(r"ax-?simulator", line, re.I):
            continue
        for found in re.findall(r"ADR (\d{4})", line):
            if found not in adrs:
                problems.append(f"{file.relative_to(root)}:{number}: ADR {found} は無い")


def workflow(path):
    """説明と、対象の指定を除いた中身"""
    lines = [line for line in (root / path).read_text().splitlines() if not line.strip().startswith("#")]
    return [line for line in lines if not re.match(r"\s*(paths|PROJECT_DIR):", line)]


if workflow("Tools/ajimi-workflow.yml") != workflow(".github/workflows/ajimi.yml"):
    problems.append("Tools/ajimi-workflow.yml と .github/workflows/ajimi.yml の中身が違う。配るものと、自分で試しているものをそろえる")

print("\n".join(problems) or "文書: 問題なし")
sys.exit(bool(problems))
