#!/usr/bin/env python3
"""Verify local distribution assets and optionally stage an unsigned beta. No installation or upload."""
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

from beta_installer import (BetaInstallerError, COMPONENTS, HOME_DOMAIN, PUBLIC_REPO_URL,
                            build_beta, release_heading)

ROOT = Path(__file__).resolve().parents[1]
OUTDIR = ROOT / "build" / "release-preflight"
PUBLIC_RELEASE_URL = f"{PUBLIC_REPO_URL}/releases/tag"
PUBLIC_SOURCE_URL = f"{PUBLIC_REPO_URL}/tree"
PUBLIC_DOWNLOAD_URL = f"{PUBLIC_REPO_URL}/releases/download"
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
        notices = {
            "Notices/Borno-GPL-3.0-only.txt": "LICENSE",
            "Notices/Khipro/bn-khipro.mim": "crates/borno-core/data/khipro/bn-khipro.mim",
            "Notices/Khipro/NOTICE.md": "crates/borno-core/data/khipro/NOTICE.md",
            "Notices/XKB/XKB-COPYING.txt": "crates/borno-core/data/fixed/XKB-COPYING.txt",
            "Notices/XKB/PROVENANCE.md": "crates/borno-core/data/fixed/PROVENANCE.md",
        }
        for dest, src in notices.items():
            if sha256(resources / dest) != sha256(ROOT / src):
                raise PreflightError(f"missing or different license/source notice: {dest}")
        run(sys.executable, ROOT / "tools/layouts/compile_avro.py", "--check", "--bundle",
            resources / "Notices/Avro")
        run(sys.executable, ROOT / "tools/verify_bornomala.py", resources / "Fonts/Bornomala")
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


def public_beta_tag(version: str, number: str) -> str:
    if not re.fullmatch(r"[1-9][0-9]{0,2}", number):
        raise PreflightError("public beta number must be an integer from 1 to 999")
    return f"v{version}-beta.{number}"


def public_asset_base(tag: str, build: str) -> str:
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+-beta\.[1-9][0-9]{0,2}", tag):
        raise PreflightError("invalid public beta tag")
    if not re.fullmatch(r"[1-9][0-9]*", build):
        raise PreflightError("invalid public beta build number")
    return f"Borno-{tag[1:]}-build{build}-macos-arm64-UNSIGNED"


def stage_public_assets(result: Path, base: str, image: Path, archive: Path,
                        needles: tuple[bytes, ...]):
    """Expose exactly two checked downloads and their checksums, never the build directory."""
    stage = result / "public-assets"
    stage.mkdir()
    checksums = {}
    for source, name in ((image, f"{base}.dmg"), (archive, f"{base}-MANUAL.zip")):
        if source.parent != result or source.is_symlink() or not source.is_file():
            raise PreflightError("invalid unsigned beta asset source")
        checksums[name] = sha256(source)
        shutil.copyfile(source, stage / name)
    checksum_file = stage / "SHA256SUMS"
    checksum_file.write_text("".join(f"{digest}  {name}\n" for name, digest in checksums.items()),
                             encoding="utf-8")
    expected = {**checksums, checksum_file.name: sha256(checksum_file)}
    if inventory(stage, needles) != expected:
        raise PreflightError("staged public asset set or checksums differ")


def install_note(version: str, build: str, beta_tag: str | None = None) -> str:
    heading = (release_heading(version, build, beta_tag) if beta_tag
               else f"Borno {version} local preflight (build {build})")
    release = (
        f"[Release notes]({PUBLIC_RELEASE_URL}/{beta_tag}) · "
        f"[Checksums]({PUBLIC_DOWNLOAD_URL}/{beta_tag}/SHA256SUMS) · "
        f"[Exact source and build instructions]({PUBLIC_SOURCE_URL}/{beta_tag})\n\n"
        if beta_tag else ""
    )
    return f"""# {heading}

{release}**Test build only.** Both apps are ad-hoc signed, not Developer ID-signed or
notarized. A downloaded copy can be blocked by macOS. If it is blocked, stop;
do not disable Gatekeeper or remove quarantine. Nothing here automatically
installs or enables an input source.

## Install

1. If updating, switch to **ABC** or another input source first. Back up the
   previous keyboard and Guide outside their install folders.
2. In Finder, choose **Go → Go to Folder** and enter
   `~/Library/Input Methods/`. Create this folder if needed, then copy only
   **Borno.app** there. Open **Borno Guide.app** from the extracted ZIP, or
   copy it to your home Applications folder (`~/Applications/`). Do not
   put the Guide in Input Methods.
3. Open **System Settings → Keyboard → Text Input → Edit**, click **+**, then
   add **Borno** under **Bengali**. Choose Borno from the macOS Input menu.
   If it is not listed, save your work, sign out and back in, then retry.

## Find Borno Guide

If you copied the Guide to your home Applications folder, switch to
**Finder** and press **⇧⌘G (Shift–Command–G)**. Enter `~/Applications/`,
press **Return**, and double-click **Borno Guide**. This is not the shared
`/Applications/` folder. You can use the Guide without enabling Borno.

If Borno is already selected in the macOS Input menu, reopen that menu and
choose **Layout Guide…** to view the layout reference in Borno’s panel.

## Try the National vowel shortcuts

In Borno Guide, choose **Layouts → National (Jatiya, vowel shortcuts)**.
Press and release **g**, then press **h** for **আ**. You do not have to enable
the keyboard to try this. See the [shortcut table](NATIONAL-VOWELS.md).
Your existing **National (Jatiya, XKB)** selection will not change.

## Try the suggestion refresh

In **Borno Phonetic**, type **bhalo**, wait for suggestions, then add **b**,
**a**, and **s**. The Preview changes at once. Old suggestions can stay
visible while the new lookup runs, but cannot be selected. **Space** keeps
your spelling, and **Return** cannot accept a row from an earlier word.
See the [practice guide](SUGGESTION-REFRESH.md).

## Uninstall

1. Switch to **ABC** or another input source and quit **Borno Guide**.
2. Open **System Settings → Keyboard → Text Input → Edit**. Select **Borno**
   and click **−** to remove it from Input Sources.
3. In Finder, move only `~/Library/Input Methods/Borno.app` and, if you
   copied it there, `~/Applications/Borno Guide.app` to Trash. Keep your
   preferences, backups, and other input methods. If Borno still appears in
   the menu, save your work and sign out and back in.

**Roll back instead:** before restoring build 13 or earlier, reselect
**National (Jatiya, XKB)** if you were using the vowel shortcut mode.
Switch to ABC before restoring your previous copies. Add Borno again if needed.

**Licenses:** open Show Package Contents → Contents/Resources/Notices in
either app for GPL 3.0 and third-party materials, including the exact MIT
Avro rule source. The keyboard also contains the CC0 Bengali word list.

The preflight does not resolve the intermittent first key after switching.
Test with a synthetic word in a blank document before replacing a stable copy.
"""


def installer_note(version: str, build: str, beta_tag: str | None = None) -> str:
    heading = release_heading(version, build, beta_tag)
    release = (
        f"Release notes: {PUBLIC_RELEASE_URL}/{beta_tag}\n"
        f"Checksums: {PUBLIC_DOWNLOAD_URL}/{beta_tag}/SHA256SUMS\n"
        f"Install and uninstall guide: {PUBLIC_REPO_URL}/blob/{beta_tag}/docs/START-HERE.md\n"
        f"Exact source and build instructions: {PUBLIC_SOURCE_URL}/{beta_tag}\n\n"
        if beta_tag else ""
    )
    return f"""{heading}: unsigned beta for testing

{release}This .pkg is unsigned, and neither it nor its apps are notarized. The apps
have local ad-hoc signatures. A downloaded copy can be blocked by macOS.
If it is blocked, stop. Do not disable Gatekeeper or strip quarantine.
This test does not replace a signed public release.

INSTALL

1. For Apple Silicon on macOS 13 or later. When updating, switch to ABC or
   another input source first. Back up your current Borno apps outside their
   install folders.
2. Open the .pkg in this disk image if macOS permits it. The only declared
   destination is the current user's home directory. The keyboard goes to
   ~/Library/Input Methods/Borno.app and the Guide to
   ~/Applications/Borno Guide.app. The installer does not run scripts,
   enable a keyboard, change preferences, or sign you out.
3. Add Borno in System Settings → Keyboard → Text Input → Edit → + → Bengali.
   Select Borno in the macOS Input menu. If not listed, save your work and
   sign out and back in before retrying.

FIND BORNO GUIDE

1. Switch to Finder and press ⇧⌘G (Shift–Command–G), or choose Go → Go to Folder.
2. Enter ~/Applications/ and press Return. This is your home Applications
   folder, not the shared /Applications/ folder.
3. Double-click Borno Guide. You do not need to enable Borno to use it.

If Borno is already selected in the macOS Input menu, reopen that menu and
choose Layout Guide… to view the layout reference in Borno’s panel.

TRY NATIONAL VOWEL SHORTCUTS

In the Guide, choose Layouts → National (Jatiya, vowel shortcuts).
Press and release g, then press h for আ, d for ই, or Shift+d for ঈ.
The original National (Jatiya, XKB) layout is unchanged. For use in other
apps, select the new layout in Borno’s Typing layout menu.

TRY THE SUGGESTION REFRESH

In Borno Phonetic, type bhalo and wait for suggestions, then add b, a and s.
Preview changes immediately. The old rows can stay visible while matches
load, but cannot be selected. Space keeps what you typed; Return cannot
accept a row from an earlier spelling.

UNINSTALL

1. Switch to ABC or another input source and quit Borno Guide.
2. Open System Settings → Keyboard → Text Input → Edit, select Borno, then
   use − to remove Borno from Input Sources.
3. In Finder, move only ~/Library/Input Methods/Borno.app and
   ~/Applications/Borno Guide.app to Trash. Leave preferences, backups, and
   other input methods intact. If Borno still appears in the menu, save your
   work and sign out and back in.

ROLL BACK INSTEAD: Before restoring build 13 or earlier, reselect
National (Jatiya, XKB) if you were using the vowel shortcut mode.
Switch to ABC, move the beta apps out, and restore your previous copies.
Add Borno again if needed.
The optional manual ZIP is not a way around macOS security warnings.

The apps include GPL 3.0 and third-party notices under Contents/Resources/Notices.
Package structure, the two installer choices, and unpacked app bytes are
verified. An actual fresh install, upgrade, and rollback were not run.
"""


def make_disk_image(source: Path, image: Path, volume: str, needles: tuple[bytes, ...]):
    run("hdiutil", "create", "-srcfolder", source, "-volname", volume, "-format", "UDZO", image)
    run("hdiutil", "verify", image)
    if any(needle in image.read_bytes() for needle in needles):
        raise PreflightError("machine-specific path in raw disk-image metadata")


def build_preflight(*, allow_dirty: bool, dmg: bool, pkg: bool = False,
                    public_beta: str | None = None):
    if public_beta is not None and (allow_dirty or not pkg or not dmg):
        raise PreflightError("public beta staging requires --pkg --dmg and clean committed source")
    if output("uname", "-m") != "arm64":
        raise PreflightError("build on an Apple Silicon Mac")
    version, build_number = route_version()
    beta_tag = public_beta_tag(version, public_beta) if public_beta is not None else None
    public_base = public_asset_base(beta_tag, build_number) if beta_tag else None
    revision = output("git", "rev-parse", "HEAD")
    source_tree = output("git", "rev-parse", "HEAD^{tree}")
    dirty = bool(output("git", "status", "--porcelain"))
    if dirty and not allow_dirty:
        raise PreflightError("commit the source first or use the explicitly local --allow-dirty check")
    suffix = "working" if dirty else revision[:12]
    base_name = public_base or f"Borno-{version}-build{build_number}-arm64-{suffix}-LOCAL"
    name = base_name + ("-PKG" if pkg else "")
    OUTDIR.mkdir(parents=True, exist_ok=True)
    current = OUTDIR / name
    if current.exists() or current.is_symlink():
        raise PreflightError("verified output already exists; refusing to replace it")
    with tempfile.TemporaryDirectory(prefix=".preflight-", dir=OUTDIR) as tmp:
        scratch = Path(tmp)
        native = scratch / "native-build"
        result = scratch / "result"
        payload_name = f"{public_base}-MANUAL" if public_base else name
        payload = scratch / payload_name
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
        (payload / "START-HERE.md").write_text(install_note(version, build_number, beta_tag),
                                              encoding="utf-8")
        for note_name in ("NATIONAL-VOWELS.md", "SUGGESTION-REFRESH.md"):
            shutil.copyfile(ROOT / "docs" / note_name, payload / note_name)
        verify_apps(payload, (version, build_number))
        needles = markers([ROOT, native, scratch])
        manifest = inventory(payload, needles)
        release_info = {
            "version": version, "build": build_number, "arch": "arm64",
            "source_commit": None if dirty else revision, "source_clean": not dirty,
            "source_tree": None if dirty else source_tree,
            "signing": "ad-hoc", "notarized": False, "publishable": False,
            "files_sha256": manifest,
        }
        if beta_tag is not None:
            release_info["beta_channel"] = {
                "proposed_release_tag": beta_tag,
                "test_only": True,
                "publisher_review_required": True,
            }
        if pkg:
            release_info["beta_installation"] = {
                "package_signing": "unsigned",
                "notarized": False,
                "installer_domain": HOME_DOMAIN,
                "destinations": [part.home_path for part in COMPONENTS],
                "installer_queries": "verified",
                "installation_test_performed": False,
            }
        (payload / "ReleaseInfo.json").write_text(json.dumps(release_info, indent=2) + "\n")
        manifest = inventory(payload, needles)
        archive_name = public_base + "-MANUAL.zip" if public_base else name + ".zip"
        archive = result / archive_name
        write_zip(archive, payload, set(manifest))
        check_zip(archive, payload_name, set(manifest))
        extract = scratch / "extract"
        extract.mkdir()
        run("ditto", "-x", "-k", archive, extract)
        if inventory(extract / payload_name, needles) != manifest:
            raise PreflightError("extracted bytes differ from the staged payload")
        verify_apps(extract / payload_name, (version, build_number))
        checksums = [f"{sha256(archive)}  {archive.name}"]
        image = None
        if pkg:
            beta_name = public_base or base_name + "-UNSIGNED-BETA"
            installer = result / (beta_name + ".pkg")
            print("Building and reading the unsigned home-only beta package; not installing…", flush=True)
            package_work = scratch / "package"
            recovered = build_beta(installer, extract / payload_name, package_work, version,
                                   build_number, beta_tag)
            exact_apps = {key: digest for key, digest in manifest.items()
                          if PurePosixPath(key).parts[0] in BUNDLES}
            if inventory(recovered, needles) != exact_apps:
                raise PreflightError("package app bytes differ from the verified ZIP")
            verify_apps(recovered, (version, build_number))
            inventory(package_work / "expanded", needles)
            if any(needle in installer.read_bytes() for needle in needles):
                raise PreflightError("machine-specific path in raw package metadata")
            (result / "START-HERE-BETA.txt").write_text(installer_note(version, build_number, beta_tag),
                                                      encoding="utf-8")
            checksums.append(f"{sha256(installer)}  {installer.name}")
            if dmg:
                image_contents = scratch / "beta-image"
                image_contents.mkdir()
                for path in (installer, result / "START-HERE-BETA.txt"):
                    shutil.copyfile(path, image_contents / path.name)
                if sha256(image_contents / installer.name) != sha256(installer):
                    raise PreflightError("disk-image stage does not match the verified package")
                inventory(image_contents, needles)
                image = result / (beta_name + ".dmg")
                volume = f"Borno {beta_tag[1:]} Unsigned Beta" if beta_tag else f"Borno {version} Local Beta"
                make_disk_image(image_contents, image, volume, needles)
                checksums.append(f"{sha256(image)}  {image.name}")
        elif dmg:
            image = result / (name + ".dmg")
            make_disk_image(extract / payload_name, image, f"Borno {version} Local", needles)
            checksums.append(f"{sha256(image)}  {image.name}")
        shutil.copy2(payload / "ReleaseInfo.json", result)
        (result / "SHA256SUMS").write_text("\n".join(checksums) + "\n", encoding="utf-8")
        if public_base is not None:
            if image is None:
                raise PreflightError("public beta image missing")
            stage_public_assets(result, public_base, image, archive, needles)
        # Publish only within the ignored local build tree, never to a service.
        result.rename(current)
        print("PASS: exact ZIP round trip, bundle identities, strict local signatures, "
              "upstream notice and corpus checks, and no known machine paths.")
        if pkg:
            print("PASS: unsigned PKG, home-only choice evaluation, script-free components, "
                  "and exact signed app payloads; installation not run.")
        if public_base is not None:
            print("PASS: exact unsigned beta download set and SHA256SUMS; no release or tag created.")
            print((current / "public-assets").relative_to(ROOT))
        else:
            print(current.relative_to(ROOT))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--allow-dirty", action="store_true", help="marked uncommitted local QA only")
    parser.add_argument("--pkg", action="store_true", help="also build an unsigned, home-only beta package")
    parser.add_argument("--dmg", action="store_true",
                        help="also build and verify a disk image, wrapping the PKG when selected")
    parser.add_argument("--public-beta", metavar="NUMBER",
                        help="stage exactly the verified unsigned DMG, manual ZIP and checksums")
    args = parser.parse_args()
    try:
        build_preflight(allow_dirty=args.allow_dirty, dmg=args.dmg, pkg=args.pkg,
                        public_beta=args.public_beta)
    except (PreflightError, BetaInstallerError, subprocess.CalledProcessError,
            subprocess.TimeoutExpired, OSError, ValueError) as error:
        print(f"Borno preflight: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
