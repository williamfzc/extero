.PHONY: build test probe app line-budget check clean

build:
	swift build

test:
	swift test

probe:
	swift run extero probe

line-budget:
	@./scripts/check-line-budget.sh

check: test build line-budget

app:
	swift build -c release --product ExteroApp
	swift build -c release --product extero
	@REL_BIN="$$(swift build -c release --show-bin-path)"; \
	rm -rf dist/Extero.app; \
	mkdir -p dist/Extero.app/Contents/MacOS; \
	cp "$$REL_BIN/ExteroApp" dist/Extero.app/Contents/MacOS/ExteroApp; \
	cp "$$REL_BIN/extero" dist/Extero.app/Contents/MacOS/extero
	@printf '%s\n' \
		'<?xml version="1.0" encoding="UTF-8"?>' \
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
		'<plist version="1.0">' \
		'<dict>' \
		'  <key>CFBundleExecutable</key><string>ExteroApp</string>' \
		'  <key>CFBundleIdentifier</key><string>com.extero.app</string>' \
		'  <key>CFBundleName</key><string>Extero</string>' \
		'  <key>CFBundleDisplayName</key><string>Extero</string>' \
		'  <key>CFBundlePackageType</key><string>APPL</string>' \
		'  <key>CFBundleShortVersionString</key><string>0.1.0</string>' \
		'  <key>CFBundleVersion</key><string>1</string>' \
		'  <key>LSMinimumSystemVersion</key><string>14.0</string>' \
		'  <key>LSUIElement</key><true/>' \
		'  <key>NSMotionUsageDescription</key><string>Extero reads AirPods head posture to detect desk presence and distraction locally.</string>' \
		'  <key>NSBluetoothAlwaysUsageDescription</key><string>Extero checks configured device RSSI locally to infer desk proximity.</string>' \
		'</dict>' \
		'</plist>' > dist/Extero.app/Contents/Info.plist
	codesign --force --deep --sign - dist/Extero.app
	@echo "Built and signed dist/Extero.app"

clean:
	rm -rf .build dist
