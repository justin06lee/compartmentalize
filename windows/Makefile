# The Windows app. Plain `make` checks it and builds it; the installer itself
# is built (and the app run) on a real Windows machine by GitHub Actions:
# .github/workflows/windows.yml.

.PHONY: all deps test e2e build start installer clean

all: test e2e

deps:
	@bun install
	@cd ../lib && bun install
	@test -d node_modules/electron/dist || node node_modules/electron/install.js

build: deps
	@bun run build.ts

# The board, its file format and the tools, without a window: they live in
# ../lib, which this app is built on
test: deps
	@cd ../lib && bun test

# The app itself, driven by the mouse and keyboard; nothing appears on screen
e2e: build
	@COMPARTMENT_UNSEEN=1 bunx playwright test

start: build
	@bunx electron .

# Only on Windows (or let the workflow do it)
installer: build
	@bunx electron-builder --win --x64 --publish never

clean:
	@rm -rf dist release test-results
