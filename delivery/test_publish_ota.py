"""publish_ota.py's contract: what phones read, in which order it goes up, and what it refuses.
Run: python3 -m unittest discover -s delivery"""
import bz2
import json
import lzma
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path

import publish_ota

BASE = 1798793216
ROLLBACK = dict.fromkeys(publish_ota.BOOT_PARTS, 3)


class FakeBucket:
    """A bucket in memory that writes down every change in order."""

    def __init__(self, files: dict[str, bytes]) -> None:
        self.files = files
        self.changes: list[tuple[str, str]] = []

    def read(self, key: str) -> bytes | None:
        return self.files.get(key)

    def put(self, path: Path, key: str, mime_type: str) -> None:
        self.files[key] = path.read_bytes()
        self.changes.append(("put", key))

    def keys(self, prefix: str) -> list[str]:
        return [k for k in self.files if k.startswith(prefix)]

    def delete(self, key: str) -> None:
        del self.files[key]
        self.changes.append(("delete", key))


def field(number: int, value: int | bytes) -> bytes:
    """One protobuf field, a number or bytes, as update_engine's manifest holds them."""
    def varint(n: int) -> bytes:
        return bytes([n & 127 | 128]) + varint(n >> 7) if n > 127 else bytes([n])
    return varint(number << 3) + varint(value) if isinstance(value, int) else varint(number << 3 | 2) + varint(len(value)) + value


def payload(rollback: dict[str, int]) -> bytes:
    """An A/B payload whose Google boot parts carry these rollback versions, in each of the packings the builder uses."""
    packings = [(0, bytes), (1, bz2.compress), (8, lzma.compress)]
    manifest, data = field(3, 4096), b""
    for i, (partition, version) in enumerate(rollback.items()):
        kind, pack = packings[i % 3]
        header = struct.pack("<4s4I", publish_ota.BOOT_PARTS[partition], 2, version, 4096, 0x210)
        blob = pack(bytes(0x400) + header.ljust(0xC00, b"\0"))
        operation = field(1, kind) + field(2, len(data)) + field(3, len(blob))
        manifest += field(13, field(1, partition.encode()) + field(8, operation))
        data += blob
    signature = bytes(267)
    return b"CrAU" + struct.pack(">QQI", 2, len(manifest), len(signature)) + manifest + signature + data


def ota_zip(folder: Path, timestamp: int, device: str = "shiba", kind: str = "UNOFFICIAL",
            rollback: dict[str, int] = ROLLBACK) -> Path:
    """An OTA zip shaped like the builder's: the metadata the Updater needs and an A/B payload at its offset."""
    path = folder / f"lineage-24.0-20270101-{kind}-shiba.zip"
    with zipfile.ZipFile(path, "w", zipfile.ZIP_STORED) as z:
        z.writestr("payload.bin", payload(rollback))
    offset = zipfile.ZipFile(path).getinfo("payload.bin").header_offset + 30 + len("payload.bin")
    metadata = (f"ota-property-files=payload_metadata.bin:{offset}:24,payload.bin:{offset}:104      \nota-type=AB\n"
                f"post-sdk-level=37\npost-security-patch-level=2026-12-01\npost-timestamp={timestamp}\npre-device={device}\n")
    with zipfile.ZipFile(path, "a") as z:
        z.writestr("META-INF/com/android/metadata", metadata)
    return path


def listed(timestamp: int) -> dict:
    name = "lineage-24.0-20270101-UNOFFICIAL-shiba.zip"
    return {"datetime": timestamp, "type": "UNOFFICIAL", "version": "24.0",
            "files": [{"url": f"https://ota.otium.run/files/shiba/{timestamp}/{name}", "filename": name}], "rollback": ROLLBACK}


class PublishTest(unittest.TestCase):
    def setUp(self) -> None:
        self.folder = Path(tempfile.mkdtemp())
        self.list_key = "api/v2/devices/shiba/builds"
        for sub in ("device", "older", "type", "raised", "lowered", "first", "missing"):
            (self.folder / sub).mkdir()

    def test_the_zip_goes_up_before_the_list_and_old_zips_go_once_the_list_no_longer_names_them(self) -> None:
        # Arrange
        older, last = listed(BASE - 200), listed(BASE - 100)
        bucket = FakeBucket({self.list_key: json.dumps([last, older]).encode(),
                             f"files/shiba/{BASE - 200}/lineage-24.0-20270101-UNOFFICIAL-shiba.zip": b"",
                             f"files/shiba/{BASE - 100}/lineage-24.0-20270101-UNOFFICIAL-shiba.zip": b""})
        new_key = f"files/shiba/{BASE}/lineage-24.0-20270101-UNOFFICIAL-shiba.zip"

        # Act
        publish_ota.publish(ota_zip(self.folder, BASE), bucket)

        # Assert
        self.assertEqual(bucket.changes, [("put", new_key), ("put", self.list_key),
                                          ("delete", f"files/shiba/{BASE - 200}/lineage-24.0-20270101-UNOFFICIAL-shiba.zip")])
        self.assertEqual([b["datetime"] for b in json.loads(bucket.files[self.list_key])], [BASE, BASE - 100])

    def test_the_list_holds_what_the_updater_needs_to_offer_the_build(self) -> None:
        # Arrange
        path = ota_zip(self.folder, BASE)
        bucket = FakeBucket({})

        # Act
        publish_ota.publish(path, bucket)

        # Assert
        build = json.loads(bucket.files[self.list_key])[0]
        file = build["files"][0]
        self.assertEqual((build["datetime"], build["type"], build["version"]), (BASE, "UNOFFICIAL", "24.0"))
        self.assertEqual((file["filename"], file["os_sdk_level"], file["os_patch_level"]), (path.name, 37, "2026-12-01"))
        self.assertEqual(file["url"], f"https://ota.otium.run/files/shiba/{BASE}/{path.name}")
        self.assertEqual(bucket.files[file["url"].removeprefix("https://ota.otium.run/")], path.read_bytes())
        self.assertEqual(file["size"], path.stat().st_size)
        self.assertEqual(build["rollback"], ROLLBACK)
        offset = int(file["ota_property_files"].split(":")[1])
        self.assertEqual(path.read_bytes()[offset:offset + 4], b"CrAU")

    def test_a_zip_no_phone_would_take_is_refused_before_anything_goes_up(self) -> None:
        cases = {"another device inside": ota_zip(self.folder / "device", BASE, device="FP5"),
                 "not newer than the list": ota_zip(self.folder / "older", BASE - 100),
                 "another release type": ota_zip(self.folder / "type", BASE, kind="OTIUM")}
        for case, path in cases.items():
            with self.subTest(case):
                # Arrange
                bucket = FakeBucket({self.list_key: json.dumps([listed(BASE - 100)]).encode()})

                # Act, Assert
                with self.assertRaises(AssertionError):
                    publish_ota.publish(path, bucket)
                self.assertEqual(bucket.changes, [])

    def test_a_build_that_could_cost_a_phone_a_slot_is_refused_before_anything_goes_up(self) -> None:
        last = listed(BASE - 100) | {"rollback": dict.fromkeys(ROLLBACK, 4)}
        cases = {"higher than the build before": ([last], dict.fromkeys(ROLLBACK, 4) | {"gsa": 5}, "from 4 to 5"),
                 "lower than the build before": ([last], dict.fromkeys(ROLLBACK, 4) | {"abl": 3}, "from 4 to 3"),
                 "higher than phones start with": ([], ROLLBACK | {"bl1": 4}, "from 3 to 4"),
                 "a part whose version can't be read": ([last], {k: v for k, v in ROLLBACK.items() if k != "tzsw"}, "tzsw")}
        for (case, (before, rollback, words)), sub in zip(cases.items(), ("raised", "lowered", "first", "missing")):
            with self.subTest(case):
                # Arrange
                bucket = FakeBucket({self.list_key: json.dumps(before).encode()})
                path = ota_zip(self.folder / sub, BASE, rollback=rollback)

                # Act, Assert
                with self.assertRaisesRegex(AssertionError, words):
                    publish_ota.publish(path, bucket)
                self.assertEqual(bucket.changes, [])


if __name__ == "__main__":
    unittest.main()
