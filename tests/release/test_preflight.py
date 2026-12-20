import sys
import tempfile
import unittest
from pathlib import Path
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from release_preflight import (PreflightError, build_preflight, check_zip, inventory, markers,
                               install_note, installer_note, public_asset_base, public_beta_tag,
                               stage_public_assets, write_zip)


class PrivacyAndArchiveTests(unittest.TestCase):
    def test_scan_finds_machine_prefixes_in_utf8_and_utf16(self):
        with tempfile.TemporaryDirectory() as dir_:
            root = Path(dir_)
            file = root / "fixture"
            detect = markers([Path("/data/synthetic-project")])
            for value in ("/Users/example/fixture", "/data/synthetic-project/build/foo",
                          "/private/tmp/build/foo", "%2Fhome%2Fexample"):
                for code in ("utf8", "utf-16-le", "utf-16-be"):
                    file.write_bytes(value.encode(code))
                    with self.assertRaisesRegex(PreflightError, "machine-specific path in: fixture"):
                        inventory(root, detect)
            file.write_text("~/Library/Input Methods/ and /borno/source")

    def test_inventory_uses_relative_names_and_handles_public_source_alias(self):
        with tempfile.TemporaryDirectory() as dir_:
            root = Path(dir_)
            (root / "example").write_text("Build inputs: /borno/source and ~/Library/Input Methods/")
            self.assertEqual(set(inventory(root, markers([]))), {"example"})

    def test_payload_disallows_link_exactly(self):
        with tempfile.TemporaryDirectory() as dir_:
            root = Path(dir_)
            (root / "linked-file").symlink_to(root / "nothere")
            with self.assertRaisesRegex(PreflightError, "unexpected file in payload"):
                inventory(root, markers([]))

    def test_portable_zip_writes_exact_regular_files_with_executable_permissions(self):
        with tempfile.TemporaryDirectory() as dir_:
            root = Path(dir_)
            payload = root / "package"
            app = payload / "Test.app" / "Contents" / "MacOS"
            app.mkdir(parents=True)
            exe = app / "Test"
            exe.write_bytes(b"executive fixture")
            exe.chmod(0o755)
            archive = root / "archive.zip"
            manifest = set(inventory(payload, ()))
            write_zip(archive, payload, manifest)
            check_zip(archive, "package", manifest)
            with zipfile.ZipFile(archive) as package:
                file = package.getinfo("package/Test.app/Contents/MacOS/Test")
                self.assertTrue((file.external_attr >> 16) & 0o100)

    def test_public_beta_names_and_clean_preflight_requirement(self):
        tag = public_beta_tag("0.4.1", "1")
        self.assertEqual(tag, "v0.4.1-beta.1")
        self.assertEqual(public_asset_base(tag, "10"), "Borno-0.4.1-beta.1-build10-macos-arm64-UNSIGNED")
        for number in ("", "0", "01", "1000", "../../1", "latest", "১"):
            with self.subTest(number=number), self.assertRaises(PreflightError):
                public_beta_tag("0.4.1", number)
        for dirty, dmg, pkg in ((True, True, True), (False, False, True), (False, True, False)):
            with self.subTest(dirty=dirty, dmg=dmg, pkg=pkg), self.assertRaisesRegex(PreflightError, "clean"):
                build_preflight(allow_dirty=dirty, dmg=dmg, pkg=pkg, public_beta="1")

    def test_public_beta_stage_excludes_logs_preview_and_raw_package(self):
        with tempfile.TemporaryDirectory() as dir_:
            result = Path(dir_).resolve()
            base = public_asset_base(public_beta_tag("0.4.1", "1"), "10")
            image, archive = result / "source.dmg", result / "source.zip"
            image.write_bytes(b"synthetic disk image")
            archive.write_bytes(b"synthetic archive")
            for name in ("private-verification.log", "preview.png", "raw.pkg"):
                (result / name).write_bytes(b"this should never enter public-assets")
            stage_public_assets(result, base, image, archive, markers([]))
            published = result / "public-assets"
            self.assertEqual(sorted(p.name for p in published.iterdir()),
                             [f"{base}-MANUAL.zip", f"{base}.dmg", "SHA256SUMS"])
            self.assertEqual((published / f"{base}.dmg").read_bytes(), image.read_bytes())
            self.assertEqual((published / f"{base}-MANUAL.zip").read_bytes(), archive.read_bytes())
            self.assertEqual([line.split()[1] for line in (published / "SHA256SUMS").read_text().splitlines()],
                             [f"{base}.dmg", f"{base}-MANUAL.zip"])

    def test_public_beta_stage_rejects_paths_in_the_downloads(self):
        with tempfile.TemporaryDirectory() as dir_:
            result = Path(dir_).resolve()
            image, archive = result / "source.dmg", result / "source.zip"
            image.write_bytes(b"path leak is /Users/fake/build")
            archive.write_bytes(b"synthetic archive")
            with self.assertRaisesRegex(PreflightError, "machine-specific"):
                stage_public_assets(result, public_asset_base(public_beta_tag("0.4.1", "1"), "10"),
                                    image, archive, markers([]))

    def test_only_public_notes_link_to_their_exact_beta_release(self):
        tag = public_beta_tag("0.4.2", "3")
        repo = "https://github.com/TahsinArafat/BornoMac"
        self.assertEqual(public_asset_base(tag, "15"), "Borno-0.4.2-beta.3-build15-macos-arm64-UNSIGNED")
        for note in (install_note, installer_note):
            with self.subTest(note=note.__name__):
                public = note("0.4.2", "15", tag)
                self.assertIn("0.4.2 beta 3 (build 15)", public.splitlines()[0])
                self.assertIn(f"{repo}/releases/tag/{tag}", public.splitlines()[2])
                self.assertIn(f"{repo}/releases/download/{tag}/SHA256SUMS", public)
                self.assertIn(f"{repo}/tree/{tag}", public)
                self.assertIn("National (Jatiya, vowel shortcuts)", public)
                self.assertIn("National (Jatiya, XKB)", public)
                self.assertIn("bhalo", public)
                self.assertIn("cannot be selected", public)
                self.assertNotIn("https://", note("0.4.2", "15"))
        manual = install_note("0.4.2", "15", tag)
        self.assertIn("[shortcut table](NATIONAL-VOWELS.md)", manual)
        self.assertIn("[practice guide](SUGGESTION-REFRESH.md)", manual)
        self.assertIn(f"{repo}/blob/{tag}/docs/START-HERE.md", installer_note("0.4.2", "15", tag))

    def test_both_downloads_explain_guide_path_and_retained_uninstall(self):
        for note in (install_note("0.4.1", "10"), installer_note("0.4.1", "10")):
            with self.subTest(note=note.splitlines()[0]):
                start = note.lower().index("find borno guide")
                end = note.lower().index("uninstall", start)
                guide = " ".join(note[start:end].split())
                self.assertIn("⇧⌘G (Shift–Command–G)", guide)
                self.assertIn("~/Applications/", guide)
                self.assertIn("not the shared", guide)
                self.assertIn("Input menu", guide)
                self.assertIn("Layout Guide…", guide)
                self.assertIn("Borno’s panel", guide)
                self.assertIn("without enabling Borno" if note.startswith("#") else
                              "do not need to enable Borno", guide)
                uninstall = note[end:]
                self.assertIn("~/Library/Input Methods/Borno.app", uninstall)
                self.assertIn("~/Applications/Borno Guide.app", uninstall)
                self.assertIn("preferences, backups", uninstall)

    def test_archive_file_set_and_root_name(self):
        with tempfile.TemporaryDirectory() as dir_:
            zip_ = Path(dir_) / "local.zip"
            with zipfile.ZipFile(zip_, "w") as package:
                package.writestr("preflight/", b"")
                package.writestr("preflight/intro.md", b"manual install")
            check_zip(zip_, "preflight", {"intro.md"})
            with self.assertRaisesRegex(PreflightError, "did not match"):
                check_zip(zip_, "preflight", {"intro.md", "bundle"})
            with self.assertRaisesRegex(PreflightError, "unexpected ZIP"):
                check_zip(zip_, "different", {"intro.md"})


if __name__ == "__main__":
    unittest.main()
