.PHONY: bootstrap setup install agent web run tunnel dev typecheck

AGENT_BIN := Services/SimulatorAgent/.build/release/sim-agent

# Node 24 と pnpm 10 を PATH の先頭に置く（mise か Homebrew の node@24。どちらも無ければ PATH のまま）。
TOOL_BINS := $(wildcard $(HOME)/.local/share/mise/installs/node/24.*/bin $(HOME)/.local/share/mise/installs/pnpm/10.* /opt/homebrew/opt/node@24/bin)
export PATH := $(subst $(eval) ,:,$(strip $(TOOL_BINS))):$(PATH)

# 新しい Mac を、動かせる状態にする（Xcode と iOS ランタイムの確認、cloudflared、Node、依存、ビルド）。手順は Docs/Setup.md。
bootstrap:
	Tools/bootstrap.sh

# apm のインストールと、Agent Skills の展開。スキルの正本は .apm/skills/、展開先（.claude/skills/ など）は git に入れない。
setup:
	brew install apm
	apm install

# 依存（Node）を入れる。Node 24 と pnpm 10 が要る（.mise.toml）。
install:
	pnpm install

# Simulator Agent（Swift）をビルドする。Xcode の swift を使う（swiftly などの別の toolchain だと SDK が合わない）。
agent:
	cd Services/SimulatorAgent && /usr/bin/xcrun swift build -c release

# Web クライアントをビルドする。
web:
	pnpm --filter @wis/web build

# ローカルで動かす。セッションを 1 つ作って、デモ URL を出す。スリープさせない。
# 例: make run BUNDLE_ID=com.example.app  /  make run APP_PATH=/path/to/MyApp.app
run: $(AGENT_BIN) Apps/Web/dist/index.html
	AUTO_SESSION=1 caffeinate -dimsu node Services/SessionManager/src/main.ts

# 外へ公開する（Cloudflare のクイックトンネル。アカウント不要）。出てきた URL を開けば、別のネットワークからも操作できる。
tunnel: $(AGENT_BIN) Apps/Web/dist/index.html
	TUNNEL=1 AUTO_SESSION=1 caffeinate -dimsu node Services/SessionManager/src/main.ts

# Web クライアントの開発サーバー（Session Manager は別に `node Services/SessionManager/src/main.ts` で動かす）。
dev:
	pnpm --filter @wis/web dev

typecheck:
	pnpm -r typecheck

$(AGENT_BIN):
	$(MAKE) agent

Apps/Web/dist/index.html:
	$(MAKE) web
