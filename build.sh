#!/bin/sh
# ./build.sh          build build/DeskNum.app
# ./build.sh test     run the logic tests
# ./build.sh install  build, put DeskNum.app in /Applications, and start it
# ./build.sh dmg      build build/DeskNum.dmg to install by drag and drop
# ./build.sh pkg      build build/DeskNum.pkg, the installer on GitHub
set -eu
cd "$(dirname "$0")"
APP=build/DeskNum.app
SWIFTC="swiftc -swift-version 5 -target arm64-apple-macosx27.0"
mkdir -p build

if [ "${1:-}" = test ]; then
    $SWIFTC $(ls Sources/*.swift | grep -v /main.swift) Tests/main.swift -o build/tests
    exec build/tests
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/"
cp AppIcon.icns "$APP/Contents/Resources/"
$SWIFTC -Osize -wmo Sources/*.swift -o "$APP/Contents/MacOS/DeskNum"
strip -x "$APP/Contents/MacOS/DeskNum"

# A real identity keeps the Accessibility grant across rebuilds. Ad-hoc does not.
# The release workflow sets SIGN_IDENTITY and SIGN_KEYCHAIN to use its own certificate.
IDENTITY=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application|Apple Development/ {print $2; exit}')}
codesign --force --sign "${IDENTITY:--}" ${SIGN_KEYCHAIN:+--keychain "$SIGN_KEYCHAIN"} "$APP"
echo "Built $APP"

case "${1:-}" in
install)
    pkill -x DeskNum && sleep 1 || true
    rm -rf /Applications/DeskNum.app
    mv "$APP" /Applications/  # not a copy: macOS must find only one DeskNum
    open /Applications/DeskNum.app
    echo "Installed and started /Applications/DeskNum.app"
    ;;
dmg)
    rm -rf build/dmg
    mkdir build/dmg
    mv "$APP" build/dmg/
    ln -s /Applications build/dmg/Applications
    hdiutil create -quiet -ov -volname DeskNum -srcfolder build/dmg -format UDZO build/DeskNum.dmg
    rm -rf build/dmg
    echo "Built build/DeskNum.dmg"
    ;;
pkg)
    rm -rf build/pkg build/DeskNum.pkg
    mkdir build/pkg
    mv "$APP" build/pkg/
    pkgbuild --quiet --analyze --root build/pkg build/pkg.plist
    # Always install to /Applications, even if there is a DeskNum somewhere else,
    # and replace any version that is there.
    plutil -replace 0.BundleIsRelocatable -bool NO build/pkg.plist
    plutil -replace 0.BundleIsVersionChecked -bool NO build/pkg.plist
    pkgbuild --quiet --root build/pkg --component-plist build/pkg.plist \
        --identifier local.desknum.pkg --min-os-version 27.0 --install-location /Applications \
        --version "$(plutil -extract CFBundleShortVersionString raw Info.plist)" build/DeskNum.pkg
    rm -rf build/pkg build/pkg.plist
    echo "Built build/DeskNum.pkg"
    ;;
esac
