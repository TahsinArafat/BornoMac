"""Validate the frozen local Borno bundle input without downloading anything."""
import hashlib
import json
from pathlib import Path
import plistlib
import re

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
apps = {
    "macos/Info.plist": ("org.borno.inputmethod.Borno", "Borno"),
    "macos/Guide/Info.plist": ("org.borno.guide.Borno", "BornoGuide"),
}
versions = set()
for path, (bundle, executable) in apps.items():
    with (root / path).open("rb") as raw:
        info = plistlib.load(raw)
    if (info.get("CFBundleIdentifier") != bundle or info.get("CFBundleExecutable") != executable
            or info.get("LSMinimumSystemVersion") != "13.0"):
        raise SystemExit(f"Unexpected bundle identity, executable, or deployment target: {path}")
    version, revision = info.get("CFBundleShortVersionString"), info.get("CFBundleVersion")
    if (not isinstance(version, str) or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version)
            or not isinstance(revision, str) or not re.fullmatch(r"[1-9][0-9]*", revision)):
        raise SystemExit(f"Invalid bundle version: {path}")
    versions.add((version, revision))
if len(versions) != 1:
    raise SystemExit("Borno and Guide must have the same version and build")
short, build = versions.pop()
print(f"PASS release inputs: Borno {short} ({build}), {manifest['rows']} CC0 rows, "
      f"SHA-256 {manifest['pack_sha256']}")
