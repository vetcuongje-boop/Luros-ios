#!/usr/bin/env python3
"""Build the multi-tweak Sileo/Cydia APT repo 'lvc38' in repo/.

Usage: python3 repo/generate.py [path/to/private.key]

Sources of .deb files:
  - Island14/dist/*.deb and iOS27Spoof/dist/*.deb (CI-built packages):
    only the newest version of each (Package, Architecture) is copied into repo/debs/.
  - repo/debs/*.deb: any other tweak .deb dropped here is published as-is.

CydiaIcon.png at repo/ root is the source icon shown by Sileo/Cydia next to
"lvc38"; it is also used as the default Icon for packages without one.

The private key is optional and never committed: when given (or found at
repo/.private.key), Release is signed into InRelease and Release.gpg and the
public key is written to repo/public.asc and repo/pubkey.gpg.
"""
import datetime
import gzip
import hashlib
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = ROOT / "repo"
DEBS = REPO / "debs"
DISTS = [ROOT / "Island14" / "dist", ROOT / "iOS27Spoof" / "dist"]
PRIVATE = REPO / ".private.key"
SITE_URL = "https://vetcuongje-boop.github.io"
ICON_URL = f"{SITE_URL}/CydiaIcon.png"


def field(deb: Path, key: str) -> str:
    return subprocess.check_output(["dpkg-deb", "-f", str(deb), key], text=True).strip()


def hashes(data: bytes) -> dict:
    return {
        "MD5Sum": hashlib.md5(data).hexdigest(),
        "SHA1": hashlib.sha1(data).hexdigest(),
        "SHA256": hashlib.sha256(data).hexdigest(),
    }


def vkey(version: str):
    return [int(x) for x in re.findall(r"\d+", version)]


def collect_debs():
    DEBS.mkdir(parents=True, exist_ok=True)
    newest = {}
    for dist in DISTS:
        for deb in sorted(dist.glob("*.deb")):
            ident = (field(deb, "Package"), field(deb, "Architecture"))
            version = field(deb, "Version")
            if ident not in newest or vkey(version) > vkey(newest[ident][0]):
                newest[ident] = (version, deb)
    for version, deb in newest.values():
        shutil.copy2(deb, DEBS / deb.name)
        print(f"Packaged {deb.name} (v{version})")
    return sorted(DEBS.glob("*.deb"))


def stanza(deb: Path) -> str:
    ctrl = subprocess.check_output(["dpkg-deb", "-f", str(deb)], text=True)
    data = deb.read_bytes()
    h = hashes(data)
    lines = [ln.rstrip() for ln in ctrl.splitlines() if ln.strip()]
    if not any(ln.lower().startswith("icon:") for ln in lines):
        lines.append(f"Icon: {ICON_URL}")
    lines += [
        f"Filename: debs/{deb.name}",
        f"Size: {len(data)}",
        f"MD5sum: {h['MD5Sum']}",
        f"SHA1: {h['SHA1']}",
        f"SHA256: {h['SHA256']}",
        "Section: Tweaks",
        "Priority: Optional",
        f"Homepage: {SITE_URL}",
    ]
    return "\n".join(lines) + "\n\n"


def release(packages: bytes, packages_gz: bytes, archs: list) -> str:
    hp, hg = hashes(packages), hashes(packages_gz)
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%a, %d %b %Y %H:%M:%S UTC")
    lines = [
        "Origin: lvc38",
        "Label: lvc38",
        "Suite: stable",
        "Codename: lvc38",
        "Date: " + now,
        "Architectures: " + " ".join(archs),
        "Components: main",
        "Description: Kho lvc38 - tong hop nhieu tweak iOS",
    ]
    for kind in ("MD5Sum", "SHA1", "SHA256"):
        for name, data, h in (("Packages", packages, hp), ("Packages.gz", packages_gz, hg)):
            lines.append(f" {kind.lower()}: {h[kind]} {len(data)} {name}")
    return "\n".join(lines) + "\n"


def sign(release_text: str, key_path: Path):
    try:
        import pgpy
        from pgpy.constants import (CompressionAlgorithm, HashAlgorithm,
                                    KeyFlags, PubKeyAlgorithm, SymmetricKeyAlgorithm)
    except ImportError:
        raise SystemExit("Install pgpy to sign: pip3 install pgpy")

    if key_path.exists():
        key, _ = pgpy.PGPKey.from_file(str(key_path))
    else:
        key = pgpy.PGPKey.new(PubKeyAlgorithm.RSAEncryptOrSign, 2048)
        key.add_uid(
            pgpy.PGPUID.new("lvc38", email="vetcuongje@gmail.com"),
            usage={KeyFlags.Sign},
            hashes=[HashAlgorithm.SHA256],
            ciphers=[SymmetricKeyAlgorithm.AES256],
            compression=[CompressionAlgorithm.ZLIB],
        )
        key_path.write_text(str(key))
        key_path.chmod(0o600)

    (REPO / "public.asc").write_text(str(key.pubkey))
    (REPO / "pubkey.gpg").write_bytes(bytes(key.pubkey))

    # Detached signature (Release.gpg), hashed over the exact Release bytes.
    raw = release_text.encode()
    sig = str(key.sign(raw))
    body = sig.split("-----BEGIN PGP SIGNATURE-----", 1)[1].split("-----END PGP SIGNATURE-----", 1)[0].strip()
    (REPO / "Release.gpg").write_text("-----BEGIN PGP SIGNATURE-----\n\n" + body + "\n-----END PGP SIGNATURE-----\n")
    # Clearsigned InRelease: gpgv canonicalises line endings to CRLF and drops
    # the final line break before hashing the cleartext.
    body_sig = key.sign(raw.replace(b"\n", b"\r\n").rstrip(b"\r\n"))
    body = str(body_sig).split("-----BEGIN PGP SIGNATURE-----", 1)[1].split("-----END PGP SIGNATURE-----", 1)[0].strip()
    (REPO / "InRelease").write_text(
        "-----BEGIN PGP SIGNED MESSAGE-----\nHash: SHA256\n\n"
        + release_text
        + "-----BEGIN PGP SIGNATURE-----\n\n" + body + "\n-----END PGP SIGNATURE-----\n"
    )
    print("Signed with key ID", str(key.fingerprint)[-16:])


def main():
    key_path = Path(sys.argv[1]) if len(sys.argv) > 1 else PRIVATE
    debs = collect_debs()
    if not debs:
        raise SystemExit("No .deb files found in Island14/dist/ or repo/debs/")
    archs = sorted({field(d, "Architecture") for d in debs})
    packages = "".join(stanza(d) for d in debs).encode()
    packages_gz = gzip.compress(packages, mtime=0)
    (REPO / "Packages").write_bytes(packages)
    (REPO / "Packages.gz").write_bytes(packages_gz)
    text = release(packages, packages_gz, archs)
    (REPO / "Release").write_text(text)
    if key_path.exists():
        sign(text, key_path)
    else:
        print("No private key; published unsigned Release (Sileo will ask to trust).")


if __name__ == "__main__":
    main()
