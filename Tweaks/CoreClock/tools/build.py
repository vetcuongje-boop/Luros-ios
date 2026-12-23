#!/usr/bin/env python3
"""Builds the binaries and the .deb on Linux, without Xcode or Theos.

    python3 tools/build.py WORK

WORK holds what the build needs:
    v/                      a venv with ziglang (its clang targets arm64e), pyyaml, pillow
    sdks/iPhoneOS16.5.sdk   from github.com/theos/sdks
    cctools-port/           ld64 of github.com/tpoechtrager/cctools-port, built
    pre/lib                 the libdispatch that ld64 runs with

ld64 is built without libtapi, so it cannot read the SDK's .tbd files. Each
library is linked against a stub instead, made here from the .tbd: only the
symbols that are used, each checked to exist in the arm64e library.
"""
import os
import plistlib
import shutil
import struct
import subprocess
import sys
from pathlib import Path

import yaml

HERE = Path(__file__).resolve().parent.parent
WORK = Path(sys.argv[1]).resolve()
SDK = WORK / "sdks/iPhoneOS16.5.sdk"
OUT = WORK / "out"
LD = WORK / "cctools-port/cctools/ld64/src/ld/ld"
ENV = dict(os.environ, LD_LIBRARY_PATH=str(WORK / "pre/lib"))
PYTHON = sys.executable
ZIG = subprocess.check_output([PYTHON, "-c", "import ziglang,os;print(os.path.dirname(ziglang.__file__))"], text=True).strip()
VERSION = next(l.split()[1] for l in (HERE / "control").read_text().splitlines() if l.startswith("Version:"))
# ld64 insists on libSystem, except for a library with this name.
EXEMPT = b"/usr/lib/libobjc-trampolines.dylib"

for tag in ("!tapi-tbd", "!tapi-tbd-v3"):
    yaml.SafeLoader.add_constructor(tag, lambda loader, node: loader.construct_mapping(node, True))

FRAMEWORK = "/System/Library/Frameworks/{0}.framework/{0}"
PRIVATE = "/System/Library/PrivateFrameworks/{0}.framework/{0}"
COMMON = ["/usr/lib/libSystem.B.dylib", "/usr/lib/libobjc.A.dylib"] + [
    FRAMEWORK.format(name) for name in ("CoreFoundation", "Foundation", "CoreGraphics", "UIKit")]
SHARED = ["CCSettingsTable.m"]
TARGETS = [
    # path in the package, sources, libraries
    ("/Library/MobileSubstrate/DynamicLibraries/CoreClock.dylib",
     ["Panel.m", "CCSampler.m", "CCDevice.m", "CCIOKit.m", "CCForce.m", "CCHeat.m",
      "CCGovernor.m", "CCCheck.m"], COMMON),
    ("/Library/MobileSubstrate/DynamicLibraries/CoreClockPower.dylib", ["Power.m", "CCIOKit.m", "CCHeat.m"], COMMON),
    ("/Library/MobileSubstrate/DynamicLibraries/CoreClockFPS.dylib", ["FPS.m"], COMMON),
    ("/Library/PreferenceBundles/CoreClock.bundle/CoreClock",
     ["Preferences.m"] + SHARED, COMMON + [PRIVATE.format("Preferences")]),
    ("/Library/ControlCenter/Bundles/CoreClockModule.bundle/CoreClockModule",
     ["Module.m"] + SHARED, COMMON + [PRIVATE.format("ControlCenterUIKit")]),
]


def run(*command):
    done = subprocess.run([str(c) for c in command], env=ENV, capture_output=True, text=True)
    output = "\n".join(l for l in (done.stdout + done.stderr).splitlines() if "-F/System/Library/Frameworks" not in l)
    if output:
        print(output)
    if done.returncode:
        sys.exit(f"failed: {' '.join(map(str, command))}")


def clang(*arguments):
    run(PYTHON, "-m", "ziglang", "clang", "-target", "arm64e-apple-ios16.0", "-isysroot", SDK, *arguments)


def undefined(path):
    data = Path(path).read_bytes()
    found, at = set(), 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        command, size = struct.unpack_from("<II", data, at)
        if command == 2:
            symbols, count, strings = struct.unpack_from("<III", data, at + 8)
            for i in range(count):
                name, kind = struct.unpack_from("<IB", data, symbols + 16 * i)
                if kind & 0xE0 == 0 and kind & 0xE == 0 and kind & 1:
                    found.add(data[strings + name:data.index(b"\0", strings + name)].decode())
        at += size
    return found


def defined(path):
    data = Path(path).read_bytes()
    found, at = set(), 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        command, size = struct.unpack_from("<II", data, at)
        if command == 2:
            symbols, count, strings = struct.unpack_from("<III", data, at + 8)
            for i in range(count):
                name, kind = struct.unpack_from("<IB", data, symbols + 16 * i)
                if kind & 0xE0 == 0 and kind & 0xE == 0xE and kind & 1:
                    found.add(data[strings + name:data.index(b"\0", strings + name)].decode())
        at += size
    return found


def exports(library):
    """What the arm64e library has, with what it re-exports."""
    path = SDK / library.lstrip("/")
    path = path.with_suffix(".tbd") if path.suffix == ".dylib" else Path(str(path) + ".tbd")
    found = set()
    for document in yaml.safe_load_all(path.read_text()):
        for key in ("exports", "reexports"):
            for entry in document.get(key) or []:
                if "arm64e-ios" not in entry.get("targets", []) and "arm64e" not in entry.get("archs", []):
                    continue
                found |= set(map(str, entry.get("symbols", []))) | set(map(str, entry.get("weak-symbols", [])))
                for name in entry.get("objc-classes", []):
                    found |= {"_OBJC_CLASS_$_" + name, "_OBJC_METACLASS_$_" + name}
                found |= {"_OBJC_IVAR_$_" + name for name in entry.get("objc-ivars", [])}
                found |= {"_OBJC_EHTYPE_$_" + name for name in entry.get("objc-eh-types", [])}
    return found


EXPORTS = {}


def link(objects, libraries, install_name, output, scratch):
    needed = set().union(*map(undefined, objects)) - set().union(*map(defined, objects)) - {"___dso_handle"}
    needed = {n for n in needed if "msgSend$" not in n}
    stubs = []
    for i, library in enumerate(libraries):
        if library not in EXPORTS:
            EXPORTS[library] = exports(library)
        mine = sorted(needed & EXPORTS[library])
        needed -= set(mine)
        if i == 0:
            mine.append("dyld_stub_binder")
        elif not mine:
            continue
        source, compiled, stub = (scratch / f"stub{i}{ext}" for ext in (".s", ".o", ".dylib"))
        source.write_text(".section __TEXT,__text\n" + "".join(
            f'.globl "{m}"\n.p2align 3\n"{m}":\n.quad 0\n' for m in mine) + ".subsections_via_symbols\n")
        clang("-c", source, "-o", compiled)
        run(LD, "-dylib", "-arch", "arm64e", "-platform_version", "ios", "16.0", "16.5", "-install_name",
            library if i else EXEMPT.decode(), "-o", stub, compiled, *stubs[:1])
        if i == 0:
            data = stub.read_bytes()
            assert data.count(EXEMPT) == 1
            stub.write_bytes(data.replace(EXEMPT, library.encode().ljust(len(EXEMPT), b"\0")))
        stubs.append(stub)
        print(f"  {library}: {len(mine)}")
    if needed:
        sys.exit(f"not in any library: {sorted(needed)}")
    run(LD, "-dylib", "-arch", "arm64e", "-platform_version", "ios", "16.0", "16.5", "-install_name", install_name,
        "-dead_strip", "-x", "-o", output, *objects, *stubs)


def write_plist(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(plistlib.dumps(content))


def main():
    shutil.rmtree(OUT, ignore_errors=True)
    package = OUT / "package"
    for path, sources, libraries in TARGETS:
        name = Path(path).name
        print(path)
        scratch = OUT / name
        scratch.mkdir(parents=True)
        objects = []
        for source in sources:
            compiled = scratch / (source + ".o")
            clang("-isystem", f"{ZIG}/lib/include", "-Wall", "-Wextra", "-Werror", "-Wno-unused-function",
                  "-fno-ptrauth-objc-class-ro", "-fobjc-arc", "-fvisibility=hidden", "-O2", "-c",
                  HERE / "Sources" / source, "-o", compiled)
            objects.append(compiled)
        link(objects, libraries, path, scratch / "linked", scratch)
        target = package / path.lstrip("/")
        target.parent.mkdir(parents=True, exist_ok=True)
        run(PYTHON, HERE / "tools/sign.py", scratch / "linked", target, name)
        target.chmod(0o755)

    for name in ("CoreClock.plist", "CoreClockPower.plist", "CoreClockFPS.plist"):
        shutil.copy(HERE / name, package / "Library/MobileSubstrate/DynamicLibraries" / name)
    bundle = {
        "CFBundleDevelopmentRegion": "vi",
        "CFBundleName": "CoreClock",
        "CFBundleDisplayName": "CoreClock",
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundlePackageType": "BNDL",
        "CFBundleShortVersionString": VERSION,
        "CFBundleVersion": VERSION,
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "MinimumOSVersion": "16.0",
        "UIDeviceFamily": [1, 2],
    }
    size = {"Width": 1, "Height": 1}
    preferences = package / "Library/PreferenceBundles/CoreClock.bundle"
    write_plist(preferences / "Info.plist", bundle | {
        "CFBundleIdentifier": "com.vetcuongje.coreclock.preferences",
        "CFBundleExecutable": "CoreClock",
        "NSPrincipalClass": "CoreClockPreferencesController",
    })
    module = package / "Library/ControlCenter/Bundles/CoreClockModule.bundle"
    write_plist(module / "Info.plist", bundle | {
        "CFBundleIdentifier": "com.vetcuongje.coreclock.module",
        "CFBundleExecutable": "CoreClockModule",
        "NSPrincipalClass": "CoreClockModule",
        "CCSGetModuleSizeAtRuntime": False,
        "CCSModuleSize": {"Portrait": size, "Landscape": size},
    })
    write_plist(package / "Library/PreferenceLoader/Preferences/CoreClock.plist", {"entry": {
        "bundle": "CoreClock",
        "cell": "PSLinkCell",
        "detail": "CoreClockPreferencesController",
        "icon": "icon.png",
        "isController": True,
        "label": "CoreClock",
    }})
    for scale in ("@2x", "@3x"):
        shutil.copy(HERE / f"Resources/icon{scale}.png", preferences / f"icon{scale}.png")
        shutil.copy(HERE / f"Resources/icon{scale}.png", module / f"SettingsIcon{scale}.png")
    shutil.copy(HERE / "Resources/icon.png", preferences / "icon.png")

    (package / "DEBIAN").mkdir()
    shutil.copy(HERE / "control", package / "DEBIAN/control")
    for path in package.rglob("*"):
        path.chmod(0o755 if path.is_dir() or path.suffix in ("", ".dylib") and path.name != "control" else 0o644)
    deb = HERE / f"com.vetcuongje.coreclock_{VERSION}_iphoneos-arm64e.deb"
    run("dpkg-deb", "--root-owner-group", "-Zgzip", "-b", package, deb)


main()
