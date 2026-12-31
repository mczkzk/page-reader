#!/bin/sh
# Puts "Page Reader.app" into /Applications, signed with the certificate for development on this Mac.
# macOS remembers by the signature what the app may do (read an external disk), so it goes on
# asking once and not after every update. It asks for the keychain password: choose "Allow", not
# "Always Allow", or any program could sign with the key from then on.
set -e
cd "$(dirname "$0")"
identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')
if [ -z "$identity" ]; then echo "No certificate for development on this Mac." >&2; exit 1; fi
if pgrep -f "^/Applications/Page Reader.app/" > /dev/null; then echo "Quit Page Reader first." >&2; exit 1; fi
./build-app.sh daily
codesign --force --sign "$identity" ".build/Page Reader.app"
codesign --verify --strict ".build/Page Reader.app"
ditto ".build/Page Reader.app" "/Applications/Page Reader.app"
codesign --verify --strict "/Applications/Page Reader.app"
echo "Installed version $(cat VERSION)."
