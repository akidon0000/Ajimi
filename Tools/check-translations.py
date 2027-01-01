#!/usr/bin/env python3
"""Mac アプリの画面に出る英語の文言に、日本語の訳があるかを調べる。文言の一覧は、ビルドのときにコンパイラに書き出させる。"""
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

package = Path(__file__).resolve().parent.parent / "Apps/Mac"
catalog = json.loads((package / "Localizable.xcstrings").read_text())["strings"]
missing = {}
with tempfile.TemporaryDirectory() as folder:
    # 変わっていないファイルは書き出されないので、毎回、新しい場所に作る
    flags = ["-emit-localized-strings", "-emit-localized-strings-path", folder]
    command = ["/usr/bin/xcrun", "swift", "build", "--product", "Ajimi", "--scratch-path", f"{folder}/build"]
    build = subprocess.run(command + [a for f in flags for a in ("-Xswiftc", f)], cwd=package, capture_output=True, text=True)
    if build.returncode:
        sys.exit(build.stdout + build.stderr)
    files = list(Path(folder).glob("*.stringsdata"))
    if not files:
        sys.exit("文言が 1 つも書き出されなかった")
    for file in files:
        data = json.loads(file.read_text())
        for entry in (e for entries in data["tables"].values() for e in entries):
            key = entry["key"]
            item = catalog.get(key, {})
            words = re.sub(r"%(\d+\$)?(lld|ld|d|@|lf|f|\.\d+f)", "", key)
            if re.search("[ぁ-んァ-ヶ一-龠]", key) or not re.search("[A-Za-z]{2}", words):
                continue
            if item.get("shouldTranslate") is not False and "ja" not in item.get("localizations", {}):
                missing[key] = f"{Path(data['source']).name}:{entry['location']['startingLine']}"

for key, place in sorted(missing.items(), key=lambda m: m[1]):
    print(f"{place}: 訳が無い: {key}")
if missing:
    sys.exit("Apps/Mac/Localizable.xcstrings に日本語を足す。訳さない名前には \"shouldTranslate\": false を付ける")
print("翻訳: 漏れなし")
