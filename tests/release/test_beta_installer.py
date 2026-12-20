import sys
import unittest
from pathlib import Path
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from beta_installer import (
    BetaInstallerError, COMPONENTS, HOME_DOMAIN, MINIMUM_OS, PRODUCT_ID,
    distribution, installer_resources, verify_bom, verify_component,
    verify_distribution, verify_domains_and_choices,
)

VERSION, BUILD = "0.4.1", "10"


def product_fixture(version=VERSION, build=BUILD, beta_tag=None):
    result = distribution(version, build, beta_tag)
    for node in result.findall("pkg-ref"):
        node.text = "#" + node.text
        node.set("installKBytes", "120")
    for part in COMPONENTS:
        ref = ET.SubElement(result, "pkg-ref", {"id": part.identifier})
        ET.SubElement(ET.SubElement(ref, "bundle-version"), "bundle", {
            "id": part.bundle_id, "path": part.app,
            "CFBundleShortVersionString": version, "CFBundleVersion": build,
        })
    ET.SubElement(result, "product", {"id": PRODUCT_ID, "version": f"{version}.{build}"})
    return result


def component_fixture(part):
    result = ET.Element("pkg-info", {
        "identifier": part.identifier, "version": f"{VERSION}.{BUILD}",
        "install-location": part.location, "minimumSystemVersion": MINIMUM_OS,
        "postinstall-action": "none", "relocatable": "false",
    })
    ET.SubElement(result, "bundle", {
        "id": part.bundle_id, "path": f"./{part.app}",
        "CFBundleShortVersionString": VERSION, "CFBundleVersion": BUILD,
    })
    for rule in ("payload", "update-bundle", "atomic-update-bundle", "relocate"):
        ET.SubElement(result, rule)
    for rule in ("bundle-version", "upgrade-bundle", "strict-identifier"):
        ET.SubElement(ET.SubElement(result, rule), "bundle", {"id": part.bundle_id})
    return result


def choices_fixture():
    return [{"childItems": [{
        "choiceIdentifier": part.choice, "choiceTitle": part.title, "choiceIsSelected": 1,
        "choiceIsEnabled": True, "childItems": [],
        "pathsOfActivePackagesInChoice": [f"file://localhost/Borno.pkg#{part.package}"],
    } for part in COMPONENTS]}]


class BetaInstallerTests(unittest.TestCase):
    def test_home_only_arm64_script_free_product_and_exact_components(self):
        verify_distribution(product_fixture(), VERSION, BUILD)
        for part in COMPONENTS:
            verify_component(component_fixture(part), part, VERSION, BUILD)
            self.assertFalse(part.plist()["BundleIsRelocatable"])
            self.assertTrue(part.plist()["BundleHasStrictIdentifier"])
            self.assertTrue(part.plist()["BundleIsVersionChecked"])
        self.assertEqual([p.home_path for p in COMPONENTS],
                         ["~/Library/Input Methods/Borno.app", "~/Applications/Borno Guide.app"])

    def test_reject_global_domain_unapproved_arch_and_installer_javascript(self):
        for node, key, value in (
            ("domains", "enable_localSystem", "true"),
            ("domains", "enable_anywhere", "true"),
            ("options", "hostArchitectures", "arm64,x86_64"),
            ("options", "allow-external-scripts", "true"),
            ("volume-check/allowed-os-versions/os-version", "min", "12.0"),
        ):
            with self.subTest(key=key):
                item = product_fixture()
                item.find(node).set(key, value)
                with self.assertRaises(BetaInstallerError):
                    verify_distribution(item, VERSION, BUILD)
        item = product_fixture()
        ET.SubElement(item, "script", {})
        with self.assertRaises(BetaInstallerError):
            verify_distribution(item, VERSION, BUILD)

    def test_reject_component_version_redirection_script_restart_or_relocation(self):
        for key, value in (
            ("install-location", "/Applications"),
            ("version", f"{VERSION}.{int(BUILD) + 1}"),
            ("postinstall-action", "restart"),
            ("relocatable", "true"),
        ):
            with self.subTest(key=key):
                part = COMPONENTS[0]
                info = component_fixture(part)
                info.set(key, value)
                with self.assertRaises(BetaInstallerError):
                    verify_component(info, part, VERSION, BUILD)
        for rule in ("scripts", "strict-identifier", "bundle-version"):
            info = component_fixture(COMPONENTS[0])
            if rule == "scripts":
                ET.SubElement(info, rule, {})
            else:
                info.remove(info.find(rule))
            with self.assertRaises(BetaInstallerError):
                verify_component(info, COMPONENTS[0], VERSION, BUILD)

    def test_installer_reports_home_domain_and_two_selected_apps(self):
        verify_domains_and_choices([{"Domain": HOME_DOMAIN}], choices_fixture())
        with self.assertRaises(BetaInstallerError):
            verify_domains_and_choices([{"Domain": HOME_DOMAIN}, {"Domain": "LocalSystem"}],
                                       choices_fixture())
        for key, wrong in (("choiceIsSelected", 0), ("choiceIsEnabled", False),
                           ("pathsOfActivePackagesInChoice", ["file://localhost/Borno.pkg#Wrong.pkg"])):
            items = choices_fixture()
            items[0]["childItems"][1][key] = wrong
            with self.assertRaises(BetaInstallerError):
                verify_domains_and_choices([{"Domain": HOME_DOMAIN}], items)

    def test_only_exact_bom_inventory_and_its_known_appledouble_companions(self):
        paths = {"A.app", "A.app/Contents", "A.app/Contents/Info.plist"}
        expected = [".", *sorted(f"./{path}" for path in paths)]
        verify_bom(expected, paths)
        verify_bom(expected + ["./._A.app", "./A.app/Contents/._Info.plist"], paths)
        for extra in ("./A.app/Contents/script", "./._users", "./A.app/../unexpected", "./A.app"):
            with self.assertRaises(BetaInstallerError):
                verify_bom([*expected, extra], paths)
        with self.assertRaises(BetaInstallerError):
            verify_bom(expected[:-1], paths)

    def test_installer_welcome_discloses_unsigned_status_no_forced_setting(self):
        ui = installer_resources(VERSION, BUILD)
        self.assertIn("Unsigned, unnotarized local beta", ui["Welcome.html"])
        self.assertIn("~/Library/Input Methods/", ui["Welcome.html"])
        self.assertIn("~/Applications/", ui["Conclusion.html"])
        self.assertIn("does not sign you out", ui["Conclusion.html"])

    def test_public_beta_identifies_exact_release_in_installer(self):
        version, build, tag = "0.4.2", "15", "v0.4.2-beta.3"
        actual = product_fixture(version, build, tag)
        verify_distribution(actual, version, build, tag)
        self.assertEqual(actual.findtext("title"),
                         "Borno 0.4.2 beta 3 (build 15) • Unsigned Beta")
        with self.assertRaises(BetaInstallerError):
            verify_distribution(actual, version, build, "v0.4.2-beta.2")
        with self.assertRaises(BetaInstallerError):
            installer_resources(version, build, "v0.4.1-beta.2")
        resources = installer_resources(version, build, tag)
        self.assertIn("<h1>Borno 0.4.2 beta 3 (build 15)</h1>", resources["Welcome.html"])
        repo = "https://github.com/TahsinArafat/BornoMac"
        for page in resources.values():
            self.assertIn(f"{repo}/releases/tag/{tag}", page)
            self.assertIn(f"{repo}/blob/{tag}/docs/START-HERE.md", page)
            self.assertIn(f"{repo}/tree/{tag}", page)
            self.assertNotIn("Unsigned, unnotarized local beta", page)
        self.assertIn("National (Jatiya, vowel shortcuts)", resources["Conclusion.html"])

    def test_guide_location_is_visibly_distinct_and_independent(self):
        self.assertEqual(distribution(VERSION, BUILD).find("choice[@id='guide']").get("title"),
                         "Borno Guide (Home Applications)")
        ui = installer_resources(VERSION, BUILD)
        for page in ui.values():
            self.assertIn('charset="utf-8"', page)
            self.assertIn("<code>~/Applications/</code>", page)
            self.assertIn("not the shared <code>/Applications/</code>", page)
        finish = ui["Conclusion.html"]
        self.assertLess(finish.index("<h1>Open Borno Guide</h1>"),
                        finish.index("<h2>Enable the keyboard (optional)</h2>"))
        for action in ("⇧⌘G (Shift–Command–G)", "Go → Go to Folder", "Double-click",
                       "You do not need to enable the keyboard", "Layout Guide…", "Borno’s panel"):
            self.assertIn(action, finish)


if __name__ == "__main__":
    unittest.main()
