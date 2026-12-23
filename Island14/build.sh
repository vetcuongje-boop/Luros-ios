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

# compile SOURCE... for $arch, into $work/NAME-$arch.o
compile() {
    for source; do
        "$CLANG" -target "$arch-apple-ios16.0" -isysroot "$SDK" \
            -fobjc-arc -Os -Wall -Wextra -Wno-unused-parameter -DIB_VERSION="\"$version\"" \
            -c "Sources/$source.m" -o "$work/$source-$arch.o"
    done
}

# link OUTPUT OBJECTS AND FLAGS..., for $arch
link() {
    output=$1
    shift
    "$TOOLCHAIN/ld" -dynamic -arch "$arch" -platform_version ios 16.0 16.5 -syslibroot "$SDK" \
        -framework Foundation -framework CoreFoundation -lobjc -lSystem -o "$work/$output" "$@"
}

# The tweak, and its page in Settings. arm64e for SpringBoard and system apps,
# arm64 for App Store apps.
for arch in arm64 arm64e; do
    compile Tweak Extras Rainbow Demo Dot ShowDraw ShowFrames Showcase Prefs Cache
    link "Island14-$arch.dylib" -dylib -install_name /Library/MobileSubstrate/DynamicLibraries/Island14.dylib \
        "$work/Tweak-$arch.o" "$work/Extras-$arch.o" "$work/Rainbow-$arch.o" "$work/Demo-$arch.o" "$work/Dot-$arch.o" \
        "$work/ShowDraw-$arch.o" "$work/ShowFrames-$arch.o" "$work/Showcase-$arch.o" \
        -framework UIKit -framework QuartzCore -framework CoreGraphics
    link "Island14Prefs-$arch" -bundle "$work/Prefs-$arch.o" "$work/Cache-$arch.o" "$work/ShowDraw-$arch.o" "$work/ShowFrames-$arch.o" \
        -F"$SDK/System/Library/PrivateFrameworks" -framework Preferences \
        -framework UIKit -framework QuartzCore -framework CoreGraphics -framework LocalAuthentication
done
for name in Island14.dylib Island14Prefs; do
    case $name in
        *.dylib) thin="$work/${name%.dylib}" suffix=.dylib ;;
        *) thin="$work/$name" suffix= ;;
    esac
    "$TOOLCHAIN/lipo" -create "$thin-arm64$suffix" "$thin-arm64e$suffix" -output "$work/$name"
    "$TOOLCHAIN/ldid" -S "$work/$name"
done

# The helper that turns the island on, run by the package's scripts as root.
# arm64 runs on every iPhone.
arch=arm64
compile Gestalt Cache
link island14-gestalt "$work/Gestalt-$arch.o" "$work/Cache-$arch.o"
"$TOOLCHAIN/ldid" -S"$PWD/entitlements.plist" "$work/island14-gestalt"

# A roothide jailbreak takes packages for iphoneos-arm64e, with files from /; a
# rootless one takes iphoneos-arm64, with files under /var/jb.
package() {
    stage="$work/$1"
    libraries="$stage$2/Library/MobileSubstrate/DynamicLibraries"
    bundle="$stage$2/Library/PreferenceBundles/Island14Prefs.bundle"
    entries="$stage$2/Library/PreferenceLoader/Preferences"
    mkdir -p "$libraries" "$bundle" "$entries" "$stage$2/usr/libexec" "$stage/DEBIAN"
    cp "$work/Island14.dylib" Island14.plist "$libraries/"
    cp "$work/Island14Prefs" Prefs/Info.plist Prefs/icon*.png "$bundle/"
    cp Prefs/entry.plist "$entries/Island14.plist"
    cp "$work/island14-gestalt" "$stage$2/usr/libexec/"
    sed "s/^Architecture: .*/Architecture: $1/" control > "$stage/DEBIAN/control"
    chmod -R u=rwX,go=rX "$stage"
    # The scripts run with the jailbreak's shell, on its files.
    for script in postinst prerm; do
        sed -e "1s|.*|#!$2/bin/sh|" -e "s|@JB@|$2|g" "scripts/$script" > "$stage/DEBIAN/$script"
        chmod 0755 "$stage/DEBIAN/$script"
    done
    deb="dist/com.vetcuongje.island14_${version}_$1.deb"
    dpkg-deb --root-owner-group -Zxz --build "$stage" "$deb"
    dpkg-deb --contents "$deb"
}
package iphoneos-arm64e ""
package iphoneos-arm64 /var/jb
