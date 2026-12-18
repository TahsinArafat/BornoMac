SHELL := /bin/sh

MACOS_MIN := 13.0
RUST_TARGET := aarch64-apple-darwin
BUILD := $(CURDIR)/build
RUST_BUILD := $(BUILD)/cargo
LIB := $(RUST_BUILD)/$(RUST_TARGET)/release/libborno_ffi.a
APP := $(BUILD)/Borno.app
APP_BIN := $(APP)/Contents/MacOS/Borno
SMOKE_APP := $(BUILD)/smoke/BornoSmoke.app
SMOKE_BIN := $(SMOKE_APP)/Contents/MacOS/Borno
SMOKE_ID := org.borno.inputmethod.Borno.Smoke
SWIFT_COMMON := -sdk "$(shell xcrun --sdk macosx --show-sdk-path)" -target arm64-apple-macos$(MACOS_MIN) \
	-module-cache-path "$(BUILD)/swift-cache" -I "$(CURDIR)/include" -warnings-as-errors -O
FRAMEWORKS := -framework AppKit -framework Carbon -framework InputMethodKit
CONTROLLER := macos/InputMethod/BornoBridge.swift macos/InputMethod/InputController.swift
CARGO_FLAGS := --locked --offline --target-dir "$(RUST_BUILD)"

.PHONY: all app core-test fingerprint verify ffi-test controller-test smoke lint bench-bridge
all: app
app:
	test "$$(uname -m)" = arm64
	mkdir -p "$(APP)/Contents/MacOS" "$(BUILD)/swift-cache"
	MACOSX_DEPLOYMENT_TARGET=$(MACOS_MIN) cargo build $(CARGO_FLAGS) --target $(RUST_TARGET) --release -p borno-ffi
	xcrun swiftc $(SWIFT_COMMON) -module-name Borno $(CONTROLLER) macos/InputMethod/main.swift "$(LIB)" $(FRAMEWORKS) -o "$(APP_BIN)"
	cp macos/Info.plist "$(APP)/Contents/Info.plist"
	plutil -lint "$(APP)/Contents/Info.plist"
	codesign --force --sign - "$(APP)"
	codesign --verify --strict "$(APP)"
	@test "$$(lipo -archs "$(APP_BIN)")" = arm64
	@echo "Native build: $(APP)"

lint:
	cargo fmt --all --check
	MACOSX_DEPLOYMENT_TARGET=$(MACOS_MIN) cargo clippy $(CARGO_FLAGS) --target $(RUST_TARGET) --workspace --all-targets -- -D warnings

core-test:
	MACOSX_DEPLOYMENT_TARGET=$(MACOS_MIN) cargo test $(CARGO_FLAGS) --target $(RUST_TARGET) --workspace

ffi-test: app
	xcrun clang -std=c17 -Wall -Wextra -Werror -arch arm64 -mmacosx-version-min=$(MACOS_MIN) -I include tests/ffi_test.c "$(LIB)" -o "$(BUILD)/ffi_test"
	"$(BUILD)/ffi_test"

controller-test: app
	xcrun swiftc $(SWIFT_COMMON) -DBORNO_TESTING -module-name BornoChecks $(CONTROLLER) tests/native/main.swift "$(LIB)" $(FRAMEWORKS) -o "$(BUILD)/controller_test"
	"$(BUILD)/controller_test"

smoke: app
	mkdir -p "$(SMOKE_APP)/Contents/MacOS"
	cp "$(APP_BIN)" "$(SMOKE_BIN)"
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

verify: lint core-test ffi-test controller-test smoke fingerprint

bench-bridge: app
	xcrun swiftc $(SWIFT_COMMON) -module-name BornoBridgeBench macos/InputMethod/BornoBridge.swift tests/bridge/main.swift "$(LIB)" -o "$(BUILD)/bridge_bench"
	"$(BUILD)/bridge_bench"
