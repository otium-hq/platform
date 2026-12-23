#!/usr/bin/env python3
"""Checks that a host serves the F-Droid repo a phone would accept: entry.jar signed by the key phones trust, the
index matching the entry, every APK matching the index, and a 404 for anything else.

Usage: delivery/check.py [edge host]   e.g. dxxx.cloudfront.net, to test an edge before DNS points at it
"""
import hashlib
import json
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HOST = "fdroid.otium.run"
REPO = f"https://{HOST}/repo"
# SHA-256 of the signing certificate; phones pin it, so it never changes
FINGERPRINT = "46:EA:4F:DB:84:D9:E6:B2:E2:F1:07:E0:BF:E5:5C:47:76:E2:58:59:97:89:B2:03:41:D4:91:1E:9F:BB:32:0B"
MISSING = ["config.yml", "keystore.p12", "repo/nope.apk"]


def curl(url: str, *args: str) -> bytes:
    # Reason: --connect-to keeps the real name in TLS and Host while talking to the edge under test
    edge = ["--connect-to", f"{HOST}:443:{sys.argv[1]}:443"] if len(sys.argv) > 1 else []
    return subprocess.run(["curl", "-sS", "--max-time", "120", *edge, *args, url], check=True, capture_output=True).stdout


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def signed_entry() -> dict[str, dict[str, str]]:
    with tempfile.TemporaryDirectory() as tmp:
        jar = Path(tmp, "entry.jar")
        jar.write_bytes(curl(f"{REPO}/entry.jar", "--fail"))
        verified = subprocess.run(["jarsigner", "-verify", str(jar)], check=True, capture_output=True, text=True).stdout
        assert "jar verified" in verified, verified
        signer = subprocess.run(["keytool", "-printcert", "-jarfile", str(jar)], check=True, capture_output=True, text=True).stdout
        assert FINGERPRINT in signer, f"signed by another key:\n{signer}"
        return json.loads(subprocess.run(["unzip", "-p", str(jar), "entry.json"], check=True, capture_output=True).stdout)


def check_file(file: dict[str, str]) -> str:
    assert sha256(curl(REPO + file["name"], "--fail")) == file["sha256"], f"{file['name']} doesn't match the index"
    return file["name"]


def check_missing(path: str) -> None:
    status = curl(f"https://{HOST}/{path}", "-o", "/dev/null", "-w", "%{http_code}").decode()
    assert status == "404", f"/{path} answered {status}"


entry = signed_entry()
index = curl(REPO + entry["index"]["name"], "--fail")
assert sha256(index) == entry["index"]["sha256"], "index-v2.json doesn't match entry.json"
apks = [v["file"] for p in json.loads(index)["packages"].values() for v in p["versions"].values()]
assert apks, "the index lists no APKs"
with ThreadPoolExecutor(4) as pool:
    list(pool.map(check_missing, MISSING))
    print("OK:", ", ".join(pool.map(check_file, apks)))
