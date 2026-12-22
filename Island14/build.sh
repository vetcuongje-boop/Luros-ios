#!/bin/sh
# Builds Island14's .debs into dist/, one for roothide and one for rootless
# jailbreaks. Set:
#   CLANG      an Apple clang, such as a Swift toolchain's
#   TOOLCHAIN  the bin directory of theos's iOS toolchain (ld, lipo, ldid)
#   SDK        an iPhoneOS 16.5 SDK
set -eu
cd "$(dirname "$0")"
: "${CLANG:?}" "${TOOLCHAIN:?}" "${SDK:?}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p dist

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
"$TOOLCHAIN/lipo" -create "$work/arm64.dylib" "$work/arm64e.dylib" -output "$work/Island14.dylib"
"$TOOLCHAIN/ldid" -S "$work/Island14.dylib"

# A roothide jailbreak takes packages for iphoneos-arm64e, with files from /; a
# rootless one takes iphoneos-arm64, with files under /var/jb.
version=$(sed -n 's/^Version: //p' control)
package() {
    stage="$work/$1"
    libraries="$stage$2/Library/MobileSubstrate/DynamicLibraries"
    mkdir -p "$libraries" "$stage/DEBIAN"
    cp "$work/Island14.dylib" Island14.plist "$libraries/"
    sed "s/^Architecture: .*/Architecture: $1/" control > "$stage/DEBIAN/control"
    chmod -R u=rwX,go=rX "$stage"
    deb="dist/com.vetcuongje.island14_${version}_$1.deb"
    dpkg-deb --root-owner-group -Zxz --build "$stage" "$deb"
    dpkg-deb --contents "$deb"
}
package iphoneos-arm64e ""
package iphoneos-arm64 /var/jb
