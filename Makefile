SHELL := /bin/sh

MACOS_MIN := 13.0
RUST_TARGET := aarch64-apple-darwin
BUILD := $(CURDIR)/build
RUST_BUILD := $(BUILD)/cargo
LIB := $(RUST_BUILD)/$(RUST_TARGET)/release/libborno_ffi.a
APP := $(BUILD)/Borno.app
APP_BIN := $(APP)/Contents/MacOS/Borno
GUIDE_APP := $(BUILD)/Borno Guide.app
GUIDE_BIN := $(GUIDE_APP)/Contents/MacOS/BornoGuide
ICONS := $(BUILD)/icons
PACK := data/bn/borno-bn-v1.tsv
BORNOMALA := data/fonts/bornomala
NOTICES := $(APP)/Contents/Resources/Notices
AVRO_SOURCE := $(NOTICES)/Avro/corresponding-source
SMOKE_APP := $(BUILD)/smoke/BornoSmoke.app
SMOKE_BIN := $(SMOKE_APP)/Contents/MacOS/Borno
SMOKE_ID := org.borno.inputmethod.Borno.Smoke
# Optional release-only mapping is passed by tools/release_preflight.py.
SWIFT_REMAP_FLAGS := $(if $(BORNO_REMAP_SOURCE),-Xfrontend -file-prefix-map -Xfrontend "$(BORNO_REMAP_SOURCE)=/borno/source" \
	-Xfrontend -file-prefix-map -Xfrontend "$(BUILD)=/borno/build" -Xfrontend -file-compilation-dir -Xfrontend /borno/source)
SWIFT_COMMON := -sdk "$(shell xcrun --sdk macosx --show-sdk-path)" -target arm64-apple-macos$(MACOS_MIN) \
	-module-cache-path "$(BUILD)/swift-cache" -I "$(CURDIR)/include" -warnings-as-errors -O $(SWIFT_REMAP_FLAGS)
FRAMEWORKS := -framework AppKit -framework Carbon -framework InputMethodKit
SHARED := macos/InputMethod/BornoLayout.swift macos/InputMethod/BornoBridge.swift macos/InputMethod/BornoTypography.swift
GUIDE := macos/Guide/BornoGuideData.swift macos/Guide/BornoGuideView.swift macos/Guide/BornoGuideWindows.swift
CONTROLLER := $(SHARED) $(GUIDE) macos/InputMethod/InputController.swift macos/InputMethod/BornoCandidates.swift macos/InputMethod/BornoEmoji.swift macos/InputMethod/BornoDiagnostics.swift macos/InputMethod/BornoPreferences.swift
CARGO_FLAGS := --locked --offline --target-dir "$(RUST_BUILD)"

.PHONY: all app core-test fingerprint verify ffi-test controller-test typography-test smoke lint bench-bridge icons pack-check resources package-local verify-headless headless-native guide guide-test release-preflight release-package-beta release-stage-public-beta release-preflight-test
all: app guide
app: icons pack-check resources
	test "$$(uname -m)" = arm64
	mkdir -p "$(APP)/Contents/MacOS" "$(BUILD)/swift-cache"
	MACOSX_DEPLOYMENT_TARGET=$(MACOS_MIN) cargo build $(CARGO_FLAGS) --target $(RUST_TARGET) --release -p borno-ffi
	xcrun swiftc $(SWIFT_COMMON) -module-name Borno $(CONTROLLER) macos/InputMethod/main.swift "$(LIB)" $(FRAMEWORKS) -o "$(APP_BIN)"
	@if test -n "$(BORNO_REMAP_SOURCE)"; then xcrun strip -S "$(APP_BIN)"; fi
	mkdir -p "$(APP)/Contents/Resources"
	cp "$(ICONS)/Borno.icns" "$(ICONS)/BornoMenu.tiff" "$(APP)/Contents/Resources/"
	cp macos/Info.plist "$(APP)/Contents/Info.plist"
	plutil -lint "$(APP)/Contents/Info.plist"
	codesign --force --sign - "$(APP)"
	codesign --verify --strict "$(APP)"
	@test "$$(lipo -archs "$(APP_BIN)")" = arm64
	@echo "Native build: $(APP)"

guide: app
	mkdir -p "$(GUIDE_APP)/Contents/MacOS" "$(GUIDE_APP)/Contents/Resources"
	xcrun swiftc $(SWIFT_COMMON) -module-name BornoGuide $(SHARED) $(GUIDE) macos/Guide/main.swift "$(LIB)" -framework AppKit -o "$(GUIDE_BIN)"
	@if test -n "$(BORNO_REMAP_SOURCE)"; then xcrun strip -S "$(GUIDE_BIN)"; fi
	cp "$(ICONS)/Borno.icns" "$(GUIDE_APP)/Contents/Resources/"
	ditto "$(NOTICES)" "$(GUIDE_APP)/Contents/Resources/Notices"
	ditto "$(APP)/Contents/Resources/Fonts/Bornomala" "$(GUIDE_APP)/Contents/Resources/Fonts/Bornomala"
	cp macos/Guide/Info.plist "$(GUIDE_APP)/Contents/Info.plist"
	plutil -lint "$(GUIDE_APP)/Contents/Info.plist"
	codesign --force --sign - "$(GUIDE_APP)"
	codesign --verify --strict "$(GUIDE_APP)"
	@test "$$(lipo -archs "$(GUIDE_BIN)")" = arm64
	@echo "Native Guide build: $(GUIDE_APP)"

guide-test: guide
	"$(GUIDE_BIN)" --smoke-guide
	xcrun swiftc $(SWIFT_COMMON) -DBORNO_GUIDE_TEST -module-name BornoGuideChecks $(SHARED) $(GUIDE) tests/guide/main.swift "$(LIB)" -framework AppKit -o "$(BUILD)/guide_test"
	BORNO_GUIDE_PREVIEW_DIRECTORY="$(BUILD)/previews" \
		BORNO_TEST_FONT_DIRECTORY="$(GUIDE_APP)/Contents/Resources/Fonts/Bornomala" "$(BUILD)/guide_test"

pack-check:
	python3 tools/verify_release.py
	python3 tools/verify_bornomala.py
	python3 tools/layouts/compile_avro.py --check
	python3 crates/borno-core/data/khipro/compile.py --check
	PYTHONDONTWRITEBYTECODE=1 python3 tools/dictionary/test_build.py

resources:
	mkdir -p "$(APP)/Contents/Resources/Lexicon" "$(NOTICES)/Khipro" "$(NOTICES)/XKB" \
		"$(AVRO_SOURCE)/crates/borno-core/data/avro" "$(AVRO_SOURCE)/crates/borno-core/src/avro" \
		"$(AVRO_SOURCE)/tools/layouts"
	cp "$(PACK)" data/bn/borno-bn-v1.json data/bn/NOTICE.md "$(APP)/Contents/Resources/Lexicon/"
	ditto "$(BORNOMALA)" "$(APP)/Contents/Resources/Fonts/Bornomala"
	cp crates/borno-core/data/khipro/bn-khipro.mim crates/borno-core/data/khipro/NOTICE.md "$(NOTICES)/Khipro/"
	cp crates/borno-core/data/fixed/PROVENANCE.md crates/borno-core/data/fixed/XKB-COPYING.txt "$(NOTICES)/XKB/"
	cp crates/borno-core/data/avro/NOTICE.md crates/borno-core/data/avro/MPL-1.1.txt \
		crates/borno-core/data/avro/UPSTREAM-LICENSE.md crates/borno-core/data/avro/LICENSE-EXHIBIT-A.txt "$(NOTICES)/Avro/"
	cp crates/borno-core/data/avro/data.json crates/borno-core/data/avro/NOTICE.md \
		crates/borno-core/data/avro/MPL-1.1.txt crates/borno-core/data/avro/UPSTREAM-LICENSE.md crates/borno-core/data/avro/LICENSE-EXHIBIT-A.txt \
		"$(AVRO_SOURCE)/crates/borno-core/data/avro/"
	cp crates/borno-core/src/avro.rs "$(AVRO_SOURCE)/crates/borno-core/src/"
	cp crates/borno-core/src/avro/table.rs "$(AVRO_SOURCE)/crates/borno-core/src/avro/"
	cp tools/layouts/compile_avro.py "$(AVRO_SOURCE)/tools/layouts/"
	python3 "$(AVRO_SOURCE)/tools/layouts/compile_avro.py" --check

icons:
	mkdir -p "$(ICONS)"
	xcrun swift macos/Artwork/generate.swift "$(ICONS)"
	iconutil --convert icns --output "$(ICONS)/Borno.icns" "$(ICONS)/Borno.iconset"
	test -s "$(ICONS)/Borno.icns"
	test -s "$(ICONS)/BornoMenu.tiff"

lint:
	cargo fmt --all --check
	MACOSX_DEPLOYMENT_TARGET=$(MACOS_MIN) cargo clippy $(CARGO_FLAGS) --target $(RUST_TARGET) --workspace --all-targets -- -D warnings

core-test:
	MACOSX_DEPLOYMENT_TARGET=$(MACOS_MIN) cargo test $(CARGO_FLAGS) --target $(RUST_TARGET) --workspace

ffi-test: app
	xcrun clang -std=c17 -Wall -Wextra -Werror -arch arm64 -mmacosx-version-min=$(MACOS_MIN) -I include tests/ffi_test.c "$(LIB)" -o "$(BUILD)/ffi_test"
	"$(BUILD)/ffi_test" "$(APP)/Contents/Resources/Lexicon/borno-bn-v1.tsv"

controller-test: app
	xcrun swiftc $(SWIFT_COMMON) -DBORNO_TESTING -module-name BornoChecks $(CONTROLLER) tests/native/main.swift "$(LIB)" $(FRAMEWORKS) -o "$(BUILD)/controller_test"
	BORNO_PREVIEW_DIRECTORY="$(BUILD)/previews" \
		BORNO_TEST_FONT_DIRECTORY="$(APP)/Contents/Resources/Fonts/Bornomala" \
		BORNO_TEST_PACK="$(APP)/Contents/Resources/Lexicon/borno-bn-v1.tsv" "$(BUILD)/controller_test"

typography-test: guide
	xcrun swiftc $(SWIFT_COMMON) -DBORNO_TESTING -module-name BornoTypographyChecks macos/InputMethod/BornoTypography.swift tests/typography/main.swift -framework AppKit -framework CoreText -o "$(BUILD)/typography_test"
	BORNO_TEST_FONT_DIRECTORY="$(APP)/Contents/Resources/Fonts/Bornomala" "$(BUILD)/typography_test"
	BORNO_TEST_FONT_DIRECTORY="$(GUIDE_APP)/Contents/Resources/Fonts/Bornomala" "$(BUILD)/typography_test"

smoke: app
	mkdir -p "$(SMOKE_APP)/Contents/MacOS" "$(SMOKE_APP)/Contents/Resources"
	cp "$(APP_BIN)" "$(SMOKE_BIN)"
	ditto "$(APP)/Contents/Resources" "$(SMOKE_APP)/Contents/Resources"
	cp "$(APP)/Contents/Info.plist" "$(SMOKE_APP)/Contents/Info.plist"
	plutil -replace CFBundleIdentifier -string "$(SMOKE_ID)" "$(SMOKE_APP)/Contents/Info.plist"
	plutil -replace InputMethodConnectionName -string "$(SMOKE_ID)_Connection" "$(SMOKE_APP)/Contents/Info.plist"
	codesign --force --sign - "$(SMOKE_APP)"
	@output=$$("$(SMOKE_BIN)" --smoke-server 2>&1); status=$$?; printf '%s\n' "$$output"; \
	  test "$$status" -eq 0 && ! printf '%s\n' "$$output" | grep -qiE 'could not register|Failed.*register NSConnection'

fingerprint: app
	xcrun vtool -show-build "$(APP_BIN)"
	otool -L "$(APP_BIN)"
	du -sh "$(APP)"

verify: lint core-test ffi-test controller-test guide-test typography-test smoke fingerprint

bench-bridge: app
	xcrun swiftc $(SWIFT_COMMON) -module-name BornoBridgeBench $(CONTROLLER) tests/bridge/main.swift "$(LIB)" $(FRAMEWORKS) -o "$(BUILD)/bridge_bench"
	"$(BUILD)/bridge_bench"

# Historical 0.4.0 RC1 is frozen; current source uses the separate workflow.
package-local: release-preflight

# Hosted source checks: link the actual native executable and C ABI, but
# require no signing, GUI session, Input Sources, or artifact publishing.
headless-native:
	test "$$(uname -m)" = arm64
	mkdir -p "$(BUILD)/headless" "$(BUILD)/swift-cache"
	MACOSX_DEPLOYMENT_TARGET=$(MACOS_MIN) cargo build $(CARGO_FLAGS) --target $(RUST_TARGET) --release -p borno-ffi
	xcrun swiftc $(SWIFT_COMMON) -module-name Borno $(CONTROLLER) macos/InputMethod/main.swift "$(LIB)" $(FRAMEWORKS) -o "$(BUILD)/headless/Borno"
	@test "$$(lipo -archs "$(BUILD)/headless/Borno")" = arm64
	xcrun swiftc $(SWIFT_COMMON) -module-name BornoGuide $(SHARED) $(GUIDE) macos/Guide/main.swift "$(LIB)" -framework AppKit -o "$(BUILD)/headless/BornoGuide"
	@test "$$(lipo -archs "$(BUILD)/headless/BornoGuide")" = arm64
	xcrun clang -std=c17 -Wall -Wextra -Werror -arch arm64 -mmacosx-version-min=$(MACOS_MIN) -I include tests/ffi_test.c "$(LIB)" -o "$(BUILD)/headless/ffi_test"
	"$(BUILD)/headless/ffi_test" "$(CURDIR)/$(PACK)"

verify-headless: lint core-test pack-check headless-native release-preflight-test

release-preflight-test:
	PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests/release -p 'test_*.py'

release-preflight: release-preflight-test
	PYTHONDONTWRITEBYTECODE=1 python3 tools/release_preflight.py

# Unsigned Home-only .pkg + enclosing .dmg; the verified manual ZIP remains available.
release-package-beta: release-preflight-test
	PYTHONDONTWRITEBYTECODE=1 python3 tools/release_preflight.py --pkg --dmg

# Prepare only the unsigned beta download assets; does not create a Git tag or publish.
release-stage-public-beta: release-preflight-test
	PYTHONDONTWRITEBYTECODE=1 python3 tools/release_preflight.py --pkg --dmg --public-beta "$(RELEASE_BETA)"
