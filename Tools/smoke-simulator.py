#!/usr/bin/env python3
"""本物の Simulator で、見本のアプリを読み取り、指で操作できることを確かめる。

Ajimi は Apple が公開していない仕組みで、画面の読み取りと指の操作をしている。Xcode が変わると黙って壊れるので、
CI（.github/workflows/simulator.yml）で毎週流す。手元では make smoke。

    Tools/smoke-simulator.py <axsim-mcp のパス> <Sample.app のパス>
"""
import json
import plistlib
import subprocess
import sys
import time
from pathlib import Path

mcp_path, app_path = sys.argv[1:3]
bundle_id = plistlib.loads((Path(app_path) / "Info.plist").read_bytes())["CFBundleIdentifier"]


def simctl(*args, check=True):
    return subprocess.run(["xcrun", "simctl", *args], check=check, capture_output=True, text=True, timeout=600).stdout


def create_device():
    """使い捨ての端末を、一番新しい iOS で作る。画面が 2 つある iPhone Duo は避ける"""
    runtimes = json.loads(simctl("list", "runtimes", "--json"))["runtimes"]
    runtimes = [r for r in runtimes if r["isAvailable"] and r["identifier"].split(".")[-1].startswith("iOS")]
    for runtime in sorted(runtimes, key=lambda r: [int(n) for n in r["version"].split(".")], reverse=True):
        for kind in runtime["supportedDeviceTypes"]:
            if kind["productFamily"] == "iPhone" and "Duo" not in kind["name"]:
                print(f"端末: {kind['name']}（iOS {runtime['version']}）", flush=True)
                return simctl("create", "Ajimi Smoke", kind["identifier"], runtime["identifier"]).strip()
    sys.exit("使える iPhone の Simulator が無い")


class MCP:
    def __init__(self):
        self.process = subprocess.Popen([mcp_path], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.count = 0

    def call(self, name, **arguments):
        self.count += 1
        message = {"jsonrpc": "2.0", "id": self.count, "method": "tools/call", "params": {"name": name, "arguments": arguments}}
        self.process.stdin.write(json.dumps(message) + "\n")
        self.process.stdin.flush()
        result = json.loads(self.process.stdout.readline())["result"]
        text = result["content"][0].get("text", "")
        if result["isError"]:
            raise RuntimeError(f"{name}: {text}")
        return text


def wait_for(what, find, seconds=180):
    """画面が出るまで待つ。起動した直後は読めないことがあるので、失敗も待ってやり直す"""
    last, limit = None, time.time() + seconds
    while time.time() < limit:
        try:
            last = find()
            if last:
                print(f"OK: {what}", flush=True)
                return last
        except RuntimeError as error:
            last = error
        time.sleep(2)
    sys.exit(f"だめ: {what}（最後の結果: {last}）")


udid = create_device()
mcp = MCP()
try:
    simctl("bootstatus", udid, "-b")
    simctl("install", udid, app_path)
    simctl("launch", udid, bundle_id)

    def stop(label):
        stops = json.loads(mcp.call("get_voiceover_order", udid=udid))["stops"]
        return next((s for s in stops if s.get("label") == label), None)

    button = wait_for("読み上げ順に「Sign In」がある", lambda: stop("Sign In"))
    if "ボタン" not in button["speech"] and "Button" not in button["speech"]:
        sys.exit(f"だめ: ボタンと読み上げていない: {button}")

    x, y, width, height = button["frame"]
    mcp.call("tap", udid=udid, x=x + width / 2, y=y + height / 2)
    wait_for("指で押すと、次の画面に進む", lambda: stop("Sign Out"), seconds=30)
finally:
    mcp.process.terminate()
    simctl("shutdown", udid, check=False)
    simctl("delete", udid, check=False)
