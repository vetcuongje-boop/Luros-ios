#!/bin/sh
# Builds Island14's roothide .deb into dist/. Set:
#   CLANG      an Apple clang, such as a Swift toolchain's
#   TOOLCHAIN  the bin directory of theos's iOS toolchain (ld, lipo, ldid)
#   SDK        an iPhoneOS 16 SDK
set -eu
cd "$(dirname "$0")"
: "${CLANG:?}" "${TOOLCHAIN:?}" "${SDK:?}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
libraries="$work/stage/Library/MobileSubstrate/DynamicLibraries"
mkdir -p "$libraries" "$work/stage/DEBIAN" dist

# arm64e for SpringBoard and system apps, arm64 for App Store apps.
for arch in arm64 arm64e; do
    "$CLANG" -target "$arch-apple-ios16.0" -isysroot "$SDK" \
        -fobjc-arc -Os -Wall -Wextra -Wno-unused-parameter \
        -c Sources/Tweak.m -o "$work/$arch.o"
    "$TOOLCHAIN/ld" -dynamic -dylib -arch "$arch" -platform_version ios 16.0 16.5 -syslibroot "$SDK" \
        -install_name /Library/MobileSubstrate/DynamicLibraries/Island14.dylib \
        -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -lobjc -lSystem \
        -o "$work/$arch.dylib" "$work/$arch.o"
done
"$TOOLCHAIN/lipo" -create "$work/arm64.dylib" "$work/arm64e.dylib" -output "$libraries/Island14.dylib"
"$TOOLCHAIN/ldid" -S "$libraries/Island14.dylib"
cp Island14.plist "$libraries/"
cp control "$work/stage/DEBIAN/"
chmod -R u=rwX,go=rX "$work/stage"

version=$(sed -n 's/^Version: //p' control)
deb="dist/com.vetcuongje.island14_${version}_iphoneos-arm64e.deb"
dpkg-deb --root-owner-group -Zxz --build "$work/stage" "$deb"
dpkg-deb --contents "$deb"
