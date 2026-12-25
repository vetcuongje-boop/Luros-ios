#!/bin/sh
# Builds iOS27Spoof's .debs into dist/, one for RootHide and one for rootless.
# Set CLANG (Apple clang), TOOLCHAIN (theos toolchain bin), SDK (iPhoneOS 16.5 SDK).
set -eu
cd "$(dirname "$0")"
: "${CLANG:?}" "${TOOLCHAIN:?}" "${SDK:?}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p dist
version=$(sed -n 's/^Version: //p' control)

compile() {
    arch=$1
    shift
    for source; do
        "$CLANG" -target "$arch-apple-ios15.0" -isysroot "$SDK" \
            -fobjc-arc -Os -Wall -Wextra -Wno-unused-parameter -DIS_VERSION=\"$version\" \
            -c "Sources/$source.m" -o "$work/$source-$arch.o"
    done
}

link() {
    output=$1
    arch=$2
    shift 2
    "$TOOLCHAIN/ld" -dynamic -arch "$arch" -platform_version ios 15.0 16.5 -syslibroot "$SDK" \
        -framework Foundation -framework CoreFoundation -framework UIKit -lobjc -lSystem \
        -o "$work/$output" "$@"
}

for arch in arm64 arm64e; do
    compile "$arch" Fishhook State Tweak
    link "iOS27Spoof-$arch.dylib" "$arch" -dylib \
        -install_name /Library/MobileSubstrate/DynamicLibraries/iOS27Spoof.dylib \
        "$work/Fishhook-$arch.o" "$work/State-$arch.o" "$work/Tweak-$arch.o"

    compile "$arch" State Prefs
    link "iOS27SpoofPrefs-$arch" "$arch" -bundle \
        "$work/State-$arch.o" "$work/Prefs-$arch.o" \
        -F"$SDK/System/Library/PrivateFrameworks" -framework Preferences \
        -framework MobileCoreServices
done

for name in iOS27Spoof.dylib iOS27SpoofPrefs; do
    case $name in
        *.dylib) thin="$work/${name%.dylib}" suffix=.dylib ;;
        *) thin="$work/$name" suffix= ;;
    esac
    "$TOOLCHAIN/lipo" -create "$thin-arm64$suffix" "$thin-arm64e$suffix" -output "$work/$name"
    "$TOOLCHAIN/ldid" -S "$work/$name"
done

package() {
    stage="$work/$1"
    libraries="$stage$2/Library/MobileSubstrate/DynamicLibraries"
    bundle="$stage$2/Library/PreferenceBundles/iOS27SpoofPrefs.bundle"
    entries="$stage$2/Library/PreferenceLoader/Preferences"
    mkdir -p "$libraries" "$bundle" "$entries" "$stage/DEBIAN"
    cp "$work/iOS27Spoof.dylib" iOS27Spoof.plist "$libraries/"
    cp "$work/iOS27SpoofPrefs" Prefs/Info.plist Prefs/icon*.png "$bundle/"
    cp Prefs/entry.plist "$entries/iOS27Spoof.plist"
    sed "s/^Architecture: .*/Architecture: $1/" control > "$stage/DEBIAN/control"
    chmod -R u=rwX,go=rX "$stage"
    deb="dist/com.lvc38.ios27spoof_${version}_$1.deb"
    dpkg-deb --root-owner-group -Zxz --build "$stage" "$deb"
    dpkg-deb --contents "$deb"
}
package iphoneos-arm64e ""
package iphoneos-arm64 /var/jb
