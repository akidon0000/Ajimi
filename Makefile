.PHONY: bootstrap setup apm install agent web run tunnel join app previews mac release-mac dev typecheck test test-agent test-mac check-docs check-translations sample smoke smoke-server

AGENT_BIN := Services/SimulatorAgent/.build/release/sim-agent
# どれかがビルド済みのものより新しければ、起動の前に作り直す。pull しただけで古いまま動かないようにする。
AGENT_SOURCES := Services/SimulatorAgent/Package.swift $(shell find Services/SimulatorAgent/Sources -type f -not -name '.*')
WEB_SOURCES := $(addprefix Apps/Web/,index.html package.json tsconfig.json vite.config.ts) pnpm-lock.yaml $(shell find Apps/Web/src Apps/Web/public Packages/Protocol/src -type f -not -name '.*')

# Node 24 と pnpm 10 を PATH の先頭に置く（mise か Homebrew の node@24。どちらも無ければ PATH のまま）。
TOOL_BINS := $(wildcard $(HOME)/.local/share/mise/installs/node/24.*/bin $(HOME)/.local/share/mise/installs/pnpm/10.* /opt/homebrew/opt/node@24/bin)
export PATH := $(subst $(eval) ,:,$(strip $(TOOL_BINS))):$(PATH)

# 新しい Mac を、動かせる状態にする（Xcode と iOS ランタイムの確認、cloudflared、Node、依存、ビルド）。手順は Docs/server/Setup.md。
bootstrap:
	Tools/bootstrap.sh

# apm のインストールと、スキルと作業メモの展開。
setup:
	brew install apm
	$(MAKE) apm

# スキルと作業メモを展開し直す。正本は .apm/、展開先（.claude/、AGENTS.md など）は git に入れない。
# AGENTS.md は Codex と Cursor が読む。Claude Code には .claude/rules/ で届くので、CLAUDE.md は作らない（ADR 0040）。
apm:
	apm install
	apm compile -t codex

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

# 外へ公開する。出てきた「参加 URL」を開いた人に、端末を 1 台ずつ割り当てる（同時に MAX_SESSIONS 台まで、既定 1）。
# 既定は Cloudflare のクイックトンネル（アカウント不要、URL は起動のたびに変わる）。
# URL を固定するには TUNNEL_TOKEN と PUBLIC_URL を渡す（名前付きトンネル。Docs/server/Publish.md）。
tunnel: $(AGENT_BIN) Apps/Web/dist/index.html
	TUNNEL=1 JOIN=1 caffeinate -dimsu node Services/SessionManager/src/main.ts

# この Mac の端末を、別の Mac で動いている受付（make tunnel）に貸し出す。例: make join URL=https://ios.example.com
# 載せる台数は、コアとメモリから決める。変えるときは DEVICES=2 を付ける。
join: $(AGENT_BIN)
	Tools/join.sh "$(URL)"

# GitHub のブランチの最新を取ってきてビルドし、端末に入れるアプリを切り替える。動いている受付は止めなくてよい。
# 初回: make app APP_REPO=owner/name APP_BRANCH=main APP_DIR=.   2 回目から: make app
app:
	@node Services/SessionManager/src/updateApp.ts

# 開いている PR のアプリを GitHub Actions から受け取り、/pr/<番号> でブラウザから試せるようにする（ADR 0028、0039）。
# 例: make previews PR_REPO=owner/name PR_COMMENT=1 PUBLIC_URL=https://mac-mini.example.ts.net:8447
previews: $(AGENT_BIN) Apps/Web/dist/index.html
	caffeinate -dimsu node Services/SessionManager/src/main.ts

# Mac アプリ（ajimi:// のリンクから、PR のアプリを手元の Simulator で開く。ADR 0032）をビルドする。
mac:
	Tools/build-mac.sh

# 配布用の Mac アプリを作る（署名、公証、zip）。手順は .apm/skills/wiki-git の「配布」。
release-mac:
	Tools/release-mac.sh

# Web クライアントの開発サーバー（Session Manager は別に `node Services/SessionManager/src/main.ts` で動かす）。
dev:
	pnpm --filter @wis/web dev

typecheck:
	pnpm -r typecheck

# 型とテスト。CI（.github/workflows/check.yml）も同じものを流す。
test: typecheck
	pnpm -r test

# sim-agent のテスト。Simulator は動かさない。
test-agent:
	cd Services/SimulatorAgent && /usr/bin/xcrun swift test

# Mac アプリのテスト。Xcode 27 が要る。Simulator は動かさない。
test-mac:
	cd Apps/Mac && /usr/bin/xcrun swift test

# 中身が変わらないと出力の時刻も変わらないことがあるので、touch する
$(AGENT_BIN): $(AGENT_SOURCES)
	$(MAKE) agent
	touch $@

Apps/Web/dist/index.html: $(WEB_SOURCES)
	$(MAKE) web
	touch $@

# 文書のリンクと ADR の参照、配る ajimi.yml のずれを調べる。
check-docs:
	Tools/check-docs.py

# Mac アプリの画面に、訳していない英語が残っていないかを調べる。
check-translations:
	Tools/check-translations.py

# 本物の Simulator で確かめる。CI（.github/workflows/simulator.yml）が毎週流す。
# smoke: 見本のアプリを読み取り、指で操作できる。使い捨ての端末を作り、終わると消す。
# smoke-server: ブラウザ用のサーバーから画面が届く。端末「WebIOSSim iPhone 17 Pro #91」を使う。
SAMPLE_BUILD := $(CURDIR)/Apps/Sample/.build
SAMPLE_APP := $(SAMPLE_BUILD)/Build/Products/Debug-iphonesimulator/Sample.app
sample:
	xcodebuild -quiet -project Apps/Sample/Sample.xcodeproj -scheme Sample -configuration Debug \
		-destination 'generic/platform=iOS Simulator' -derivedDataPath $(SAMPLE_BUILD) ARCHS=arm64 build

smoke: sample
	cd Apps/Mac && /usr/bin/xcrun swift build --product axsim-mcp
	Tools/smoke-simulator.py Apps/Mac/.build/debug/axsim-mcp $(SAMPLE_APP)

smoke-server: sample $(AGENT_BIN)
	Tools/smoke-server.sh $(SAMPLE_APP)
