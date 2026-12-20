#!/usr/bin/env python3
"""Check the exact Codepotro Font Software and its OFL-1.0 grant offline."""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import struct
import sys


ROOT = Path(__file__).resolve().parents[1]
DIRECTORY = ROOT / "data/fonts/bornomala"
FONT_BYTES = {
    "Bornomala-Regular.ttf": (
        204276, "81f51206d317a23ba9839b180972ed1a2d8ebeaffaa36c047bf5988455d4b747",
    ),
    "Bornomala-Bold.ttf": (
        225072, "a03c11658a8273dd579992435e5f9406ab866eb6e1a6520e32de0e382df154bb",
    ),
}
LICENSE_SHA = "259882c7f6fb33dea36d0655c4f30a3e9aa360a87dd75b4905ae8cfc03c24b2f"


def read_checked(path: Path, *, size: int, sha: str) -> bytes:
    if path.is_symlink() or path.stat().st_size != size:
        raise ValueError(f"unexpected kind or length: {path.name}")
    contents = path.read_bytes()
    if hashlib.sha256(contents).hexdigest() != sha:
        raise ValueError(f"wrong SHA-256: {path.name}")
    return contents


def font_names(blob: bytes) -> dict[int, set[str]]:
    tag_count = struct.unpack_from(">H", blob, 4)[0]
    if blob[:4] != b"\x00\x01\x00\x00" or not 2 <= tag_count <= 64:
        raise ValueError("expected a bounded TrueType table directory")
    tables: dict[bytes, bytes] = {}
    for i in range(tag_count):
        tag, _, offset, length = struct.unpack_from(">4sIII", blob, 12 + 16 * i)
        if tag in tables or offset + length > len(blob):
            raise ValueError("invalid TrueType table")
        tables[tag] = blob[offset:offset + length]
    required = {b"cmap", b"glyf", b"name", b"OS/2", b"GDEF", b"GSUB", b"GPOS"}
    if not required <= tables.keys() or struct.unpack_from(">H", tables[b"OS/2"], 8)[0] != 0:
        raise ValueError("missing script shaping data or unexpected embedding flags")

    names: dict[int, set[str]] = {}
    table = tables[b"name"]
    count, storage = struct.unpack_from(">HH", table, 2)
    if not 1 <= count <= 128 or 6 + 12 * count > storage or storage > len(table):
        raise ValueError("name table bounds")
    for i in range(count):
        platform, _, _, identifier, length, offset = struct.unpack_from(">HHHHHH", table, 6 + 12 * i)
        if storage + offset + length > len(table):
            raise ValueError("name field bounds")
        if platform not in {0, 1, 3}:
            continue
        encoding = "mac_roman" if platform == 1 else "utf-16-be"
        text = table[storage + offset:storage + offset + length].decode(encoding).strip()
        names.setdefault(identifier, set()).add(text)
    return names


def verify_fonts(directory: Path):
    required = {*FONT_BYTES, "OFL-1.0.txt", "NOTICE.md"}
    if directory.is_symlink() or {p.name for p in directory.iterdir()} != required:
        raise ValueError("missing or extra packaged Bornomala files")
    for filename, (size, sha) in FONT_BYTES.items():
        names = font_names(read_checked(directory / filename, size=size, sha=sha))
        for number, expected in {
            0: "Copyright © Codepotro. All Rights Reserved.",
            1: "Bornomala", 5: "1.0.0.3", 6: Path(filename).stem,
            8: "Codepotro", 9: "Jayed Ahsan Saad",
        }.items():
            if names.get(number) != {expected}:
                raise ValueError(f"unexpected Bornomala attribution or identity: field {number}")
        if not names.get(13) or any("SIL Open Font License, Version 1.0." not in text for text in names[13]):
            raise ValueError("expected the original SIL OFL 1.0 license declaration")
    read_checked(directory / "OFL-1.0.txt", size=3952, sha=LICENSE_SHA)
    notice = directory / "NOTICE.md"
    if notice.is_symlink() or notice.stat().st_size > 4096:
        raise ValueError("invalid notice")
    if (directory != DIRECTORY
            and notice.read_bytes() != (DIRECTORY / "NOTICE.md").read_bytes()):
        raise ValueError("packaged attribution differs from the source")
    if "Copyright © Codepotro. All Rights Reserved." not in notice.read_text(encoding="utf-8"):
        raise ValueError("missing copyright line")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, nargs="?", default=DIRECTORY)
    args = parser.parse_args()
    try:
        verify_fonts(args.directory.absolute())
    except (OSError, ValueError, struct.error) as error:
        print(f"Bornomala preflight: {error}", file=sys.stderr)
        return 1
    print("PASS Bornomala 1.0.0.3 Regular/Bold: pinned bytes, exact OFL 1.0 and Codepotro notice")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
