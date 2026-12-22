# The board library. Plain `make` checks it: types, then the tests.

.PHONY: all deps check test build demo clean

all: check test

deps:
	@bun install

check: deps
	@bunx tsc --noEmit

test: deps
	@bun test

# dist/: one file a web app can import, with its types
build: deps
	@bun run build.ts

# A pretend app with a board in a panel, at http://localhost:8765/demo/
demo: build
	@echo "Open http://localhost:8765/demo/  (Ctrl+C stops it)"
	@python3 -m http.server 8765

clean:
	@rm -rf dist
