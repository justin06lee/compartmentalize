# The board library. Plain `make` checks it: types, then the tests.

.PHONY: all deps check test build clean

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

clean:
	@rm -rf dist
