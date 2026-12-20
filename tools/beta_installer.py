"""Build and inspect an unsigned, home-only macOS beta package. Never install."""
from __future__ import annotations

from dataclasses import dataclass
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
from urllib.parse import urlsplit
import xml.etree.ElementTree as ET

PRODUCT_ID = "org.borno.installer.local-beta"
HOME_DOMAIN = "CurrentUserHomeDirectory"
MINIMUM_OS = "13.0"
RESOURCES = {"Welcome.html": "welcome", "Conclusion.html": "conclusion"}
PUBLIC_REPO_URL = "https://github.com/TahsinArafat/BornoMac"


class BetaInstallerError(Exception):
    """The modern macOS installer could not be built or verified."""


@dataclass(frozen=True)
class Component:
    choice: str
    package: str
    app: str
    bundle_id: str
    executable: str
    location: str
    title: str

    @property
    def identifier(self) -> str:
        return f"{PRODUCT_ID}.{self.choice}"

    @property
    def home_path(self) -> str:
        return f"~{self.location}/{self.app}"

    def plist(self) -> dict:
        return {
            "RootRelativeBundlePath": self.app,
            "BundleIsRelocatable": False,
            "BundleIsVersionChecked": True,
            "BundleHasStrictIdentifier": True,
            "BundleOverwriteAction": "upgrade",
        }


COMPONENTS = (
    Component("keyboard", "Keyboard.pkg", "Borno.app", "org.borno.inputmethod.Borno",
              "Borno", "/Library/Input Methods", "Borno keyboard"),
    Component("guide", "Guide.pkg", "Borno Guide.app", "org.borno.guide.Borno",
              "BornoGuide", "/Applications", "Borno Guide (Home Applications)"),
)


def native(*command: str | Path, status: int = 0) -> bytes:
    """No sudo, install, credential lookup, network, or security overrides."""
    proc = subprocess.run([str(arg) for arg in command], check=False, capture_output=True,
                          env={**os.environ, "LC_ALL": "C"}, timeout=60)
    if proc.returncode != status:
        raise BetaInstallerError(f"{Path(command[0]).name} failed with status {proc.returncode}")
    return proc.stdout


def release_heading(version: str, build: str, beta_tag: str | None = None) -> str:
    if beta_tag is not None:
        match = re.fullmatch(rf"v{re.escape(version)}-beta\.([1-9][0-9]{{0,2}})", beta_tag)
        if not match:
            raise BetaInstallerError("public beta tag does not match the bundle version")
        version = f"{version} beta {match[1]}"
    return f"Borno {version} (build {build})"


def distribution(version: str, build: str, beta_tag: str | None = None) -> ET.Element:
    product = ET.Element("installer-gui-script", {"minSpecVersion": "2"})
    warning = "Unsigned Beta" if beta_tag else "Unsigned Local Beta"
    ET.SubElement(product, "title").text = f"{release_heading(version, build, beta_tag)} • {warning}"
    ET.SubElement(product, "options", {
        "customize": "never", "hostArchitectures": "arm64",
        "allow-external-scripts": "false", "require-scripts": "false",
    })
    # A component install-location is relative to the home domain. Never
    # enable LocalSystem or a volume root; the component .pkg isn't shipped
    # as a separately installable file.
    ET.SubElement(product, "domains", {
        "enable_anywhere": "false", "enable_currentUserHome": "true",
        "enable_localSystem": "false",
    })
    allowed = ET.SubElement(ET.SubElement(product, "volume-check"), "allowed-os-versions")
    ET.SubElement(allowed, "os-version", {"min": MINIMUM_OS})
    for filename, element in RESOURCES.items():
        ET.SubElement(product, element, {"file": filename, "mime-type": "text/html"})
    outline = ET.SubElement(product, "choices-outline")
    for part in COMPONENTS:
        ET.SubElement(outline, "line", {"choice": part.choice})
        choice = ET.SubElement(product, "choice", {
            "id": part.choice, "title": part.title,
            "description": f"Installs {part.home_path} for your account only.",
            "start_selected": "true",
        })
        ET.SubElement(choice, "pkg-ref", {"id": part.identifier})
    for part in COMPONENTS:
        ET.SubElement(product, "pkg-ref", {
            "id": part.identifier, "version": f"{version}.{build}", "onConclusion": "None",
        }).text = part.package
    return product


def installer_resources(version: str, build: str,
                        beta_tag: str | None = None) -> dict[str, str]:
    heading = release_heading(version, build, beta_tag)
    channel = "beta" if beta_tag else "local beta"
    links = (
        f'<p><a href="{PUBLIC_REPO_URL}/releases/tag/{beta_tag}">Release notes</a>'
        f' · <a href="{PUBLIC_REPO_URL}/blob/{beta_tag}/docs/START-HERE.md">Install and uninstall guide</a>'
        f' · <a href="{PUBLIC_REPO_URL}/tree/{beta_tag}">Exact source and build instructions</a></p>'
        if beta_tag else ""
    )

    def page(title: str, body: str) -> str:
        return (f'<!doctype html>\n<html lang="en"><head><meta charset="utf-8">'
                f"<title>{title}</title>"
                "<style>body{font:15px/1.45 -apple-system,sans-serif;margin:16px}"
                "h1{font-size:24px}h2{font-size:18px}</style>"
                f"</head><body><h1>{title}</h1>{body}</body></html>\n")

    return {
        "Welcome.html": page(
            heading,
            f"<p><strong>Unsigned, unnotarized {channel}.</strong> Apple Silicon, macOS 13 or later.</p>"
            "<p>This installer copies two apps into your home folder. It does not enable or select "
            "the keyboard.</p>"
            "<ul><li><strong>Borno</strong> (keyboard): <code>~/Library/Input Methods/</code></li>"
            "<li><strong>Borno Guide</strong> (standalone app): <code>~/Applications/</code>, "
            "not the shared <code>/Applications/</code> folder.</li></ul>"
            "<p>The final screen shows how to open the Guide without enabling the keyboard.</p>"
            "<p>Before updating, switch to another input source and keep your working "
            "Borno.app and Guide (if installed) backed up outside their install folders.</p>"
            "<p>If macOS blocks this test package, stop. Do not turn off macOS security protections.</p>" + links,
        ),
        "Conclusion.html": page(
            "Open Borno Guide",
            "<p>Find the Guide in <strong>your home Applications folder</strong>, not the shared "
            "<code>/Applications/</code> folder. You do not need to enable the keyboard to use it.</p>"
            "<ol><li>Switch to Finder and press <strong>⇧⌘G (Shift–Command–G)</strong>, or choose "
            "<strong>Go → Go to Folder</strong>.</li><li>Enter <code>~/Applications/</code> and press "
            "<strong>Return</strong>.</li><li>Double-click <strong>Borno Guide</strong>.</li></ol>"
            "<h2>Enable the keyboard (optional)</h2>"
            "<p>In <strong>System Settings → Keyboard → Text Input → Edit → + → Bengali</strong>, "
            "add Borno. If it does not appear, save your work and sign out and back in before "
            "retrying. The installer does not sign you out.</p>"
            "<p>Once Borno is selected in the macOS Input menu, reopen the menu and choose "
            "<strong>Layout Guide…</strong> to view the layout reference in Borno’s panel.</p>"
            "<h2>Try the National vowel shortcuts</h2>"
            "<p>In Borno Guide, open <strong>Layouts → National (Jatiya, vowel shortcuts)</strong>. "
            "Press and release <strong>g</strong>, then press <strong>h</strong> for <strong>আ</strong>. "
            "The original National (Jatiya, XKB) layout is unchanged.</p>"
            "<p>Before rolling back to build 13 or earlier, reselect National (Jatiya, XKB) if you chose "
            "the new mode. Switch to another input source before restoring your backup.</p>" + links,
        ),
    }


def xml(path: Path) -> ET.Element:
    data = path.read_bytes()
    if b"<!DOCTYPE" in data or b"<!ENTITY" in data:
        raise BetaInstallerError("unexpected document type in package metadata")
    try:
        return ET.fromstring(data)
    except ET.ParseError as error:
        raise BetaInstallerError("malformed package metadata") from error


def shape(node: ET.Element) -> tuple:
    return (node.tag, node.attrib, (node.text or "").strip(), tuple(map(shape, node)))


def verify_distribution(actual: ET.Element, version: str, build: str,
                        beta_tag: str | None = None):
    expected = distribution(version, build, beta_tag)
    allowed = ("pkg-ref", "product")
    if (actual.tag != expected.tag or actual.attrib != expected.attrib
            or [shape(x) for x in actual if x.tag not in allowed]
            != [shape(x) for x in expected if x.tag != "pkg-ref"]):
        raise BetaInstallerError("installer routes, host limits, or choices changed")
    products = [shape(product) for product in actual.findall("product")]
    if products != [("product", {"id": PRODUCT_ID, "version": f"{version}.{build}"}, "", ())]:
        raise BetaInstallerError("unexpected product version or ID")

    refs = actual.findall("pkg-ref")
    if len(refs) != 2 * len(COMPONENTS):
        raise BetaInstallerError("unexpected component reference count")
    for part in COMPONENTS:
        group = [r for r in refs if r.get("id") == part.identifier]
        files = [r for r in group if (r.text or "").strip()]
        metadata = [shape(r) for r in group if not (r.text or "").strip()]
        if len(files) != 1 or len(metadata) != 1:
            raise BetaInstallerError("missing component reference or bundle metadata")
        file = files[0]
        attrs = dict(file.attrib)
        for field in ("installKBytes", "updateKBytes"):
            value = attrs.pop(field, "0")
            if not re.fullmatch(r"[0-9]+", value):
                raise BetaInstallerError("invalid component size")
        if (len(file) or (file.text or "").strip() != f"#{part.package}"
                or attrs != {"id": part.identifier, "version": f"{version}.{build}",
                             "onConclusion": "None"}):
            raise BetaInstallerError("component route can cause different installation")
        bundle = ("bundle", {"id": part.bundle_id, "path": part.app,
                             "CFBundleShortVersionString": version, "CFBundleVersion": build}, "", ())
        if metadata[0] != ("pkg-ref", {"id": part.identifier}, "",
                           (("bundle-version", {}, "", (bundle,)),)):
            raise BetaInstallerError("wrong version or identity of referenced bundle")


def verify_component(info: ET.Element, part: Component, version: str, build: str):
    required = {
        "identifier": part.identifier,
        "version": f"{version}.{build}",
        "install-location": part.location,
        "minimumSystemVersion": MINIMUM_OS,
        "postinstall-action": "none",
        "relocatable": "false",
    }
    optional = {"overwrite-permissions", "format-version", "generator-version", "auth"}
    if (info.tag != "pkg-info" or any(info.get(k) != v for k, v in required.items())
            or set(info.attrib) - set(required) - optional):
        raise BetaInstallerError("incorrect component install path, version, or restart policy")
    children = ("bundle", "payload", "bundle-version", "upgrade-bundle", "update-bundle",
                "atomic-update-bundle", "strict-identifier", "relocate")
    if sorted(n.tag for n in info) != sorted(children):
        raise BetaInstallerError("unknown or scripted component metadata")
    if dict(info.find("bundle").attrib) != {
        "path": f"./{part.app}", "id": part.bundle_id,
        "CFBundleShortVersionString": version, "CFBundleVersion": build,
    }:
        raise BetaInstallerError("unexpected installed app or version")
    for rule in ("bundle-version", "upgrade-bundle", "strict-identifier"):
        if shape(info.find(rule)) != (rule, {}, "", (("bundle", {"id": part.bundle_id}, "", ()),)):
            raise BetaInstallerError("upgrade version or identity guard is missing")
    for rule in ("relocate", "update-bundle", "atomic-update-bundle"):
        if shape(info.find(rule)) != (rule, {}, "", ()):
            raise BetaInstallerError("unexpected relocation or file merge rule")


def verify_domains_and_choices(domain: object, choices: object):
    if domain != [{"Domain": HOME_DOMAIN}]:
        raise BetaInstallerError("macOS Installer did not report a home-only package")
    if not isinstance(choices, list) or len(choices) != 1 or not isinstance(choices[0], dict):
        raise BetaInstallerError("unexpected Installer choices")
    items = choices[0].get("childItems")
    if not isinstance(items, list) or len(items) != len(COMPONENTS):
        raise BetaInstallerError("Installer did not report the two expected components")
    for item, part in zip(items, COMPONENTS):
        if (not isinstance(item, dict) or item.get("choiceIdentifier") != part.choice
                or item.get("choiceTitle") != part.title or item.get("choiceIsSelected") != 1
                or item.get("choiceIsEnabled") is not True or item.get("childItems") != []):
            raise BetaInstallerError("Installer did not select both apps")
        active = item.get("pathsOfActivePackagesInChoice")
        if not isinstance(active, list) or len(active) != 1 or not isinstance(active[0], str):
            raise BetaInstallerError("Installer did not report the expected component")
        active_url = urlsplit(active[0])
        if active_url.scheme != "file" or active_url.fragment != part.package:
            raise BetaInstallerError("Installer did not bind the expected local component")


def verify_bom(entries: list[str], paths: set[str]):
    expected = {"."} | {f"./{name}" for name in paths}
    # Apple pkgbuild may represent the filesystem-applied resource metadata
    # as AppleDouble entries. Permit only companions to the exact known
    # payload objects. pkgutil --expand-full consumes the companions; its
    # normal-files digest is compared independently. There is no
    # extended-attribute stripping step.
    companions = {f"./{Path(path).with_name('._' + Path(path).name).as_posix()}" for path in paths}
    actual = set(entries)
    if (len(actual) != len(entries) or expected - actual or actual - expected - companions):
        raise BetaInstallerError("unexpected paths in the package bill of materials")


def build_beta(archive: Path, apps: Path, scratch: Path, version: str, build: str,
               beta_tag: str | None = None) -> Path:
    scratch.mkdir()
    parts = scratch / "components"
    resources = scratch / "resources"
    parts.mkdir()
    resources.mkdir()
    texts = installer_resources(version, build, beta_tag)
    for filename, body in texts.items():
        (resources / filename).write_text(body, encoding="utf-8")
    dist = scratch / "Distribution.xml"
    ET.ElementTree(distribution(version, build, beta_tag)).write(
        dist, encoding="utf-8", xml_declaration=True)
    for part in COMPONENTS:
        root = scratch / part.choice
        shutil.copytree(apps / part.app, root / part.app)
        plist = scratch / (part.choice + ".plist")
        plist.write_bytes(plistlib.dumps([part.plist()]))
        native("/usr/bin/pkgbuild", "--root", root, "--component-plist", plist,
               "--identifier", part.identifier, "--version", f"{version}.{build}",
               "--install-location", part.location, "--min-os-version", MINIMUM_OS,
               parts / part.package)
    native("/usr/bin/productbuild", "--distribution", dist, "--resources", resources,
           "--package-path", parts, "--identifier", PRODUCT_ID, "--version", f"{version}.{build}",
           archive)
    state = native("/usr/sbin/pkgutil", "--check-signature", archive, status=1)
    if b"Status: no signature" not in state:
        raise BetaInstallerError("the beta's expected unsigned state was not confirmed")

    # These two explicit Apple Installer information queries never install.
    domain = plistlib.loads(native("/usr/sbin/installer", "-dominfo", "-plist", "-pkg", archive))
    choices = plistlib.loads(native("/usr/sbin/installer", "-showChoicesXML", "-pkg", archive,
                                    "-target", HOME_DOMAIN))
    verify_domains_and_choices(domain, choices)

    expanded = scratch / "expanded"
    native("/usr/sbin/pkgutil", "--expand-full", archive, expanded)
    if {x.name for x in expanded.iterdir()} != {"Resources", "Distribution",
                                               *(p.package for p in COMPONENTS)}:
        raise BetaInstallerError("unexpected package plug-in, script, or resource")
    verify_distribution(xml(expanded / "Distribution"), version, build, beta_tag)
    if {x.name for x in (expanded / "Resources").iterdir()} != set(texts):
        raise BetaInstallerError("unexpected Installer UI resources")
    for filename, body in texts.items():
        if (expanded / "Resources" / filename).read_bytes() != body.encode():
            raise BetaInstallerError("Installer UI resource differs from the generated copy")

    # Return the exact unwrapped apps for the caller's full binary, notice,
    # dictionary, signature, and compiled-identity checks.
    recovered = scratch / "recovered-apps"
    recovered.mkdir()
    for part in COMPONENTS:
        component = expanded / part.package
        if {x.name for x in component.iterdir()} != {"Bom", "PackageInfo", "Payload"}:
            raise BetaInstallerError("unexpected component script or extra archive member")
        verify_component(xml(component / "PackageInfo"), part, version, build)
        payload = component / "Payload"
        if {x.name for x in payload.iterdir()} != {part.app}:
            raise BetaInstallerError("unexpected component payload root")
        intended = scratch / part.choice
        intended_paths = {x.relative_to(intended).as_posix() for x in intended.rglob("*")}
        actual_paths = {x.relative_to(payload).as_posix() for x in payload.rglob("*")}
        if actual_paths != intended_paths:
            raise BetaInstallerError("expanded package file and directory sets differ")
        for name in intended_paths:
            if (stat.S_IMODE((intended / name).stat().st_mode)
                    != stat.S_IMODE((payload / name).lstat().st_mode)):
                raise BetaInstallerError("an expanded package mode differs")
        verify_bom(native("/usr/bin/lsbom", "-s", component / "Bom").decode().splitlines(),
                   intended_paths)
        (payload / part.app).rename(recovered / part.app)
    return recovered
