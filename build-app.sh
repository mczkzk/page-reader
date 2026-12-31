#!/bin/sh
# Builds "Page Reader.app" into .build/, signed for this Mac only.
set -e
cd "$(dirname "$0")"
swift build -c release --product PageReader
app=".build/Page Reader.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Sources/PageText/Resources/words.txt "$app/Contents/Resources/"
cp .build/release/PageReader "$app/Contents/MacOS/PageReader"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>PageReader</string>
<key>CFBundleIdentifier</key><string>io.github.mczkzk.page-reader</string>
<key>CFBundleName</key><string>Page Reader</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.0.1</string>
<key>CFBundleDevelopmentRegion</key><string>ja</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<!-- Ollama on this Mac is spoken to without encryption; nothing else is. -->
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
codesign --force --sign - "$app"
