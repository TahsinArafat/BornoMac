#!/usr/bin/env python3
"""Build a local distribution preflight. No installation, keychain or network."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from urllib.parse import quote
import zipfile

ROOT = Path(__file__).resolve().parents[1]
OUTDIR = ROOT / "build" / "release-preflight"
BUNDLES = {
    "Borno.app": ("org.borno.inputmethod.Borno", "Borno"),
    "Borno Guide.app": ("org.borno.guide.Borno", "BornoGuide"),
}
PRIVATE_PREFIXES = (
    "/Users/", "/home/", "/private/tmp/", "/tmp/", "/var/folders/",
    "/Volumes/",
)
BLOCKED_FILENAMES = {".DS_Store", ".git", "Thumbs.db"}


class PreflightError(Exception):
    """Fail closed. The error exposed to the terminal stays task-scoped."""


def run(*command: str | Path, env: dict[str, str] | None = None, **kwargs):
    return subprocess.run(
        [str(arg) for arg in command], cwd=ROOT, env=env, check=True, **kwargs
    )


def output(*command: str | Path) -> str:
    return run(*command, text=True, capture_output=True).stdout.strip()


def sha256(path: Path) -> str:
    hash_ = hashlib.sha256()
    with path.open("rb") as file:
        for buf in iter(lambda: file.read(1024 * 1024), b""):
            hash_.update(buf)
    return hash_.hexdigest()


def markers(compile_roots: list[Path]) -> tuple[bytes, ...]:
    values = set(PRIVATE_PREFIXES)
    for p in compile_roots:
        path = str(p.resolve())
        if path not in {"/", "/tmp", "/private/tmp"}:
            values.add(path + "/")
    values.update(quote(text, safe="") for text in list(values))
    return tuple({text.encode(codec) for text in values
                  for codec in ("utf8", "utf-16-le", "utf-16-be")})


def inventory(folder: Path, needles: tuple[bytes, ...]) -> dict[str, str]:
    """Return a digest manifest and reject off-tree files and private paths."""
    if folder.is_symlink() or not folder.is_dir():
        raise PreflightError("invalid packaging directory")
    result = {}
    for entry in sorted(folder.rglob("*")):
        name = entry.relative_to(folder).as_posix()
        if entry.name in BLOCKED_FILENAMES or entry.is_symlink():
            raise PreflightError(f"unexpected file in payload: {name}")
        if entry.is_dir():
            continue
        if not entry.is_file():
            raise PreflightError(f"non-file in payload: {name}")
        data = entry.read_bytes()
        if any(needle in data for needle in needles):
            raise PreflightError(f"machine-specific path in: {name}")
        result[name] = hashlib.sha256(data).hexdigest()
    return result


def route_version() -> tuple[str, str]:
    return bundle_version(ROOT / "macos" / "Info.plist", "org.borno.inputmethod.Borno")


def bundle_version(info: Path, expected_id: str) -> tuple[str, str]:
    with info.open("rb") as file:
        fields = plistlib.load(file)
    if fields.get("CFBundleIdentifier") != expected_id:
        raise PreflightError("unexpected app identity")
    version = fields.get("CFBundleShortVersionString", "")
    build = fields.get("CFBundleVersion", "")
    if not isinstance(version, str) or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise PreflightError("invalid public bundle version")
    if not isinstance(build, str) or not re.fullmatch(r"[1-9][0-9]*", build):
        raise PreflightError("invalid bundle build number")
    return version, build


def verify_apps(folder: Path, expected: tuple[str, str]):
    for name, (bundle_id, executable) in BUNDLES.items():
        app = folder / name
        plist = app / "Contents/Info.plist"
        if bundle_version(plist, bundle_id) != expected:
            raise PreflightError("the keyboard and guide must match the stage version")
        with plist.open("rb") as file:
            info = plistlib.load(file)
        if info.get("CFBundleExecutable") != executable or info.get("LSMinimumSystemVersion") != "13.0":
            raise PreflightError("unexpected executable name or minimum OS metadata")
        exe = app / "Contents/MacOS" / executable
        if output("lipo", "-archs", exe) != "arm64":
            raise PreflightError("the preflight is Apple Silicon only")
        build_record = output("xcrun", "vtool", "-show-build", exe)
        if (not re.search(r"^\s*platform\s+MACOS$", build_record, re.M)
                or not re.search(r"^\s*minos\s+13\.0(?:\.0)?$", build_record, re.M)):
            raise PreflightError("compiled deployment target does not match the claimed minimum OS")
        run("codesign", "--verify", "--strict", app)
        resources = app / "Contents/Resources"
        corresponding = resources / "Notices/Avro/corresponding-source"
        for notice in ("Notices/Avro/MPL-1.1.txt", "Notices/Avro/LICENSE-EXHIBIT-A.txt",
                       "Notices/Khipro/bn-khipro.mim", "Notices/XKB/XKB-COPYING.txt"):
            if not (resources / notice).stat().st_size:
                raise PreflightError("missing upstream notice")
        run(sys.executable, corresponding / "tools/layouts/compile_avro.py", "--check")
    lexicon = folder / "Borno.app/Contents/Resources/Lexicon"
    for doc in ("borno-bn-v1.tsv", "borno-bn-v1.json", "NOTICE.md"):
        if sha256(lexicon / doc) != sha256(ROOT / "data/bn" / doc):
            raise PreflightError("dictionary or its provenance differs from verified source")


def write_zip(archive: Path, payload: Path, files: set[str]):
    # Only write the owned, checked ordinary files. Finder-aware archivers
    # can inject AppleDouble sidecars for host metadata that never appeared
    # in this manifest. Unix executable permissions are kept by ZipFile.
    # This does not modify the source apps or their extended attributes.
    with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED,
                         compresslevel=9, strict_timestamps=False) as zip_:
        for relative in sorted(files):
            zip_.write(payload / relative, (PurePosixPath(payload.name) / relative).as_posix())


def check_zip(archive: Path, top: str, files: set[str]):
    """Only exact staged regular files may be present before round-trip extraction."""
    with zipfile.ZipFile(archive) as zip_:
        seen = set()
        packaged = set()
        for entry in zip_.infolist():
            raw = entry.filename
            path = PurePosixPath(raw)
            filetype = stat.S_IFMT(entry.external_attr >> 16)
            if (not raw or path.is_absolute() or "\\" in raw or ".." in path.parts
                    or str(path) != raw.rstrip("/") or not path.parts or path.parts[0] != top
                    or raw in seen or filetype not in {0, stat.S_IFDIR, stat.S_IFREG}):
                raise PreflightError("unexpected ZIP path or entry type")
            seen.add(raw)
            if not entry.is_dir():
                packaged.add(PurePosixPath(*path.parts[1:]).as_posix())
        if packaged != files or zip_.testzip() is not None:
            raise PreflightError("ZIP did not match the staged files")


def make_env(build: Path) -> dict[str, str]:
    env = os.environ.copy()
    for variable in ("RUSTFLAGS", "CARGO_ENCODED_RUSTFLAGS", "RUSTC_WRAPPER",
                     "RUSTC_WORKSPACE_WRAPPER", "CARGO_BUILD_RUSTC_WRAPPER"):
        env.pop(variable, None)
    sysroot = Path(output("rustc", "--print", "sysroot"))
    # Each flag is one unit even if the project or toolchain path contains spaces.
    flags = [
        f"--remap-path-prefix={ROOT}=/borno/source",
        f"--remap-path-prefix={build}=/borno/build",
        f"--remap-path-prefix={sysroot}=/borno/rust",
    ]
    env["CARGO_ENCODED_RUSTFLAGS"] = "\x1f".join(flags)
    env["BORNO_REMAP_SOURCE"] = str(ROOT)
    env["CARGO_NET_OFFLINE"] = "true"
    return env


def install_note(version: str, build: str) -> str:
    return f"""# Borno {version} (build {build}) • local preflight

**Local test only.** Both apps are ad-hoc signed, not Developer ID-signed or
notarized. This is not a public installer. Do not disable Gatekeeper or
remove quarantine. Nothing here automatically installs or enables an input source.

- **Borno Guide.app:** open to browse original engine-backed key maps and
  practice. It does not need to be copied into Input Methods.
- **Borno.app:** the keyboard. For a future intentional local test, select
  ABC, preserve the previous copy outside Input Methods, and put only the
  keyboard bundle in ~/Library/Input Methods/. Add Borno in System Settings →
  Keyboard → Text Input → Edit → + → Bengali. If macOS does not discover
  the new input source, save your work and sign out/in before retrying.
- **Rollback:** select ABC, move this keyboard out, and restore the backup.
  The tool that made this image did not install or select either app.
- **Licenses:** open Show Package Contents → Contents/Resources/Notices
  in either app. Avro corresponding source is included. The keyboard also
  contains the licensed offline Bengali dictionary and its notice.

The preflight does not resolve the intermittent first key after switching.
Test with a synthetic word in a blank document before replacing a stable copy.
"""


def build_preflight(*, allow_dirty: bool, dmg: bool):
    if output("uname", "-m") != "arm64":
        raise PreflightError("build on an Apple Silicon Mac")
    version, build_number = route_version()
    revision = output("git", "rev-parse", "HEAD")
    dirty = bool(output("git", "status", "--porcelain"))
    if dirty and not allow_dirty:
        raise PreflightError("commit the source first or use the explicitly local --allow-dirty check")
    suffix = "working" if dirty else revision[:12]
    name = f"Borno-{version}-build{build_number}-arm64-{suffix}-LOCAL"
    OUTDIR.mkdir(parents=True, exist_ok=True)
    current = OUTDIR / name
    if current.exists() or current.is_symlink():
        raise PreflightError("verified output already exists; refusing to replace it")
    with tempfile.TemporaryDirectory(prefix=".preflight-", dir=OUTDIR) as tmp:
        scratch = Path(tmp)
        native = scratch / "native-build"
        result = scratch / "result"
        payload = scratch / name
        result.mkdir()
        payload.mkdir()
        print("Running the full local test suite with remapped compiler paths…", flush=True)
        log = result / "private-verification.log"
        with log.open("w") as stream:
            try:
                run("make", f"BUILD={native}", "verify", env=make_env(native),
                    stdout=stream, stderr=subprocess.STDOUT)
            except subprocess.CalledProcessError as error:
                failure = OUTDIR / "last-private-build-failure.log"
                shutil.copy2(log, failure)
                raise PreflightError("native verification failed; see the local private "
                                     "build/release-preflight/last-private-build-failure.log") from error
        if not dirty and (output("git", "rev-parse", "HEAD") != revision
                          or output("git", "status", "--porcelain")):
            raise PreflightError("source changed during build; restart from a clean checkout")
        for app in BUNDLES:
            run("ditto", native / app, payload / app)
        # Preserve the previews for visual inspection, outside the payload.
        run("ditto", native / "previews", result / "previews")
        (payload / "START-HERE.md").write_text(install_note(version, build_number), encoding="utf-8")
        verify_apps(payload, (version, build_number))
        needles = markers([ROOT, native, scratch])
        manifest = inventory(payload, needles)
        release_info = {
            "version": version, "build": build_number, "arch": "arm64",
            "source_commit": None if dirty else revision, "source_clean": not dirty,
            "signing": "ad-hoc", "notarized": False, "publishable": False,
            "files_sha256": manifest,
        }
        (payload / "ReleaseInfo.json").write_text(json.dumps(release_info, indent=2) + "\n")
        manifest = inventory(payload, needles)
        archive = result / (name + ".zip")
        write_zip(archive, payload, set(manifest))
        check_zip(archive, name, set(manifest))
        extract = scratch / "extract"
        extract.mkdir()
        run("ditto", "-x", "-k", archive, extract)
        if inventory(extract / name, needles) != manifest:
            raise PreflightError("extracted bytes differ from the staged payload")
        verify_apps(extract / name, (version, build_number))
        checksums = [f"{sha256(archive)}  {archive.name}"]
        if dmg:
            image = result / (name + ".dmg")
            run("hdiutil", "create", "-srcfolder", extract / name, "-volname",
                f"Borno {version} Local", "-format", "UDZO", image)
            run("hdiutil", "verify", image)
            image_bytes = image.read_bytes()
            if any(needle in image_bytes for needle in needles):
                raise PreflightError("machine-specific path in raw disk-image metadata")
            checksums.append(f"{sha256(image)}  {image.name}")
        shutil.copy2(payload / "ReleaseInfo.json", result)
        (result / "SHA256SUMS").write_text("\n".join(checksums) + "\n", encoding="utf-8")
        # Publish only within the ignored local build tree, never to a service.
        result.rename(current)
        print("PASS: exact ZIP round trip, bundle identities, strict local signatures, "
              "upstream notice and corpus checks, and no known machine paths.")
        print(current.relative_to(ROOT))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--allow-dirty", action="store_true", help="marked uncommitted local QA only")
    parser.add_argument("--dmg", action="store_true", help="also create and checksum-verify a local disk image")
    args = parser.parse_args()
    try:
        build_preflight(allow_dirty=args.allow_dirty, dmg=args.dmg)
    except PreflightError as error:
        print(f"Borno preflight: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
