# Compartmentalize — build, install and launch the macOS app.
#
#   make          build → install to /Applications → launch
#   make build    build build/Compartmentalize.app only (signed & notarized)
#   make dmg      build/Compartmentalize.dmg: the app and an Applications folder to drag it to
#   make install  copy the app to /Applications and link the CLI launcher
#   make update   quit the running app, remove the old one, rebuild, reinstall, relaunch

APP        := Compartmentalize
BUNDLE_ID  := dev.justin06lee.compartmentalize
VERSION    := 0.13.0
MIN_MACOS  := 13.0
# The website the app signs in to and keeps cloud boards on
SYNC_SERVER ?= https://compartmentalize.vercel.app
ARCHS      := -arch arm64 -arch x86_64

# Command Line Tools can't run ibtool; use the full Xcode when it's installed
# but not selected with xcode-select.
ifeq ($(origin DEVELOPER_DIR),undefined)
  ifneq ($(wildcard /Applications/Xcode.app/Contents/Developer),)
    export DEVELOPER_DIR := /Applications/Xcode.app/Contents/Developer
  endif
endif

TEAM_ID    ?= $(shell security find-identity -v -p codesigning 2>/dev/null | sed -nE 's/.*"Developer ID Application: .* \(([A-Z0-9]{10})\)".*/\1/p' | head -1)
SIGN_ID    ?= $(shell security find-identity -v -p codesigning 2>/dev/null | awk '/"Developer ID Application: .*\($(TEAM_ID)\)"/ { print $$2; exit }')
NOTARIZE   ?= 1
SIGN       ?=

BUILD      := build
OBJDIR     := $(BUILD)/obj
APPDIR     := $(BUILD)/$(APP).app
CONTENTS   := $(APPDIR)/Contents
RES        := $(CONTENTS)/Resources
BIN_DIR    := $(HOME)/.local/bin

SOURCES    := $(wildcard Sources/*.m)
OBJECTS    := $(patsubst Sources/%.m,$(OBJDIR)/%.o,$(SOURCES))
XIBS       := $(wildcard Resources/English.lproj/*.xib)
NIBS       := $(patsubst Resources/English.lproj/%.xib,$(RES)/English.lproj/%.nib,$(XIBS))

CC         := xcrun clang
CFLAGS     := $(ARCHS) -mmacosx-version-min=$(MIN_MACOS) -fno-objc-arc -O2 \
              -DAPPSTORE -include Sources/Paintbrush_Prefix.pch -ISources \
              -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations
LDFLAGS    := $(ARCHS) -mmacosx-version-min=$(MIN_MACOS) \
              -framework Cocoa -framework QuartzCore -framework UniformTypeIdentifiers \
              -framework Network -framework Security -framework SystemConfiguration \
              -framework AuthenticationServices -framework CoreImage -lz -lcompression

.PHONY: all build dmg app-unsigned resources install _install update launch quit clean selftest selftest-app cloudtest web-download deploy-web ios windows lib

all:
	@$(MAKE) --no-print-directory build
	@$(MAKE) --no-print-directory quit
	@$(MAKE) --no-print-directory _install
	@$(MAKE) --no-print-directory launch

app-unsigned: $(CONTENTS)/MacOS/$(APP) $(NIBS) resources
	@for nib in $(RES)/English.lproj/*.nib; do \
		[ -e "$$nib" ] || continue; \
		base=$$(basename "$$nib" .nib); \
		[ -f "Resources/English.lproj/$$base.xib" ] || rm -rf "$$nib"; \
	done

build: app-unsigned
ifeq ($(SIGN),adhoc)
	@codesign --force --sign - $(APPDIR)
else
	@if [ -z "$(SIGN_ID)" ]; then \
		echo "error: no Developer ID Application signing identity found (pass SIGN=adhoc for local ad-hoc signing)" >&2; \
		exit 1; \
	fi
	@codesign --force --options runtime --timestamp --sign "$(SIGN_ID)" $(APPDIR)
  ifeq ($(NOTARIZE),1)
	@echo "  notarize $(APPDIR)"
	@rm -f $(BUILD)/$(APP).zip
	@ditto -c -k --keepParent $(APPDIR) $(BUILD)/$(APP).zip
	@xcrun notarytool submit $(BUILD)/$(APP).zip --keychain-profile justin06lee --wait
	@xcrun stapler staple $(APPDIR)
	@rm -f $(BUILD)/$(APP).zip
  endif
endif
	@echo "built $(APPDIR)"

# The disk image people download: open it, drag the app onto Applications.
# Laid out by dmgbuild (through uvx, so there's nothing to install), then
# signed, notarized and stapled like the app inside it.
DMG := $(BUILD)/$(APP).dmg
dmg:
	@test -d $(APPDIR) || $(MAKE) --no-print-directory build
	@rm -f $(DMG)
	@echo "  dmg  $(DMG)"
	@uvx --quiet dmgbuild -s Resources/dmg.py -D app=$(APPDIR) -D icns=$(notdir $(firstword $(wildcard Resources/*.icns))) "$(APP)" $(DMG)
ifneq ($(SIGN),adhoc)
	@codesign --force --timestamp --sign "$(SIGN_ID)" $(DMG)
  ifeq ($(NOTARIZE),1)
	@echo "  notarize $(DMG)"
	@xcrun notarytool submit $(DMG) --keychain-profile justin06lee --wait
	@xcrun stapler staple $(DMG)
  endif
endif
	@echo "built $(DMG)"

$(OBJDIR)/%.o: Sources/%.m Sources/*.h Sources/Paintbrush_Prefix.pch Makefile | $(OBJDIR)
	@echo "  cc   $<"
	@$(CC) $(CFLAGS) -c $< -o $@

$(CONTENTS)/MacOS/$(APP): $(OBJECTS)
	@mkdir -p $(dir $@)
	@echo "  link $(APP)"
	@$(CC) $(LDFLAGS) $(OBJECTS) -o $@

$(RES)/English.lproj/%.nib: Resources/English.lproj/%.xib
	@mkdir -p $(dir $@)
	@echo "  nib  $(notdir $<)"
	@if ! xcrun ibtool --errors --warnings --minimum-deployment-target $(MIN_MACOS) \
		--compile $@ $< > $@.log 2>&1; then \
		cat $@.log; rm -f $@.log; exit 1; \
	fi; rm -f $@.log

resources:
	@mkdir -p $(RES)/English.lproj
	@rm -f $(RES)/*.png $(RES)/*.icns $(RES)/English.lproj/*.strings
	@cp Resources/*.png Resources/*.icns Resources/LICENSE-Lucide.txt COPYING.txt $(RES)/
	@cp Resources/English.lproj/*.strings $(RES)/English.lproj/
	@sed -e 's/__VERSION__/$(VERSION)/g' -e 's/__MIN_MACOS__/$(MIN_MACOS)/g' -e 's|__SYNC_SERVER__|$(SYNC_SERVER)|g' \
		Resources/Info.plist > $(CONTENTS)/Info.plist
	@printf 'APPL????' > $(CONTENTS)/PkgInfo

$(OBJDIR):
	@mkdir -p $@

_install:
	@rm -rf /Applications/$(APP).app
	@cp -R $(APPDIR) /Applications/
	@mkdir -p $(BIN_DIR)
	@printf '#!/bin/sh\nexec open -a "/Applications/$(APP).app" "$$@"\n' > $(BIN_DIR)/compartmentalize
	@chmod +x $(BIN_DIR)/compartmentalize
	@/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/$(APP).app || true
	@echo "installed /Applications/$(APP).app (run: compartmentalize [file])"

install: build
	@$(MAKE) --no-print-directory _install

quit:
	-@osascript -e 'if application id "$(BUNDLE_ID)" is running then tell application id "$(BUNDLE_ID)" to quit' >/dev/null 2>&1 || true
	@for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do \
		pgrep -x $(APP) >/dev/null 2>&1 || break; \
		sleep 0.2; \
	done
	-@pkill -x $(APP) 2>/dev/null || true

launch:
	@open /Applications/$(APP).app

update:
	@$(MAKE) --no-print-directory quit
	@rm -rf /Applications/$(APP).app $(APPDIR) $(OBJDIR)
	@$(MAKE) --no-print-directory build
	@$(MAKE) --no-print-directory _install
	@$(MAKE) --no-print-directory launch

# Internal: drive a hidden window through drawing, dreaming, diving, panning,
# undo and save/reopen; screenshots land in build/selftest/out
SELFTEST_APP := $(BUILD)/selftest/$(APP).app
selftest: selftest-app
	@SELFTEST_OUT="$(abspath $(BUILD)/selftest/out)" $(SELFTEST_APP)/Contents/MacOS/$(APP) \
		-Appearance 1 -KeepToolsVisible NO -SelectionLasso NO -ApplePersistenceIgnoreState YES

# The test copy of the app, built and not run (ios/'s make linkcheck runs it as
# the Mac a simulated phone is linked to)
selftest-app: app-unsigned
	@rm -rf $(BUILD)/selftest && mkdir -p $(BUILD)/selftest
	@cp -R $(APPDIR) $(SELFTEST_APP)
	@sed -i '' 's|<string>$(BUNDLE_ID)</string>|<string>$(BUNDLE_ID).selftest</string>|' \
		$(SELFTEST_APP)/Contents/Info.plist
	@$(CC) $(CFLAGS) -c Tests/SWSelfTest.m -o $(OBJDIR)/SWSelfTest.o
	@$(CC) $(LDFLAGS) $(OBJECTS) $(OBJDIR)/SWSelfTest.o -o $(SELFTEST_APP)/Contents/MacOS/$(APP)
	@codesign --force --sign - $(SELFTEST_APP)

# The website: the signed, notarized app as its download (not kept in git),
# then a production deploy to the personal Vercel account (never a team one)
VERCEL ?= $(HOME)/.bun/bin/vercel --global-config $(HOME)/.config/vercel-personal
web-download:
	@test -d $(APPDIR) || $(MAKE) --no-print-directory build
	@mkdir -p web/public/download
	@rm -f web/public/download/$(APP).zip web/public/download/$(APP).dmg
	@ditto -c -k --keepParent $(APPDIR) web/public/download/$(APP).zip
	@test $(DMG) -nt $(CONTENTS)/Info.plist || $(MAKE) --no-print-directory dmg
	@cp $(DMG) web/public/download/$(APP).dmg
	@echo "web download: web/public/download/$(APP).dmg (and the .zip older links point at)"

deploy-web: web-download
	@cd web && $(VERCEL) deploy --prod

# Cloud boards end to end against a throwaway local server and database
cloudtest:
	@web/scripts/cloudtest.sh

# The iPhone and iPad app, to TestFlight (see ios/Makefile)
ios:
	@$(MAKE) --no-print-directory -C ios

# The Windows app: its tests here; its installer comes from GitHub Actions
windows:
	@$(MAKE) --no-print-directory -C windows

# The board library (lib/): types and tests
lib:
	@$(MAKE) --no-print-directory -C lib

clean:
	@rm -rf $(BUILD)
