# The iPhone and iPad app. Plain `make` builds it, signs it for the App Store
# and sends it to TestFlight, where the internal Team group gets it.
#
#   make             archive, upload, and hand the build to testers
#   make check       the UI test, on a simulator (screenshots in build/shots)
#   make sim         build for the simulator
#   make project     regenerate Compartmentalize.xcodeproj (XcodeGen)

DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR

# A failing xcodebuild fails the target, though its output goes through grep
# (make 3.81 has no .SHELLFLAGS, so the recipes say it themselves)
SHELL       := /bin/bash

BUILD        := build
ARCHIVE      := $(BUILD)/Compartmentalize.xcarchive
EXPORT       := $(BUILD)/export
BUILD_NUMBER := $(shell date +%Y%m%d%H%M)
TEAM         := 65UN46K6FA
KEY_ID       ?= Y688NH26RQ
ISSUER       ?= fd10fb1e-e9c4-4570-bda4-e93f2e10c8ff
KEY          ?= $(HOME)/.appstoreconnect/private_keys/AuthKey_$(KEY_ID).p8
AUTH         := -authenticationKeyPath $(KEY) -authenticationKeyID $(KEY_ID) -authenticationKeyIssuerID $(ISSUER)
SIMULATOR    ?= iPhone 17 Pro
PROFILE_NAME := Compartmentalize App Store

.PHONY: all testflight archive check sim project clean

all: testflight

project:
	@echo "== XcodeGen: Compartmentalize.xcodeproj"
	@xcodegen generate --quiet

sim: project
	@echo "== building for the simulator"
	@set -o pipefail; xcodebuild -project Compartmentalize.xcodeproj -scheme Compartmentalize -destination 'generic/platform=iOS Simulator' \
		-derivedDataPath $(BUILD) build 2>&1 | grep -E --line-buffered "error:|warning: .*SW|\*\* BUILD"

check: project
	@echo "== UI test on $(SIMULATOR) (screenshots in $(BUILD)/shots)"
	@rm -rf $(BUILD)/shots $(BUILD)/uitest.xcresult && mkdir -p $(BUILD)/shots
	@set -o pipefail; TEST_RUNNER_SW_SHOTS="$(abspath $(BUILD)/shots)" xcodebuild test -project Compartmentalize.xcodeproj -scheme Compartmentalize \
		-destination 'platform=iOS Simulator,name=$(SIMULATOR)' -derivedDataPath $(BUILD) -resultBundlePath $(BUILD)/uitest.xcresult 2>&1 \
		| grep -E --line-buffered "error:|Test Case|\*\* TEST"

# Signed with the Apple Distribution certificate and an App Store profile made
# through the API (the API key can't use Xcode's cloud signing)
archive: project
	@mkdir -p $(BUILD)
	@echo "== profile"
	@bun scripts/profile.ts > $(BUILD)/profile.txt
	@echo "== archiving build $(BUILD_NUMBER)"
	@rm -rf $(ARCHIVE)
	@set -o pipefail; xcodebuild archive -project Compartmentalize.xcodeproj -scheme Compartmentalize -configuration Release \
		-destination 'generic/platform=iOS' -archivePath $(ARCHIVE) -derivedDataPath $(BUILD) \
		CURRENT_PROJECT_VERSION=$(BUILD_NUMBER) DEVELOPMENT_TEAM=$(TEAM) CODE_SIGN_STYLE=Manual \
		CODE_SIGN_IDENTITY="$$(cut -f2 $(BUILD)/profile.txt)" PROVISIONING_PROFILE_SPECIFIER="$(PROFILE_NAME)" 2>&1 \
		| grep -E --line-buffered "error:|warning: .*SW|\*\* ARCHIVE"
	@test -d $(ARCHIVE)

testflight: archive
	@echo "== uploading build $(BUILD_NUMBER) to App Store Connect"
	@/usr/libexec/PlistBuddy -c "Clear dict" \
		-c "Add :method string app-store-connect" -c "Add :destination string upload" \
		-c "Add :teamID string $(TEAM)" -c "Add :signingStyle string manual" \
		-c "Add :signingCertificate string Apple Distribution" \
		-c "Add :provisioningProfiles dict" -c "Add :provisioningProfiles:dev.justin06lee.compartmentalize string $(PROFILE_NAME)" \
		-c "Add :manageAppVersionAndBuildNumber bool false" -c "Add :uploadSymbols bool true" \
		$(BUILD)/ExportOptions.plist > /dev/null 2>&1 || true
	@rm -rf $(EXPORT)
	@set -o pipefail; xcodebuild -exportArchive -archivePath $(ARCHIVE) -exportPath $(EXPORT) -exportOptionsPlist $(BUILD)/ExportOptions.plist \
		$(AUTH) 2>&1 | grep -E --line-buffered "error|Upload|EXPORT|uploaded|Progress"
	@echo "== waiting for App Store Connect to process it"
	@bun scripts/testflight.ts $(BUILD_NUMBER)

clean:
	rm -rf $(BUILD) Compartmentalize.xcodeproj
