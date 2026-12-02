# Compartmentalize — build, install and launch the macOS app.
#
#   make          build → install to /Applications → launch
#   make build    build build/Compartmentalize.app only
#   make install  copy the app to /Applications and link the CLI launcher
#   make update   quit the running app, remove the old one, rebuild, reinstall, relaunch

APP        := Compartmentalize
BUNDLE_ID  := com.justin06lee.compartmentalize
VERSION    := 0.6.2
MIN_MACOS  := 13.0
ARCHS      := -arch arm64 -arch x86_64

# Command Line Tools can't run ibtool; use the full Xcode when it's installed
# but not selected with xcode-select.
ifeq ($(origin DEVELOPER_DIR),undefined)
  ifneq ($(wildcard /Applications/Xcode.app/Contents/Developer),)
    export DEVELOPER_DIR := /Applications/Xcode.app/Contents/Developer
  endif
endif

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
CFLAGS     := $(ARCHS) -mmacosx-version-min=$(MIN_MACOS) -fno-objc-arc -O2 -g \
              -DAPPSTORE -include Sources/Paintbrush_Prefix.pch -ISources \
              -Wno-deprecated-declarations -Wno-objc-missing-super-calls
LDFLAGS    := $(ARCHS) -mmacosx-version-min=$(MIN_MACOS) \
              -framework Cocoa -framework QuartzCore -framework Security -framework UniformTypeIdentifiers

.PHONY: all build install update launch quit clean selftest

all: build quit install launch

build: $(CONTENTS)/MacOS/$(APP) $(NIBS) resources
	@codesign --force --sign - $(APPDIR) >/dev/null 2>&1
	@echo "built $(APPDIR)"

$(OBJDIR)/%.o: Sources/%.m Sources/*.h | $(OBJDIR)
	@echo "  cc   $<"
	@$(CC) $(CFLAGS) -c $< -o $@

$(CONTENTS)/MacOS/$(APP): $(OBJECTS)
	@mkdir -p $(dir $@)
	@echo "  link $(APP)"
	@$(CC) $(LDFLAGS) $(OBJECTS) -o $@

$(RES)/English.lproj/%.nib: Resources/English.lproj/%.xib
	@mkdir -p $(dir $@)
	@echo "  nib  $(notdir $<)"
	@xcrun ibtool --errors --minimum-deployment-target $(MIN_MACOS) \
		--compile $@ $< > $(BUILD)/ibtool.log 2>&1 || (cat $(BUILD)/ibtool.log; exit 1)

.PHONY: resources
resources:
	@mkdir -p $(RES)/English.lproj
	@cp Resources/*.png Resources/*.icns COPYING.txt $(RES)/
	@cp Resources/English.lproj/*.strings $(RES)/English.lproj/
	@sed 's/__VERSION__/$(VERSION)/g' Resources/Info.plist > $(CONTENTS)/Info.plist
	@printf 'APPL????' > $(CONTENTS)/PkgInfo

$(OBJDIR):
	@mkdir -p $@

install: build
	@rm -rf /Applications/$(APP).app
	@cp -R $(APPDIR) /Applications/
	@mkdir -p $(BIN_DIR)
	@printf '#!/bin/sh\nexec open -a "/Applications/$(APP).app" "$$@"\n' > $(BIN_DIR)/compartmentalize
	@chmod +x $(BIN_DIR)/compartmentalize
	@/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/$(APP).app
	@echo "installed /Applications/$(APP).app (run: compartmentalize [file])"

quit:
	-@osascript -e 'if application id "$(BUNDLE_ID)" is running then tell application id "$(BUNDLE_ID)" to quit' >/dev/null 2>&1 || true
	-@pkill -x $(APP) 2>/dev/null || true

launch:
	@open /Applications/$(APP).app

update: quit
	@rm -rf /Applications/$(APP).app $(APPDIR)
	@$(MAKE) --no-print-directory build install launch

# Internal: drive a hidden window through drawing, dreaming, diving, panning,
# undo and save/reopen; screenshots land in build/selftest/out
SELFTEST_APP := $(BUILD)/selftest/$(APP).app
selftest: build
	@rm -rf $(BUILD)/selftest && mkdir -p $(BUILD)/selftest
	@cp -R $(APPDIR) $(SELFTEST_APP)
	@$(CC) $(CFLAGS) -c Tests/SWSelfTest.m -o $(OBJDIR)/SWSelfTest.o
	@$(CC) $(LDFLAGS) $(OBJECTS) $(OBJDIR)/SWSelfTest.o -o $(SELFTEST_APP)/Contents/MacOS/$(APP)
	@codesign --force --sign - $(SELFTEST_APP) >/dev/null 2>&1
	@SELFTEST_OUT=$(abspath $(BUILD)/selftest/out) $(SELFTEST_APP)/Contents/MacOS/$(APP) \
		-Appearance 1 -KeepToolsVisible NO -ApplePersistenceIgnoreState YES

clean:
	@rm -rf $(BUILD)
