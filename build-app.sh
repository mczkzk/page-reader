#!/bin/sh
# Builds the app into .build/. Two apps come out of the same code, so that trying things out never
# touches the reader's own books:
#   ./build-app.sh         "Page Reader Dev.app", with a library of its own and no certificate
#   ./build-app.sh daily   "Page Reader.app", for reading; ./install.sh signs and installs it
set -e
cd "$(dirname "$0")"
if [ "$1" = daily ]; then name="Page Reader"; id=io.github.mczkzk.page-reader; else name="Page Reader Dev"; id=io.github.mczkzk.page-reader.dev; fi
# Offered for PDFs in the Finder, without becoming what opens them by itself. Only the daily one.
types='<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>PDF</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array><string>com.adobe.pdf</string></array></dict></array>'
[ "$1" = daily ] || types=
# The one for trying things out has none, to be told apart in the Dock.
[ "$1" != daily ] || types="$types<key>CFBundleIconFile</key><string>icon</string>"
swift build -c release
app=".build/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Left by a signing that was broken off, it would spoil the next one.
rm -f "$app/Contents/MacOS/PageReader.cstemp"
cp Sources/PageText/Resources/words.txt "$app/Contents/Resources/"
[ "$1" != daily ] || cp Resources/icon.icns "$app/Contents/Resources/"
cp .build/release/PageReader "$app/Contents/MacOS/PageReader"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>PageReader</string>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$(cat VERSION)</string>
<key>CFBundleDevelopmentRegion</key><string>ja</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
$types
<!-- Ollama on this Mac is spoken to without encryption; nothing else is. -->
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
codesign --force --sign - "$app"
