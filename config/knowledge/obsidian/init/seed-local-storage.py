#!/usr/bin/env python3
"""Seed Obsidian's Chromium localStorage so community plugins are enabled (Restricted mode off).

Obsidian keeps the Restricted-mode choice outside the vault, in localStorage under the key
"enable-plugin-<vault id>" == "true" (origin app://obsidian.md). This writes a fresh, minimal LevelDB
holding that one entry, in the exact on-disk format Chromium produced for an empty Obsidian profile.

Usage: seed-local-storage.py <leveldb-dir> <vault-id>
Refuses to touch a directory that already contains files.
"""
import os
import struct
import sys

MASK_DELTA = 0xA282EAD8
# MANIFEST of an empty DB as created by Chromium: comparator, log number 3, next file 2 (+ headroom), last seq 0.
EMPTY_MANIFEST_RECORD = b"\x01\x1aleveldb.BytewiseComparator\x02\x00\x03\x02\x04\x00"
LOG_RECORD_FULL = 1
ORIGIN_KEY_PREFIX = b"_app://obsidian.md\x00\x01"
LATIN1_VALUE_PREFIX = b"\x01"


def crc32c(data: bytes) -> int:
    table = []
    for index in range(256):
        value = index
        for _ in range(8):
            value = (value >> 1) ^ (0x82F63B78 if value & 1 else 0)
        table.append(value)
    crc = 0xFFFFFFFF
    for byte in data:
        crc = table[(crc ^ byte) & 0xFF] ^ (crc >> 8)
    return crc ^ 0xFFFFFFFF


def log_record(payload: bytes) -> bytes:
    checksum = crc32c(bytes([LOG_RECORD_FULL]) + payload)
    masked = (((checksum >> 15) | (checksum << 17)) + MASK_DELTA) & 0xFFFFFFFF
    return struct.pack("<IHB", masked, len(payload), LOG_RECORD_FULL) + payload


def varint(number: int) -> bytes:
    out = bytearray()
    while number >= 0x80:
        out.append((number & 0x7F) | 0x80)
        number >>= 7
    out.append(number)
    return bytes(out)


def put_entry(key: bytes, value: bytes) -> bytes:
    return b"\x01" + varint(len(key)) + key + varint(len(value)) + value


def write_batch(entries: list) -> bytes:
    return struct.pack("<QI", 1, len(entries)) + b"".join(put_entry(k, v) for k, v in entries)


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit("usage: seed-local-storage.py <leveldb-dir> <vault-id>")
    target_dir, vault_id = sys.argv[1], sys.argv[2]
    if not vault_id.isalnum():
        sys.exit("vault id must be alphanumeric")
    os.makedirs(target_dir, mode=0o700, exist_ok=True)
    if os.listdir(target_dir):
        sys.exit(f"{target_dir} is not empty; refusing to overwrite an existing profile")
    entries = [
        (b"VERSION", b"1"),
        (ORIGIN_KEY_PREFIX + b"enable-plugin-" + vault_id.encode(), LATIN1_VALUE_PREFIX + b"true"),
    ]
    files = {
        "000003.log": log_record(write_batch(entries)),
        "MANIFEST-000001": log_record(EMPTY_MANIFEST_RECORD),
        "CURRENT": b"MANIFEST-000001\n",
    }
    for name, content in files.items():
        with open(os.path.join(target_dir, name), "wb") as handle:
            handle.write(content)
        os.chmod(os.path.join(target_dir, name), 0o600)


if __name__ == "__main__":
    main()
