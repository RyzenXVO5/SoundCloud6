#!/usr/bin/env bash
set -euo pipefail

# Build both .deb (for Cydia/dpkg/iFile) and .ipa (for AppSync Unified + 3uTools/iFunBox)
make clean
make package FINALPACKAGE=1

APP_BUNDLE=".theos/_/Applications/SoundCloud6.app"
if [ ! -d "$APP_BUNDLE" ]; then
    echo "Error: $APP_BUNDLE not found!"
    exit 1
fi

rm -rf dist Payload
mkdir -p dist Payload
cp -R "$APP_BUNDLE" Payload/SoundCloud6.app
zip -qr dist/SoundCloud6-iOS6.ipa Payload
rm -rf Payload

cp packages/*.deb dist/ 2>/dev/null || true

echo "Build complete! Output files in dist/:"
ls -lh dist/
