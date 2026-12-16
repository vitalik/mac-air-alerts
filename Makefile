APP = Air Alerts.app
CONTENTS = $(APP)/Contents

.PHONY: build run
build:
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	cp Info.plist "$(CONTENTS)"
	cp Regions.tsv "$(CONTENTS)/Resources"
	swiftc -O -swift-version 6 main.swift -o "$(CONTENTS)/MacOS/AirAlerts"
	codesign --force --sign - "$(APP)"

run: build
	open "$(APP)"
