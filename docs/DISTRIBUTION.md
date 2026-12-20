# Borno distribution checklist

## 1. Local preflight (does not need an Apple account)

1. Commit the intended source, with both app bundle plists carrying the same version and build. The keyboard's InputMethodKit identifier does not change between versions.
2. Run `make release-preflight` on the Apple Silicon build Mac. To test a compressed disk image as well as the ZIP, run `python3 tools/release_preflight.py --dmg`. The tool keeps both results under `build/release-preflight/` with a source commit and conspicuous `LOCAL` label. It refuses to replace an existing package and never overwrites the 0.4.0 RC1 archive.
3. Verify `shasum -a 256 -c SHA256SUMS` from the artifact directory. The script already checked that the exact two signed arm64 bundles (Borno and Borno Guide), notices, the MIT Avro rule source, dictionary and manual instructions survive ZIP extraction byte-for-byte. Optional DMG verification checks the local image integrity; it is not an installation test.
4. Read `ReleaseInfo.json` for the payload file digest manifest and the local status; the ZIP checksum also covers the manifest itself. Its private test log and native preview fixtures are separate from the archive. Do not upload those logs. The build remaps compiler paths, strips linker debug metadata before signing, and rejects known host-workspace path markers in generated binaries and files; that is not a substitute for reviewing the precise download for secrets, personal data, licenses, and expected content.

The local apps are ad-hoc signed and not notarized. This preflight archive is for local testing, not the staged public beta or a production download. Do not tell users to disable Gatekeeper or strip quarantine.

### Unsigned local beta package (no Apple membership required)

Run `make release-package-beta` from a clean Apple Silicon checkout (or run
`python3 tools/release_preflight.py --pkg` to build the ZIP and PKG without the
disk image). The exact same app bytes go into the ZIP and an unsigned,
unnotarized package. The optional DMG contains the unsigned package and its
beta instructions. These artifacts get a separate output directory and do
not replace an earlier preflight. The ZIP is the manual-copy fallback.

The package enables only [Apple's home-directory installation domain](https://developer.apple.com/library/archive/documentation/DeveloperTools/Reference/DistributionDefinitionRef/Chapters/Distribution_XML_Ref.html).
It declares macOS 13 or later and Apple Silicon, targeting
`~/Library/Input Methods/Borno.app` and `~/Applications/Borno Guide.app`. It
contains no scripts, no preference writes, no global installs, no automatic
input-source registration/selection, and no forced logout. The components
declare strict bundle identities, fixed locations and version checking.
Keep backups before installing an update; those guards are not a substitute
for rollback testing.

The builder checks both choices with read-only macOS Installer queries, the
expanded destinations, package and app versions, and exact app bytes and
signatures. It checks DMG integrity when requested. It never runs an install,
upgrade or rollback or tests Gatekeeper acceptance. If macOS blocks a copy,
do not turn off security protections. Local unsigned packaging is not the
same as [signed and notarized distribution](https://support.apple.com/en-us/102445).

## 2. Public unsigned beta (test-only)

An authorized public beta does not require an Apple Developer membership,
Developer ID signatures or notarization. From a clean Apple Silicon
checkout of the exact public source commit intended for the tag, run:

```sh
make release-stage-public-beta RELEASE_BETA=3
```

For **v0.4.2-beta.3 (build 15)**, the target stages just these downloads under
`build/release-preflight/Borno-0.4.2-beta.3-build15-macos-arm64-UNSIGNED-PKG/public-assets/`:

- `Borno-0.4.2-beta.3-build15-macos-arm64-UNSIGNED.dmg`: the unsigned
  Home-only installer and its offline install/uninstall guide.
- `Borno-0.4.2-beta.3-build15-macos-arm64-UNSIGNED-MANUAL.zip`: both apps
  plus offline install/uninstall, National shortcut, and suggestion refresh guides.
- `SHA256SUMS`: checksums for those two exact downloads.

The guides in the staged ZIP and DMG link to the release page and corresponding source for that exact beta.
Staging does not create a tag, upload files or publish a GitHub release.
Review the exact assets and their notices, confirm that `ReleaseInfo.json`
in the ZIP matches the intended public source commit and tree, and verify
`shasum -a 256 -c SHA256SUMS`. If publishing is authorized, mark it as a
**prerelease** and attach only those three files. Download and recheck them
after publication. Do not upload the local build directory, raw package,
previews or private logs. See the [install and uninstall guide](START-HERE.md).

The beta preflight checks the native build and synthetic tests, the two
arm64 app bundles' ad-hoc signatures and exact unpacked bytes, upstream
notices and dictionary, known private-path markers, Home-only installer
choices, absence of installer scripts, DMG integrity and checksums. The
installer package is **unsigned**, and neither it nor the apps are
notarized. No fresh install, upgrade, rollback, Gatekeeper acceptance or
live cross-app typing is verified by this preflight. If macOS blocks a
download, stop. Do not disable Gatekeeper or strip quarantine. A local build
from [source](../README.md) is separate from testing the downloadable beta.

## 3. Production distribution signature (maintainer gate)

Securely provision an authorized **Developer ID Application** identity in the signing environment. Prepare a fresh distribution staging copy, not the immutable local test archive. Sign both apps using that identity, the hardened runtime, and a secure timestamp. Strictly verify signatures after any packaging step. Include the first-party GPL license, upstream notices, and pinned MIT Avro sources in both bundles before signing. Do not add signing credentials, certificates' private keys, Apple ID access, or a private notary profile to Git or public CI.

A manually copied two-app disk image is the simplest first distribution: users open Borno Guide normally and follow the clearly separate directions for putting the keyboard in `~/Library/Input Methods/`. For a production version of the installer package, use a **Developer ID Installer** signature for the package, and a Developer ID Application signature for its app payloads. Do not have a package auto-enable input sources, edit HIToolbox preferences, kill processes, bypass Gatekeeper, or remove a working rollback copy. [Apple’s packaging guide](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) explains signing the app and container.

## 4. Production notarization and a real installation check (separate approval)

After explicit approval for submitting the exact distribution artifact to Apple, the maintainer uses Apple's `notarytool` with an authorized Keychain profile. Notarize the final outer container, confirm acceptance, staple the ticket to a supported disk image/package, and validate it. A ZIP is a submission container, not something to staple directly. Signatures, secure timestamps, and notarization requirements are described in [Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) and [workflow reference](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

Before a signed production release:

- Verify the exact final bytes, Developer ID signatures, notarization/stapling and fresh checksums after the final modification. Review files and logs for private paths and credentials, redistributable sources, and brand/license accuracy.
- Test the signed download on a clean Apple Silicon Mac/account with Gatekeeper enabled. Check first installation, discovery after login when needed, selection, using both apps, update and rollback. Confirm only Borno goes into Input Methods. Use synthetic words in blank editors; cover TextEdit, Safari/Chrome and VS Code. The native test suite does not make a compatibility promise for any of those installed paths or for every macOS version.
- Describe the remaining possible first-key delay after switching. Compare the input menu and Ctrl+Space if configured, rather than promising all apps deliver the first event without delay. Borno does not install a global monitor to recover it.
- Publish only on separate approval for that exact tagged binary, with a matching public source revision, exact version, install instructions, and SHA-256. Verify the resulting asset after downloading. A Git tag, source-only release, unsigned beta or local test DMG does not pass this production gate.

The preflight does not perform Developer ID signing, notarization, installation, settings changes or publication.
