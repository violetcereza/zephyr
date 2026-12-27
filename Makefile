# Builds everything Zephyr is: the ZulipKit packages and their tests, and
# the Mac, iOS, visionOS and tvOS apps.
#
#   make            test + every platform build (mac-build ios-build tv vision)
#   make test       ZulipKit package tests (model, API, content, math)
#   make mac        build and launch the Mac app
#   make mac-build  build the Mac app without launching
#   make mac-release  build the optimized Mac app without launching
#   make ios-sim    build and launch on a simulator (optional SIM=UDID)
#   make ios-device build and launch on a connected device (optional DEVICE=UDID)
#   make tv         tvOS monitor app (simulator)
#   make vision     visionOS build (simulator)
#   make perf       run the Mac app in the foreground with perf logging
#   make scroll-check   drive the feed's scroll controller in a small window
#   make screenshots  every screenshot readme.md shows, light and dark, into
#                   docs/screenshots (Scripts/screenshots.sh; the Mac shots
#                   take the screen for a few seconds)
#   make clean

.PHONY: all test mac mac-build mac-release ios-build ios-sim ios-device tv vision perf scroll-check screenshots clean preclean

all: test mac-build ios-build tv vision

test:
	swift test --package-path Packages/ZulipKit

# A product whose signature broke (stale preview-build state) is purged
# before building, with a touch so the next build re-links and re-signs.
# Signature verification is the detector — __preview.dylib is present
# even in healthy builds.
preclean:
	@for app in $$HOME/Library/Developer/Xcode/DerivedData/Zephyr-*/Build/Products/*/Zephyr.app; do \
	  [ -e "$$app" ] || continue; \
	  if ! codesign --verify --deep --strict "$$app" >/dev/null 2>&1; then \
	    echo "==> Purging products with a broken signature: $$(dirname "$$app")"; \
	    rm -rf "$$(dirname "$$app")"; \
	    touch Zephyr/ZephyrApp.swift; \
	  fi; \
	done

# Exactly what Xcode's own Build does — same scheme, same default
# DerivedData — so a make build and a ⌘B are the same build.
mac-build: preclean
	xcodebuild -project Zephyr.xcodeproj -scheme Zephyr \
	  -destination "platform=macOS" $(MAC_SIGNING_FLAGS) -quiet build
	@echo "==> Built for macOS"

mac-release: preclean
	xcodebuild -project Zephyr.xcodeproj -scheme Zephyr \
	  -destination "platform=macOS" -configuration Release -quiet build
	@echo "==> Built for macOS (Release)"

ios-build: preclean
	xcodebuild -project Zephyr.xcodeproj -scheme Zephyr \
	  -destination "generic/platform=iOS Simulator" -quiet build
	@echo "==> Built for iOS Simulator"

tv: preclean
	xcodebuild -project Zephyr.xcodeproj -scheme ZephyrTV \
	  -destination "generic/platform=tvOS Simulator" -quiet build
	@echo "==> Built for tvOS Simulator"

vision: preclean
	xcodebuild -project Zephyr.xcodeproj -scheme Zephyr \
	  -destination "generic/platform=visionOS Simulator" -quiet build
	@echo "==> Built for visionOS Simulator"

ios-sim: preclean
	python3 Scripts/run-ios.py simulator "$(SIM)"

ios-device: preclean
	python3 Scripts/run-ios.py device "$(DEVICE)"

mac: MAC_SIGNING_FLAGS = -allowProvisioningUpdates
mac: mac-build
	@open -n "$$(xcodebuild -project Zephyr.xcodeproj -scheme Zephyr \
	  -destination 'platform=macOS' -showBuildSettings build 2>/dev/null \
	  | awk -F' = ' '/ BUILT_PRODUCTS_DIR/{print $$2; exit}')/Zephyr.app"

# Performance probes: runs the app in the foreground with -perfLog YES
# (the sandbox container blocks `defaults write` from outside, and `open`
# would swallow stdout — the probes print there). Ctrl-C quits.
perf: mac-build
	@"$$(xcodebuild -project Zephyr.xcodeproj -scheme Zephyr \
	  -destination 'platform=macOS' -showBuildSettings build 2>/dev/null \
	  | awk -F' = ' '/ BUILT_PRODUCTS_DIR/{print $$2; exit}')/Zephyr.app/Contents/MacOS/Zephyr" -perfLog YES

# The feed's scroll controller, checked outside the app against a
# synthetic feed and real wheel events (Scripts/feed-scroll-check.swift).
# Opens a window on the main screen and keeps the display awake for the
# run: with the display off nothing scrolls and every check fails. ARGS
# narrows it to one section, or adds -trace.
scroll-check:
	@mkdir -p .build
	xcrun swiftc -parse-as-library -swift-version 5 \
	  Scripts/feed-scroll-check.swift \
	  Zephyr/Views/FeedScroller.swift Zephyr/Views/FeedViewport.swift \
	  Zephyr/Views/FeedPinnedHeader.swift \
	  -o .build/feed-scroll-check
	@caffeinate -d -u .build/feed-scroll-check $(ARGS)

# A demo organization in screenshot mode, captured on the iPhone and iPad
# simulators and then the Mac; see Scripts/screenshots.sh.
screenshots:
	Scripts/screenshots.sh --install

clean:
	xcodebuild -project Zephyr.xcodeproj -scheme Zephyr -quiet clean || true
	rm -rf Packages/ZulipKit/.build
