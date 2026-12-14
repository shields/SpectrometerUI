.PHONY: check ipad ipad-install ipad-unsigned mac no-qt project test

.DELETE_ON_ERROR:

# The xcodebuild targets share one DerivedData folder, which allows one build at a time.
.NOTPARALLEL:

DERIVED := build/DerivedData
PRODUCTS := $(DERIVED)/Build/Products
# The iPad to install on: its UDID or name, as `xcrun devicectl list devices` shows it.
DEVICE ?=

project:
	xcodegen generate --spec project.yml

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
