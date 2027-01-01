#!/usr/bin/env python3
"""Puts one named OTA zip online for phones: delivery/publish_ota.py ZIP

Run by hand on the tower, for a build that passed its tests (readme.md). Uploads the zip, then the device's builds
list naming it and the build before it, then deletes the zips the list no longer names, so a phone never reads a
list whose zip isn't there yet. Refuses a zip that no phone would take: built for another device than its name says,
not newer than the newest listed, or of another release type than our phones'. And one that changes Google's
rollback version, or doesn't show it: a phone could lose one of its slots for good.
"""
import bz2
import hashlib
import json
import logging
import lzma
import re
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path
from typing import Iterator, Protocol

HOST = "ota.otium.run"
BUCKET = "otium-ota"
# Reason: the Updater deletes a half-done download of any build the list stops naming, so the one before stays
KEEP = 2
# Our phones' ro.lineage.releasetype: the builder's RELEASE_TYPE, which rom leaves at its default
RELEASE_TYPE = "UNOFFICIAL"
# How the builder names a zip; the Updater's version and type come from here, as on Lineage's own server
NAME = re.compile(r"lineage-(?P<version>[0-9.]+)-[0-9]{8}-(?P<type>[A-Za-z]+)-(?P<device>[A-Za-z0-9_]+)\.zip")
METADATA = "META-INF/com/android/metadata"
# Google's boot parts that carry a rollback version, by partition, and the magic each one's header starts with
BOOT_PARTS = {"bl1": b"APBL", "pbl": b"EPBL", "bl2": b"BL2\0", "abl": b"ABL\0", "bl31": b"BL31", "gsa_bl1": b"GSA1",
              "gsa": b"GSAF", "ldfw": b"LDFW", "tzsw": b"TZSW"}
# The rollback version phones have before their first build from here. shiba: Google's own since May 2025
FIRST_ROLLBACK = {"shiba": 3}
# How update_engine packs an operation's data, by its type. Reason: the builder takes the smallest for each one
UNPACK = {0: bytes, 1: bz2.decompress, 8: lzma.decompress}

log = logging.getLogger("publish_ota")


class Store(Protocol):
    def read(self, key: str) -> bytes | None: ...
    def put(self, path: Path, key: str, mime_type: str) -> None: ...
    def keys(self, prefix: str) -> list[str]: ...
    def delete(self, key: str) -> None: ...


class Bucket:
    """The bucket through s3cmd, which takes its key from AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY."""

    def __init__(self, name: str) -> None:
        self.url = f"s3://{name}/"

    def read(self, key: str) -> bytes | None:
        # Reason: s3cmd exits with the same code for a missing key as for a bad command line, so it looks first
        if key not in self.keys(key):
            return None
        return subprocess.run(["s3cmd", "get", self.url + key, "-"], check=True, capture_output=True).stdout

    def put(self, path: Path, key: str, mime_type: str) -> None:
        subprocess.run(["s3cmd", "put", "--no-preserve", f"--mime-type={mime_type}", str(path), self.url + key], check=True)

    def keys(self, prefix: str) -> list[str]:
        listing = subprocess.run(["s3cmd", "ls", "--recursive", self.url + prefix], check=True, capture_output=True, text=True)
        return [line.split(self.url, 1)[1] for line in listing.stdout.splitlines() if self.url in line]

    def delete(self, key: str) -> None:
        subprocess.run(["s3cmd", "del", self.url + key], check=True)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as f:
        while chunk := f.read(1 << 20):
            digest.update(chunk)
    return digest.hexdigest()


def varint(data: bytes, at: int) -> tuple[int, int]:
    """The protobuf number at this place, and the place after it."""
    value = shift = 0
    while True:
        byte = data[at]
        value |= (byte & 127) << shift
        at, shift = at + 1, shift + 7
        if byte < 128:
            return value, at


def fields(message: bytes) -> Iterator[tuple[int, int | bytes]]:
    """Number and value of each field in a protobuf message, as far as update_engine's manifest uses them."""
    at = 0
    while at < len(message):
        tag, at = varint(message, at)
        value, at = varint(message, at)
        assert tag & 7 in (0, 2), f"the payload's manifest has a field of type {tag & 7}"
        if tag & 7 == 2:
            value, at = message[at:at + value], at + value
        yield tag >> 3, value


def rollback(path: Path) -> dict[str, int]:
    """The rollback version in each of Google's boot parts. A phone's fuses take it over and then refuse older parts."""
    versions = {}
    with zipfile.ZipFile(path) as z, z.open("payload.bin") as payload:
        # update_engine's payload: magic, version, the sizes of manifest and signature, those two, then the data
        _, _, manifest_size, signature_size = struct.unpack(">4sQQI", payload.read(24))
        for number, partition in fields(payload.read(manifest_size)):
            # 13: a partition, with its name in 1 and its operations in 8
            name = dict(fields(partition)).get(1, b"").decode() if number == 13 else ""
            if name not in BOOT_PARTS:
                continue
            # Reason: a partition's first operation writes its start, and the header sits 0x400 behind that
            first = dict(fields(next(value for n, value in fields(partition) if n == 8)))
            payload.seek(24 + manifest_size + signature_size + first[2])
            start = UNPACK[first[1]](payload.read(first[3]))
            magic, layout, version = struct.unpack_from("<4s2I", start, 0x400)
            if (magic, layout) == (BOOT_PARTS[name], 2):
                versions[name] = version
    missing = sorted(BOOT_PARTS.keys() - versions.keys())
    assert not missing, f"{path.name} doesn't show the rollback version of {missing}, so nobody knows if it's safe"
    return versions


def build(path: Path) -> dict:
    """The zip as an entry of the builds list, in the shape Lineage 24's Updater parses (NetworkUpdate.kt)."""
    name = NAME.fullmatch(path.name)
    assert name, f"{path.name} isn't named like the builder's lineage-VERSION-DATE-TYPE-DEVICE.zip"
    with zipfile.ZipFile(path) as z:
        lines = z.read(METADATA).decode().splitlines()
    # Reason: the builder pads values with spaces so they can be rewritten in place
    meta = {k: v.strip() for k, _, v in (line.partition("=") for line in lines)}
    assert meta["pre-device"] == name["device"], f"{path.name} holds a build for {meta['pre-device']}"
    # Reason: the Updater only offers builds of the phone's own release type; any other would never show up
    assert name["type"] == RELEASE_TYPE, f"{path.name} is {name['type']}, our phones are {RELEASE_TYPE}"
    # Reason: it's the phone's ro.build.date.utc, which the Updater compares against
    timestamp = int(meta["post-timestamp"])
    file = {
        "filename": path.name,
        # Reason: the build time keeps a same-day rebuild, which gets the same name, from replacing a listed zip
        "url": f"https://{HOST}/files/{name['device']}/{timestamp}/{path.name}",
        "sha256": sha256(path),
        "size": path.stat().st_size,
        # Reason: a missing os_sdk_level counts as 0, and the Updater drops builds older than the phone's Android
        "os_sdk_level": int(meta["post-sdk-level"]),
        "os_patch_level": meta["post-security-patch-level"],
    }
    # Reason: with these ranges an A/B phone streams the update instead of storing the zip first
    if "ota-property-files" in meta:
        file["ota_property_files"] = meta["ota-property-files"]
    # Reason: rollback is ours, for the next build to compare with; the Updater skips fields it doesn't know
    return {"datetime": timestamp, "type": name["type"], "version": name["version"], "files": [file],
            "rollback": rollback(path)}


def key(entry: dict) -> str:
    return entry["files"][0]["url"].removeprefix(f"https://{HOST}/")


def publish(path: Path, store: Store) -> list[dict]:
    """Puts the zip and the list naming it online and deletes zips no longer named; gives back the new list."""
    new = build(path)
    device = NAME.fullmatch(path.name)["device"]
    list_key = f"api/v2/devices/{device}/builds"
    listed = sorted(json.loads(store.read(list_key) or b"[]"), key=lambda b: b["datetime"], reverse=True)
    # Reason: phones only take a build newer than theirs, so an older one would sit in the list unused
    assert not listed or new["datetime"] > listed[0]["datetime"], f"{path.name} isn't newer than {key(listed[0])}"
    before = listed[0]["rollback"] if listed else dict.fromkeys(BOOT_PARTS, FIRST_ROLLBACK[device])
    for part, version in new["rollback"].items():
        assert version == before[part], (
            f"This build changes Google's rollback version from {before[part]} to {version}. Don't send it over the air: "
            "a phone could lose one of its slots for good. If it's higher, update both slots by cable first. If it's "
            "lower, don't install it by cable either.")
    kept = [new, *listed][:KEEP]
    log.info("uploading %s", path.name)
    store.put(path, key(new), "application/zip")
    with tempfile.NamedTemporaryFile("w", suffix=".json") as f:
        json.dump(kept, f, indent=1)
        f.flush()
        store.put(Path(f.name), list_key, "application/json")
    log.info("%s now lists %s", list_key, [key(b) for b in kept])
    for old in set(store.keys(f"files/{device}/")) - {key(b) for b in kept}:
        log.info("deleting %s", old)
        store.delete(old)
    return kept


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    publish(Path(sys.argv[1]), Bucket(BUCKET))
