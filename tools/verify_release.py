"""Validate the frozen local Borno bundle input without downloading anything."""
import hashlib
import json
from pathlib import Path
import plistlib

root = Path(__file__).resolve().parents[1]
pack = root / "data/bn"
manifest = json.loads((pack / "borno-bn-v1.json").read_text(encoding="utf-8"))
payload = (pack / "borno-bn-v1.tsv").read_bytes()
if not (
    manifest["license"] == "CC0-1.0"
    and manifest["pack_bytes"] == len(payload)
    and 0 < len(payload) < 8 * 1024 * 1024
    and hashlib.sha256(payload).hexdigest() == manifest["pack_sha256"]
    and 0 < manifest["rows"] == sum(
        bool(line) and not line.startswith(b"#") for line in payload.splitlines()
    ) < 99_802  # TSV row budget including the 197-row authored fallback
):
    raise SystemExit("Offline dictionary differs from its frozen manifest or declared resource bounds.")
with (root / "macos/Info.plist").open("rb") as raw:
    info = plistlib.load(raw)
assert info["CFBundleIdentifier"] == "org.borno.inputmethod.Borno"
assert info["CFBundleShortVersionString"] == "0.4.0"
assert info["CFBundleVersion"] == "8"
print(f"PASS release inputs: Borno 0.4.0 (8), {manifest['rows']} CC0 rows, SHA-256 {manifest['pack_sha256']}")
