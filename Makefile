# Leader Key — build interface.
#
# `make` prints the list of targets. Every target is phony.

SHELL := /bin/bash

ROOT        := $(CURDIR)
APP_NAME    := Leader Key
CONFIGURATION ?= Release
BUILD_DIR   := build
ARCH_ARM    := arm64
ARCH_INTEL  := x86_64
APP_ARM     := $(BUILD_DIR)/LeaderKey-$(ARCH_ARM).app
APP_INTEL   := $(BUILD_DIR)/LeaderKey-$(ARCH_INTEL).app
# The bundles that verify checks. Narrow it for one slice with
# BUNDLES=build/LeaderKey-arm64.app on the command line.
BUNDLES     ?= $(APP_ARM) $(APP_INTEL)
HOST_ARCH   := $(shell uname -m)
INSTALL_DIR ?= /Applications
INSTALL_APP := $(INSTALL_DIR)/$(APP_NAME).app

# The release version comes from the command line: `make app VERSION=1.2.3`.
# A local build without it keeps the version stamped in Support/Info.plist.
VERSION ?=

# A disk image carries the version when one is given.
RELEASE_DIR := release
DMG_TAG  := $(if $(strip $(VERSION)),-$(strip $(VERSION)),)
DMG_ARM  := $(RELEASE_DIR)/LeaderKey$(DMG_TAG)-arm64.dmg
DMG_INTEL := $(RELEASE_DIR)/LeaderKey$(DMG_TAG)-x86_64.dmg

# install and run touch the slice of the machine that runs them.
ifeq ($(HOST_ARCH),$(ARCH_ARM))
HOST_BUNDLE     := $(APP_ARM)
HOST_APP_TARGET := app-arm
else ifeq ($(HOST_ARCH),$(ARCH_INTEL))
HOST_BUNDLE     := $(APP_INTEL)
HOST_APP_TARGET := app-intel
endif

.PHONY: help build test verify app app-arm app-intel install run clean dmg dmg-arm dmg-intel release-artifacts release-notes release

.DEFAULT_GOAL := help

## help — list every target

help:
	@printf '%s\n' \
		'Leader Key — build targets.' \
		'' \
		'  help                 List every target (default).' \
		'  build                Build the app with SwiftPM.' \
		'  test                 Run the changelog check and the SwiftPM test suite.' \
		'  verify               Check both bundles, the architecture, the version' \
		'                       and the signature.' \
		'  dmg                  Build both disk images into release/.' \
		'  release-artifacts    Build both disk images and release/checksums.txt.' \
		'  release-notes VERSION=x.y.z  Print the changelog section of a version.' \
		'  release VERSION=x.y.z  Bump the changelog, test, build, verify, commit and tag.' \
		'  app                  Build both ad-hoc signed bundles into build/: LeaderKey-arm64.app' \
		'                       and LeaderKey-x86_64.app.' \
		'  app-arm              Build the Apple silicon bundle only.' \
		'  app-intel            Build the Intel bundle only.' \
		'  install              Copy the bundle of this machine into /Applications.' \
		'  run                  Install the bundle and launch it.' \
		'  clean                Remove build/, .build/ and release/.' \
		'' \
		'Notes' \
		'  The build is Swift Package Manager only; there is no Xcode project.' \
		'  `swift build` compiles the binary and the Makefile assembles the bundle' \
		'  by hand: ibtool compiles the storyboard, actool compiles the asset' \
		'  catalogs, and the bundle is signed ad-hoc (no hardened runtime, matching the pre-SPM build).' \
		'  Open Package.swift in Xcode if you want an IDE.' \
		'  `make app VERSION=1.2.3` stamps that version into the bundle Info.plist.'

## build — build the app

build:
	@if [ "$(CONFIGURATION)" = Release ]; then \
		swift build -c release; \
	else \
		swift build; \
	fi

## test — the test suite

test:
	./scripts/changelog.sh check
	swift test

# $(1) architecture, $(2) destination bundle. The SwiftPM product is named
# LeaderKey; the bundle executable takes the display name with a space.
define assemble_app
	@rm -rf "$(2)"
	@mkdir -p "$(2)/Contents/MacOS" "$(2)/Contents/Resources"
	@swift build --package-path "$(ROOT)" -c release --arch $(1) > /dev/null
	@bin=$$(swift build --package-path "$(ROOT)" -c release --arch $(1) --show-bin-path); \
	cp "$$bin/LeaderKey" "$(2)/Contents/MacOS/$(APP_NAME)"
	@cp "$(ROOT)/Leader Key/Support/Info.plist" "$(2)/Contents/Info.plist"
	@if [ -n "$(strip $(VERSION))" ]; then \
		/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" "$(2)/Contents/Info.plist"; \
	fi
	@printf 'APPL????' > "$(2)/Contents/PkgInfo"
	@ibtool "$(ROOT)/Leader Key/Support/Main.storyboard" --compile "$(2)/Contents/Resources/Main.storyboardc" > /dev/null
	@xcrun actool "$(ROOT)/Leader Key/Assets.xcassets" "$(ROOT)/Leader Key/Support/Preview Content/Preview Assets.xcassets" \
		--compile "$(2)/Contents/Resources" \
		--output-partial-info-plist "$(2)/Contents/Resources/actool-partial.plist" \
		--platform macosx --minimum-deployment-target 13.0 --target-device mac \
		--app-icon AppIcon --include-all-app-icons > /dev/null
	@rm -f "$(2)/Contents/Resources/actool-partial.plist"
	@codesign --force --sign - --entitlements "$(ROOT)/Leader Key/Leader_Key.entitlements" "$(2)"
	@echo "Built $(2)"
endef

## app — both signed bundles

app: app-arm app-intel

## app-arm — the Apple silicon bundle

app-arm:
	$(call assemble_app,$(ARCH_ARM),$(ROOT)/$(APP_ARM))

## app-intel — the Intel bundle

app-intel:
	$(call assemble_app,$(ARCH_INTEL),$(ROOT)/$(APP_INTEL))

## verify — check the built bundles

verify:
	@set -e; \
	for bundle in $(BUNDLES); do \
		test -d "$$bundle" || { \
			echo "error: $$bundle is missing. Run make app first."; \
			exit 1; \
		}; \
		case "$$bundle" in \
			*$(ARCH_ARM).app) arch=$(ARCH_ARM) ;; \
			*$(ARCH_INTEL).app) arch=$(ARCH_INTEL) ;; \
			*) \
				echo "error: the name of $$bundle does not carry the architecture."; \
				exit 1; \
				;; \
		esac; \
		echo "Bundle: $$bundle ($$arch)"; \
		archs="$$(lipo -archs "$$bundle/Contents/MacOS/$(APP_NAME)")"; \
		test "$$archs" = "$$arch" || { \
			echo "error: $$bundle carries $$archs, but $$arch was expected."; \
			exit 1; \
		}; \
		echo "Architecture: $$archs"; \
		if [ -n "$(strip $(VERSION))" ]; then \
			version="$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$$bundle/Contents/Info.plist")"; \
			echo "Bundle version: $$version (expected $(VERSION))"; \
			test "$$version" = "$(VERSION)" || { \
				echo "error: the bundle reports $$version, but $(VERSION) was expected."; \
				exit 1; \
			}; \
		else \
			echo "Bundle version: $$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$$bundle/Contents/Info.plist") (no VERSION given)"; \
		fi; \
		codesign --verify --deep --strict "$$bundle"; \
		echo "Verified $$bundle."; \
	done

## install — copy the bundle of this machine into /Applications

install: $(HOST_APP_TARGET)
	@if [ -z "$(strip $(HOST_BUNDLE))" ]; then \
		echo "error: no bundle for the host architecture $(HOST_ARCH)."; \
		exit 1; \
	fi
	@mkdir -p "$(INSTALL_DIR)"
	@rm -rf "$(INSTALL_APP)"
	ditto "$(HOST_BUNDLE)" "$(INSTALL_APP)"
	@echo "Installed $(INSTALL_APP)"

## run — install the bundle and launch it

run: install
	open "$(INSTALL_APP)"

## dmg — the two disk images the release publishes

dmg: dmg-arm dmg-intel

dmg-arm: app-arm
	@rm -rf "$(BUILD_DIR)/dmg-stage-arm64"
	@mkdir -p "$(BUILD_DIR)/dmg-stage-arm64" "$(RELEASE_DIR)"
	@ditto "$(APP_ARM)" "$(BUILD_DIR)/dmg-stage-arm64/Leader Key.app"
	create-dmg \
		--volname "Leader Key" \
		--window-pos 200 120 \
		--window-size 540 380 \
		--icon-size 128 \
		--icon "Leader Key.app" 150 190 \
		--hide-extension "Leader Key.app" \
		--app-drop-link 390 190 \
		--no-internet-enable \
		"$(DMG_ARM)" "$(BUILD_DIR)/dmg-stage-arm64"
	@rm -rf "$(BUILD_DIR)/dmg-stage-arm64"
	@echo "Created $(DMG_ARM)"

dmg-intel: app-intel
	@rm -rf "$(BUILD_DIR)/dmg-stage-intel"
	@mkdir -p "$(BUILD_DIR)/dmg-stage-intel" "$(RELEASE_DIR)"
	@ditto "$(APP_INTEL)" "$(BUILD_DIR)/dmg-stage-intel/Leader Key.app"
	create-dmg \
		--volname "Leader Key" \
		--window-pos 200 120 \
		--window-size 540 380 \
		--icon-size 128 \
		--icon "Leader Key.app" 150 190 \
		--hide-extension "Leader Key.app" \
		--app-drop-link 390 190 \
		--no-internet-enable \
		"$(DMG_INTEL)" "$(BUILD_DIR)/dmg-stage-intel"
	@rm -rf "$(BUILD_DIR)/dmg-stage-intel"
	@echo "Created $(DMG_INTEL)"

## release-artifacts — the disk images and the checksum file the release publishes

release-artifacts: dmg
	@cd "$(RELEASE_DIR)" && rm -f checksums.txt
	@cd "$(RELEASE_DIR)" && shasum -a 256 "$(notdir $(DMG_ARM))" "$(notdir $(DMG_INTEL))" > checksums.txt
	@cd "$(RELEASE_DIR)" && shasum -a 256 -c checksums.txt
	@echo "$(RELEASE_DIR)/checksums.txt:"
	@cat "$(RELEASE_DIR)/checksums.txt"

## release-notes — print the changelog section of a version

release-notes:
	@if [ -z "$(strip $(VERSION))" ]; then \
		echo "error: make release-notes needs a version, for example: make release-notes VERSION=1.2.3"; \
		exit 1; \
	fi
	@./scripts/changelog.sh notes "$(VERSION)"

## release — bump, test, build, verify, commit and tag, without pushing

release:
	@if [ -z "$(strip $(VERSION))" ]; then \
		echo "error: make release needs a version, for example: make release VERSION=1.2.3"; \
		exit 1; \
	fi
	@APP_NAME="Leader Key" ./scripts/release.sh "$(VERSION)"

## clean — remove the build output

clean:
	rm -rf "$(BUILD_DIR)" .build $(RELEASE_DIR)
	@echo "Removed $(BUILD_DIR)/, .build/ and $(RELEASE_DIR)/."