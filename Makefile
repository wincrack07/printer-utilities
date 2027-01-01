XCODEGEN ?= /opt/homebrew/bin/xcodegen
BUILD_DIR := $(CURDIR)/build
PRODUCTS := $(BUILD_DIR)/DerivedData/Build/Products/Release

.PHONY: test build apps
test:
	swift test

build:
	$(XCODEGEN) generate
	xcodebuild -project PrinterUtilities.xcodeproj -scheme Utilities \
	  -configuration Release -destination 'generic/platform=macOS' \
	  -derivedDataPath "$(BUILD_DIR)/DerivedData" build

APP := Printer Utilities

# Copies the app to build/ and fails unless it passes a strict signature check, is
# universal (arm64 and x86_64) and carries no get-task-allow entitlement. Bundles left by
# earlier versions are removed, so build/ holds only this app.
apps: build
	@set -e; for old in "G80 Utility" "POS Printer Test"; do rm -rf "$(BUILD_DIR)/$$old.app"; done; \
	rm -rf "$(BUILD_DIR)"/G80-previous-*.app; \
	rm -rf "$(BUILD_DIR)/$(APP).app"; \
	/usr/bin/ditto "$(PRODUCTS)/$(APP).app" "$(BUILD_DIR)/$(APP).app"; \
	app="$(BUILD_DIR)/$(APP).app"; \
	/usr/bin/codesign --verify --strict "$$app"; \
	archs=$$(/usr/bin/lipo -archs "$$app/Contents/MacOS/$(APP)"); \
	for arch in arm64 x86_64; do \
	  case " $$archs " in *" $$arch "*) ;; *) echo "error: $$arch missing (found: $$archs)" >&2; exit 1;; esac; \
	done; \
	if /usr/bin/codesign -d --entitlements - "$$app" 2>/dev/null | grep -q get-task-allow; then \
	  echo "error: get-task-allow entitlement present" >&2; exit 1; \
	fi; \
	echo "$$app ($$archs)"
