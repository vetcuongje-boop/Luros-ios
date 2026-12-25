#!/usr/bin/env python3
"""Build the Sileo/Cydia APT repo in repo/ from Island14/dist/*.deb.

Usage: python3 repo/generate.py [path/to/private.key]

The private key is optional and never committed: when given (or found at
repo/.private.key), Release is signed into InRelease and Release.gpg and the
public key is written to repo/public.asc and repo/pubkey.gpg.
"""
import datetime
import gzip
import hashlib
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = ROOT / "repo"
DEBS = REPO / "debs"
DIST = ROOT / "Island14" / "dist"
PRIVATE = REPO / ".private.key"


def field(deb: Path, key: str) -> str:
    out = subprocess.check_output(["dpkg-deb", "-f", str(deb), key], text=True).strip()
    return out


def hashes(data: bytes) -> dict:
    return {
        "MD5Sum": hashlib.md5(data).hexdigest(),
        "SHA1": hashlib.sha1(data).hexdigest(),
        "SHA256": hashlib.sha256(data).hexdigest(),
    }


def latest_debs():
    files = sorted(DIST.glob("com.vetcuongje.island14_*.deb"))
    if not files:
        raise SystemExit("No .deb files in Island14/dist/")
    versions = [field(f, "Version") for f in files]
    newest = max(versions, key=lambda v: [int(x) for x in re.findall(r"\d+", v)])
    return [(f, v) for f, v in zip(files, versions) if v == newest]


def stanza(deb: Path) -> str:
    ctrl = subprocess.check_output(["dpkg-deb", "-f", str(deb)], text=True)
    data = deb.read_bytes()
    h = hashes(data)
    lines = [ln.rstrip() for ln in ctrl.splitlines() if ln.strip()]
    lines += [
        f"Filename: debs/{deb.name}",
        f"Size: {len(data)}",
        f"MD5sum: {h['MD5Sum']}",
        f"SHA1: {h['SHA1']}",
        f"SHA256: {h['SHA256']}",
        "Section: Tweaks",
        "Priority: Optional",
        "Homepage: https://github.com/vetcuongje-boop/Luros-ios",
    ]
    return "\n".join(lines) + "\n\n"


def release(packages: bytes, packages_gz: bytes) -> str:
    hp, hg = hashes(packages), hashes(packages_gz)
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%a, %d %b %Y %H:%M:%S UTC")
    lines = [
        "Origin: Island14",
        "Label: Island14",
        "Suite: stable",
        "Codename: island14",
        "Date: " + now,
        "Architectures: iphoneos-arm64 iphoneos-arm64e",
        "Components: main",
        "Description: Island14 Dynamic Island tweaks for iPhone X to 15",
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
            pgpy.PGPUID.new("Island14 Repo", email="vetcuongje@gmail.com"),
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
    DEBS.mkdir(parents=True, exist_ok=True)
    for old in DEBS.glob("*.deb"):
        old.unlink()
    chosen = latest_debs()
    for deb, version in chosen:
        shutil.copy2(deb, DEBS / deb.name)
        print(f"Packaged {deb.name} (v{version})")

    packages = "".join(stanza(DEBS / deb.name) for deb, _ in chosen).encode()
    packages_gz = gzip.compress(packages, mtime=0)
    (REPO / "Packages").write_bytes(packages)
    (REPO / "Packages.gz").write_bytes(packages_gz)
    text = release(packages, packages_gz)
    (REPO / "Release").write_text(text)
    if key_path.exists():
        sign(text, key_path)
    else:
        print("No private key; published unsigned Release (Sileo will ask to trust).")


if __name__ == "__main__":
    main()
