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
version=$(sed -n 's/^Version: //p' control)

# compile SOURCE OBJECT [FLAGS], for $arch
compile() {
    source=$1 object=$2
    shift 2
    "$CLANG" -target "$arch-apple-ios16.0" -isysroot "$SDK" \
        -fobjc-arc -Os -Wall -Wextra -Wno-unused-parameter -DIB_VERSION="\"$version\"" "$@" \
        -c "Sources/$source" -o "$work/$object-$arch.o"
}

# link NAME OBJECT... [FRAMEWORKS], into NAME.dylib for $arch
link() {
    name=$1
    shift
    "$TOOLCHAIN/ld" -dynamic -dylib -arch "$arch" -platform_version ios 16.0 16.5 -syslibroot "$SDK" \
        -install_name "/Library/MobileSubstrate/DynamicLibraries/$name.dylib" \
        -framework Foundation -framework CoreFoundation -lobjc -lSystem \
        -o "$work/$name-$arch.dylib" "$@"
}

# arm64e for SpringBoard and system apps, arm64 for App Store apps.
for arch in arm64 arm64e; do
    compile Tweak.m Tweak
    compile Island.m Island
    # For replayd alone, which should not load UIKit.
    compile Island.m Daemons -DIB_DAEMON
    link Island14 "$work/Tweak-$arch.o" "$work/Island-$arch.o" \
        -framework UIKit -framework QuartzCore -framework CoreGraphics
    link Island14Daemons "$work/Daemons-$arch.o"
done
for name in Island14 Island14Daemons; do
    "$TOOLCHAIN/lipo" -create "$work/$name-arm64.dylib" "$work/$name-arm64e.dylib" -output "$work/$name.dylib"
    "$TOOLCHAIN/ldid" -S "$work/$name.dylib"
done

# A roothide jailbreak takes packages for iphoneos-arm64e, with files from /; a
# rootless one takes iphoneos-arm64, with files under /var/jb.
package() {
    stage="$work/$1"
    libraries="$stage$2/Library/MobileSubstrate/DynamicLibraries"
    mkdir -p "$libraries" "$stage/DEBIAN"
    cp "$work/Island14.dylib" "$work/Island14Daemons.dylib" Island14.plist Island14Daemons.plist "$libraries/"
    sed "s/^Architecture: .*/Architecture: $1/" control > "$stage/DEBIAN/control"
    chmod -R u=rwX,go=rX "$stage"
    deb="dist/com.vetcuongje.island14_${version}_$1.deb"
    dpkg-deb --root-owner-group -Zxz --build "$stage" "$deb"
    dpkg-deb --contents "$deb"
}
package iphoneos-arm64e ""
package iphoneos-arm64 /var/jb
