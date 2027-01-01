#!/usr/bin/env python3
"""Checks that a host serves phone updates Lineage 24's Updater takes: each device's builds list answers 200 without a
redirect and parses the way the Updater parses it, every zip it names answers range requests (resumed downloads and
A/B streaming use them) and matches its size and sha256, and a device with no list answers 404.

Usage: delivery/check_ota.py [edge host[:port]]   e.g. dxxx.cloudfront.net, to test an edge before DNS points at it
"""
import hashlib
import json
import subprocess
import sys

HOST = "ota.otium.run"
DEVICES = ["shiba"]
# What the Updater's NetworkUpdate can't do without. Reason: a missing filename fails the whole list, and a missing
# os_sdk_level counts as 0, so filterUpdates drops the build as older than the phone's Android
BUILD_KEYS = {"datetime": int, "type": str, "version": str, "files": list}
FILE_KEYS = {"filename": str, "sha256": str, "size": int, "url": str, "os_sdk_level": int}
# The first bytes of an A/B payload's metadata
PAYLOAD_MAGIC = b"CrAU"


def edge() -> list[str]:
    if len(sys.argv) < 2:
        return []
    target = sys.argv[1] if ":" in sys.argv[1] else f"{sys.argv[1]}:443"
    # Reason: --connect-to keeps the real name in TLS and Host while talking to the edge under test
    return ["--connect-to", f"{HOST}:443:{target}"]


def get(url: str, *args: str, timeout: int = 60) -> tuple[int, str, bytes]:
    """Status, Content-Range and body of one GET that, like the Updater's list call, doesn't follow redirects."""
    tail = "\n%{http_code} %header{content-range}"
    command = ["curl", "-sS", "--max-time", str(timeout), *edge(), *args, "-w", tail, url]
    body, _, end = subprocess.run(command, check=True, capture_output=True).stdout.rpartition(b"\n")
    status, _, content_range = end.decode().partition(" ")
    return int(status), content_range, body


def builds(device: str) -> list[dict]:
    # Reason: the Updater gives up on the list after 10 s
    status, _, body = get(f"https://{HOST}/api/v2/devices/{device}/builds", timeout=10)
    assert status == 200, f"{device}'s list answered {status}"
    listed = json.loads(body)
    assert isinstance(listed, list) and listed, f"{device}'s list is empty: {listed}"
    for build in listed:
        assert all(isinstance(build.get(k), t) for k, t in BUILD_KEYS.items()), f"{device}: {build} lacks {BUILD_KEYS}"
        file = build["files"][0]
        assert all(isinstance(file.get(k), t) for k, t in FILE_KEYS.items()), f"{device}: {file} lacks {FILE_KEYS}"
        assert file["url"].startswith(f"https://{HOST}/"), f"{file['url']} isn't on {HOST}"
    return listed


def check_ranges(file: dict) -> None:
    end = min(1023, file["size"] - 1)
    status, content_range, _ = get(file["url"], "-r", f"0-{end}")
    assert status == 206, f"{file['filename']}: a range request answered {status}"
    assert content_range == f"bytes 0-{end}/{file['size']}", f"{file['filename']}: Content-Range {content_range}"
    # Reason: A/B streaming reads the payload's metadata at the offset ota_property_files gives, so a wrong one fails it
    if "ota_property_files" in file:
        parts = dict(p.split(":", 1) for p in file["ota_property_files"].split(","))
        offset = int(parts["payload_metadata.bin"].split(":")[0])
        _, _, magic = get(file["url"], "-r", f"{offset}-{offset + len(PAYLOAD_MAGIC) - 1}")
        assert magic == PAYLOAD_MAGIC, f"{file['filename']}: no payload at {offset}"


def check_whole(file: dict) -> None:
    digest, size = hashlib.sha256(), 0
    # Reason: a zip is ~1.6 GB, so it's hashed as it streams in, never held in memory
    with subprocess.Popen(["curl", "-sS", "--fail", "--max-time", "3600", *edge(), file["url"]], stdout=subprocess.PIPE) as down:
        while chunk := down.stdout.read(1 << 20):
            digest.update(chunk)
            size += len(chunk)
    assert down.returncode == 0, f"{file['filename']}: download failed"
    assert size == file["size"], f"{file['filename']}: {size} bytes, the list says {file['size']}"
    assert digest.hexdigest() == file["sha256"], f"{file['filename']} doesn't match its sha256"


status, _, _ = get(f"https://{HOST}/api/v2/devices/nope/builds")
assert status == 404, f"a device with no list answered {status}"
for device in DEVICES:
    for build in builds(device):
        check_ranges(build["files"][0])
        check_whole(build["files"][0])
        print("OK:", device, build["files"][0]["filename"])
