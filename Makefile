# Bus — iOS app: plan Taipei / New Taipei bus trips from origin to destination with live arrivals.
#
#   make test     planner unit tests (swift test, no simulator)
#   make run      build, install and launch on the simulator
#   make check    everything that gates a push or release
#
# Bus.xcodeproj is generated from project.yml via xcodegen — not hand-edited and not
# committed. Edit project.yml, then `make generate`.

SHELL     := /bin/bash
PROJECT   := Bus.xcodeproj
SCHEME    := Bus
DERIVED   := build
BUNDLE_ID := com.zeyanlin.bus
TEAM_ID   := NKJSLB6HBR
SIMULATOR ?= iPhone 17
SIM_OS    ?= 27.0
DESTINATION := platform=iOS Simulator,name=$(SIMULATOR),OS=$(SIM_OS)
ARCHIVE   := $(DERIVED)/$(SCHEME).xcarchive
EXPORT    := $(DERIVED)/export

.DEFAULT_GOAL := help
.PHONY: help setup generate pack icon build run test lint fmt check clean release archive ipa open

help: ## Show this help
	@grep -E '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

setup: ## Install tools and hooks
	mise install
	git config core.hooksPath .githooks

generate: ## Regenerate Bus.xcodeproj from project.yml
	xcodegen generate --quiet

pack: ## Rebuild Bus/Resources/BusPack.json from TDX (needs TDX_CLIENT_ID / TDX_CLIENT_SECRET)
	uv run --no-project tools/build_pack.py

# App Store Connect rejects an icon with an alpha channel, even a fully opaque one,
# and rsvg-convert always writes one: flatten to RGB.
icon: ## Render the app icon from tools/AppIcon.svg (needs rsvg-convert + ImageMagick)
	rsvg-convert -w 1024 -h 1024 tools/AppIcon.svg | magick - -alpha off -type TrueColor \
		Bus/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png

build: generate ## Compile the app for the simulator
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) \
		-destination 'generic/platform=iOS Simulator' \
		-derivedDataPath $(DERIVED) build

run: build ## Install and launch on the simulator
	xcrun simctl boot '$(SIMULATOR)' 2>/dev/null || true
	open -a Simulator
	xcrun simctl install booted $(DERIVED)/Build/Products/Debug-iphonesimulator/$(SCHEME).app
	xcrun simctl launch booted $(BUNDLE_ID)

test: ## Planner and feed unit tests, including regressions (no simulator)
	cd TransitCore && swift test

lint: ## Format check with the Xcode toolchain's swift-format
	xcrun swift-format lint --strict --recursive Bus BusUITests TransitCore/Sources TransitCore/Tests
	@git diff --quiet HEAD 2>/dev/null && git rev-parse 'HEAD^{tree}' >"$$(git rev-parse --git-path lint-ok)" || true

fmt: ## Format Swift sources in place
	xcrun swift-format format --in-place --recursive Bus BusUITests TransitCore/Sources TransitCore/Tests

check: lint test build ## Everything that gates a push or release

clean: ## Remove build output
	rm -rf $(DERIVED) TransitCore/.build

# Depends on check so every regression test passes before anything ships.
release: check archive ipa ## Archive + export an uploadable .ipa

archive: generate ## Archive a signed Release build (auto signing)
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
		-destination 'generic/platform=iOS' -archivePath $(ARCHIVE) \
		-allowProvisioningUpdates archive

ipa: ## Export an uploadable .ipa from the archive (run `make archive` first)
	@# A Homebrew rsync in PATH breaks IPA packaging ("Copy failed"); force the system one.
	PATH="/usr/bin:/bin:/usr/sbin:/sbin:$$PATH" xcodebuild -exportArchive \
		-archivePath $(ARCHIVE) -exportOptionsPlist exportOptions.plist \
		-exportPath $(EXPORT) -allowProvisioningUpdates

open: generate ## Open the project in Xcode
	open $(PROJECT)
