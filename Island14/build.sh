#!/bin/sh
# Builds Island14's roothide .deb into dist/.
# Needs Xcode and dpkg (brew install dpkg).
set -eu
cd "$(dirname "$0")"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
libraries="$stage/Library/MobileSubstrate/DynamicLibraries"
mkdir -p "$libraries" "$stage/DEBIAN" dist

# arm64e for SpringBoard and system apps, arm64 for App Store apps.
xcrun --sdk iphoneos clang -arch arm64 -arch arm64e -miphoneos-version-min=16.0 \
    -fobjc-arc -Os -Wall -Wextra -Wno-unused-parameter -dynamiclib \
    -install_name /Library/MobileSubstrate/DynamicLibraries/Island14.dylib \
    -framework Foundation -framework UIKit -framework QuartzCore \
    -o "$libraries/Island14.dylib" Sources/Tweak.m
codesign --force --sign - "$libraries/Island14.dylib"
cp Island14.plist "$libraries/"
cp control "$stage/DEBIAN/"
chmod -R u=rwX,go=rX "$stage"

version=$(sed -n 's/^Version: //p' control)
deb="dist/com.vetcuongje.island14_${version}_iphoneos-arm64e.deb"
dpkg-deb --root-owner-group -Zxz --build "$stage" "$deb"
lipo -detailed_info "$libraries/Island14.dylib"
dpkg-deb --contents "$deb"
