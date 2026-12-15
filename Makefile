# SPDX-FileCopyrightText: © 2026 Michael Shields
# SPDX-License-Identifier: BSD-3-Clause

.PHONY: check icon ios-archive ios-upload ipad ipad-install ipad-unsigned mac no-qt project test

.DELETE_ON_ERROR:

# The xcodebuild targets share one DerivedData folder, which allows one build at a time.
.NOTPARALLEL:

DERIVED := build/DerivedData
ARCHIVE := build/Crumpets.xcarchive
PRODUCTS := $(DERIVED)/Build/Products
# The iPad to install on: its UDID or name, as `xcrun devicectl list devices` shows it.
DEVICE ?=

project:
	xcodegen generate --spec project.yml

# Needs uv, rsvg-convert (librsvg) and ImageMagick. The App Store rejects an
# iPad icon with an alpha channel, so the light icon is flattened; the dark and
# tinted icons keep their transparency, which the system fills. The Mac icon is
# the light icon on the macOS icon grid: an 824-pixel rounded square in a
# 1024-pixel canvas, with a drop shadow.
ICON_SVG := build/icon
IPAD_ICON := ipad/Assets.xcassets/AppIcon.appiconset
MAC_ICON := mac/Assets.xcassets/AppIcon.appiconset
PNG_OUT := -strip -define png:exclude-chunks=date,time
icon:
	@set -eu; \
	rm -rf $(ICON_SVG); \
	mkdir -p $(ICON_SVG); \
	uv run --no-project --python '>=3.12' python -I icon/make_icon.py $(ICON_SVG); \
	for variant in light dark tinted; do \
	  rsvg-convert -w 1024 -h 1024 $(ICON_SVG)/$$variant.svg -o $(ICON_SVG)/$$variant.png; \
	done; \
	magick $(ICON_SVG)/light.png -background black -alpha remove -alpha off $(PNG_OUT) PNG24:$(IPAD_ICON)/AppIcon.png; \
	magick $(ICON_SVG)/dark.png $(PNG_OUT) PNG32:$(IPAD_ICON)/AppIcon-Dark.png; \
	magick $(ICON_SVG)/tinted.png $(PNG_OUT) PNG32:$(IPAD_ICON)/AppIcon-Tinted.png; \
	magick \( $(ICON_SVG)/light.png -resize 824x824 -alpha set \) \
	  \( -size 824x824 xc:none -fill white -draw "roundrectangle 0,0,823,823,185,185" -alpha set \) \
	  -compose DstIn -composite +repage -write mpr:square +delete \
	  -size 1024x1024 xc:none -gravity center \
	  \( mpr:square -background black -shadow 35x12 +repage \) -geometry +0+12 -compose over -composite \
	  mpr:square -geometry +0+0 -composite $(ICON_SVG)/mac.png; \
	for size in 16 32 64 128 256 512 1024; do \
	  magick $(ICON_SVG)/mac.png -resize $${size}x$${size} $(PNG_OUT) PNG32:$(MAC_ICON)/icon_$$size.png; \
	done

test:
	cd CrumpetsKit && swift test

mac:
	xcodebuild -project Crumpets.xcodeproj -scheme CrumpetsMac -configuration Release \
	  -derivedDataPath $(DERIVED) build

# Development signing needs DEVELOPMENT_TEAM in Config/Signing.local.xcconfig.
ipad:
	xcodebuild -project Crumpets.xcodeproj -scheme CrumpetsiPad -configuration Debug \
	  -destination generic/platform=iOS -derivedDataPath $(DERIVED) -allowProvisioningUpdates build

ipad-install:
	@test -n "$(DEVICE)" || { echo "Set DEVICE to the iPad's UDID or name" >&2; exit 2; }
	$(MAKE) ipad
	xcrun devicectl device install app --device "$(DEVICE)" $(PRODUCTS)/Debug-iphoneos/Crumpets.app

ipad-unsigned:
	xcodebuild -project Crumpets.xcodeproj -scheme CrumpetsiPad -configuration Release \
	  -destination generic/platform=iOS -derivedDataPath $(DERIVED) CODE_SIGNING_ALLOWED=NO build

# Archives the iPad app for TestFlight with the marketing version 0.YYYYMMDD.N,
# which gitcalver derives from the commit, and build number 1. gitcalver refuses
# a dirty tree or a branch other than main, so every upload needs its own commit
# on main; to upload again without a code change, make an empty commit.
ios-archive:
	@set -eu; \
	version=$$(tools/gitcalver.sh --prefix 0.); \
	echo "Archiving Crumpets $$version (build 1)"; \
	rm -rf $(ARCHIVE); \
	xcodebuild archive -project Crumpets.xcodeproj -scheme CrumpetsiPad -configuration Release \
	  -destination generic/platform=iOS -archivePath $(ARCHIVE) -derivedDataPath $(DERIVED) \
	  MARKETING_VERSION="$$version" CURRENT_PROJECT_VERSION=1 -allowProvisioningUpdates; \
	dext=$$(echo $(ARCHIVE)/Products/Applications/Crumpets.app/SystemExtensions/*.dext); \
	test -x "$$dext/$$(basename "$$dext" .dext)"; \
	codesign --verify --deep --strict $(ARCHIVE)/Products/Applications/Crumpets.app

# Uploads a fresh archive to App Store Connect through Xcode's signed-in account.
# The committed ExportOptions.plist exports locally; this copy uploads. The PATH
# keeps a Homebrew rsync, which rejects Apple's --extended-attributes, away from
# the export's /usr/bin/rsync.
ios-upload: ios-archive
	@set -eu; \
	options=build/ExportOptions-upload.plist; \
	cp ipad/ExportOptions.plist $$options; \
	plutil -replace destination -string upload $$options; \
	rm -rf build/upload; \
	env PATH=/usr/bin:/bin:/usr/sbin:/sbin xcodebuild -exportArchive -archivePath $(ARCHIVE) \
	  -exportPath build/upload -exportOptionsPlist $$options -allowProvisioningUpdates

# Fails if any Mach-O file in either Release app links or contains Qt.
no-qt: mac ipad-unsigned
	@set -eu; \
	for app in $(PRODUCTS)/Release/Crumpets.app $(PRODUCTS)/Release-iphoneos/Crumpets.app; do \
	  test -d "$$app"; \
	  find "$$app" -type f -exec sh -c 'file -b "$$1" | grep -q Mach-O' sh {} \; -print > $(DERIVED)/mach-o.txt; \
	  test -s $(DERIVED)/mach-o.txt; \
	  while read -r binary; do \
	    if otool -L "$$binary" | grep -iE '/Qt|libQt'; then echo "$$binary links Qt" >&2; exit 1; fi; \
	    if nm -C "$$binary" 2>/dev/null | grep -E 'QObject|QString|QCoreApplication|qt_version_tag'; then \
	      echo "$$binary contains Qt symbols" >&2; exit 1; \
	    fi; \
	  done < $(DERIVED)/mach-o.txt; \
	done; \
	echo "No Qt in either app"

check: test no-qt
