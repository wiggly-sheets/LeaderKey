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
INSTALL_DIR ?= $(HOME)/Applications
INSTALL_APP := $(INSTALL_DIR)/$(APP_NAME).app

# The release version comes from the command line: `make app VERSION=1.2.3`.
# A local build without it keeps the version stamped in Support/Info.plist.
VERSION ?=

# install and run touch the slice of the machine that runs them.
ifeq ($(HOST_ARCH),$(ARCH_ARM))
HOST_BUNDLE     := $(APP_ARM)
HOST_APP_TARGET := app-arm
else ifeq ($(HOST_ARCH),$(ARCH_INTEL))
HOST_BUNDLE     := $(APP_INTEL)
HOST_APP_TARGET := app-intel
endif

.PHONY: help build test verify app app-arm app-intel install run clean

.DEFAULT_GOAL := help

## help — list every target

help:
	@printf '%s\n' \
		'Leader Key — build targets.' \
		'' \
		'  help                 List every target (default).' \
		'  build                Build the app with SwiftPM.' \
		'  test                 Run the test suite.' \
		'  verify               Check both bundles, the architecture, the version' \
		'                       and the signature.' \
		'  app                  Build both ad-hoc signed bundles into build/: LeaderKey-arm64.app' \
		'                       and LeaderKey-x86_64.app.' \
		'  app-arm              Build the Apple silicon bundle only.' \
		'  app-intel            Build the Intel bundle only.' \
		'  install              Copy the bundle of this machine into ~/Applications.' \
		'  run                  Install the bundle and launch it.' \
		'  clean                Remove build/ and .build/.' \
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

## install — copy the bundle of this machine into ~/Applications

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

## clean — remove the build output

clean:
	rm -rf "$(BUILD_DIR)" .build
	@echo "Removed $(BUILD_DIR)/ and .build/."