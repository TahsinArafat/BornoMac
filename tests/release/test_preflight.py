import sys
import tempfile
import unittest
from pathlib import Path
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from release_preflight import PreflightError, check_zip, inventory, markers, write_zip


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
