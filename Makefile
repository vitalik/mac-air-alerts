APP = Air Alerts.app
CONTENTS = $(APP)/Contents
VERSION ?= 1.0
ARCHS ?= $(shell uname -m)

.PHONY: build run package
build: $(addprefix build/AirAlerts-, $(ARCHS))
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	cp Info.plist "$(CONTENTS)"
	plutil -replace CFBundleShortVersionString -string "$(VERSION)" "$(CONTENTS)/Info.plist"
	plutil -replace CFBundleVersion -string "$(VERSION)" "$(CONTENTS)/Info.plist"
	cp Regions.tsv "$(CONTENTS)/Resources"
	lipo -create $^ -output "$(CONTENTS)/MacOS/AirAlerts"
	codesign --force --sign - "$(APP)"

build/AirAlerts-%: main.swift Makefile
	mkdir -p build
	swiftc -O -swift-version 6 -target $*-apple-macosx13.0 main.swift -o $@

package: ARCHS = arm64 x86_64
package:
	$(MAKE) build ARCHS="$(ARCHS)"
	lipo "$(CONTENTS)/MacOS/AirAlerts" -verify_arch arm64 x86_64
	codesign --verify --strict "$(APP)"
	ditto -c -k --norsrc --keepParent "$(APP)" "build/Air-Alerts-$(VERSION).zip"

run: build
	open "$(APP)"
