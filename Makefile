APP = ClaudeBar
BUNDLE = build/$(APP).app
BINARY = build/$(APP)
SOURCES = $(wildcard Sources/ClaudeBar/*.swift)

.PHONY: all build bundle install clean check

all: bundle

# Plain swiftc keeps the build working even on minimal Command Line Tools
# installs (some are missing SwiftPM's manifest module). `swift build`
# works too if your toolchain is happy — see Package.swift.
build: $(SOURCES)
	mkdir -p build
	swiftc -O $(SOURCES) -o $(BINARY)

# Wrap the binary in a minimal .app bundle. macOS ties the Accessibility
# permission to the bundle, so this beats a bare binary.
bundle: build
	rm -rf $(BUNDLE)
	mkdir -p $(BUNDLE)/Contents/MacOS
	cp packaging/Info.plist $(BUNDLE)/Contents/
	cp $(BINARY) $(BUNDLE)/Contents/MacOS/
	@# A stable local cert keeps the Accessibility grant across rebuilds; ad-hoc
	@# signing changes the app's identity every build and macOS drops the grant.
	@# Create the cert once with packaging/make-signing-cert.sh.
	id=$$(security find-identity -p codesigning | awk '/"ClaudeBar Local Signing"/{print $$2; exit}'); \
	codesign --force --sign "$${id:--}" $(BUNDLE) 2>/dev/null || true
	@echo "Built $(BUNDLE)"

install: bundle
	./install.sh

# Self-checks for the pure logic (limits, status text, tool descriptions).
check:
	mkdir -p build
	swiftc Tests/main.swift $(filter-out Sources/ClaudeBar/main.swift,$(SOURCES)) -o build/check
	./build/check

clean:
	rm -rf .build build
