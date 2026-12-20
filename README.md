# Borno | বর্ণ

**Offline Bangla typing for Apple Silicon Macs.** Use a phonetic layout or a positional keyboard. The three phonetic layouts offer optional offline suggestions without changing what you type unless you choose a suggestion.

[Start here](docs/START-HERE.md) · [Layout reference](LAYOUTS.md) · [Suggestions](SUGGESTIONS.md) · [Release candidate notes](RELEASE-0.4.0-rc.1.md)

## Try it in 60 seconds

Already have Borno enabled? Choose **Borno** from the macOS input menu, reopen that menu, and choose **Typing layout → Borno Phonetic**. In a blank TextEdit document, type `ami bangla likhi.` and press Space. You should see **আমি বাংলা লিখি।**

On this checkout, **Layout Guide…** in the input menu or Preferences opens the visual reference. To browse layouts before installing, build and open **Borno Guide.app**:

```sh
make BUILD="$PWD/build/local" guide
open "$PWD/build/local/Borno Guide.app"
```

The guide shows the fixed keyboard’s four modifier layers and lets you practice with the local engine. Practice does **not** change your active macOS input source or verify typing in other apps. The already-built **0.4.0 RC1** predates the guide; it has **Typing layout** and **Borno Preferences…**, but does not have **Layout Guide…**.

## Install status

| What you have | What to do |
| --- | --- |
| **Source checkout** | On Apple Silicon, run `make BUILD="$PWD/build/local" app guide`. Then follow the [manual setup](docs/START-HERE.md#install-or-update). |
| **Previously built 0.4.0 RC1** | The original local artifact is at `build/releases/0.4.0-rc.1/Borno.app` on the machine where it was built. It was ad-hoc signed for local testing; it is not a public installer. |
| **GitHub download** | Check [GitHub Releases](https://github.com/TahsinArafat/BornoMac/releases). When this guide was written, there was no published installer. A GitHub source archive does not contain a runnable app. |

Requires an **Apple Silicon Mac**. The build targets macOS **13.0 or newer**, but not all versions and host apps have been tested. There is no Intel build. To install, copy **Borno.app** to `~/Library/Input Methods/`, then add **Borno** in **System Settings → Keyboard → Text Input → Edit**. The optional **Borno Guide.app** can stay outside Input Methods. Building either app does not enable an input source or change your settings.

## Pick a layout

| Layout | Quick example |
| --- | --- |
| **Borno Phonetic** | `ami bangla likhi.` → আমি বাংলা লিখি। |
| **Avro Phonetic (iAvro)** | `ngO` → ঙ্গো |
| **Khipro Classic** | `baxla` → বাংলা |
| **National (Jatiya, XKB)** | Physical `fhQVh` → বাংলা |
| **Probhat (XKB)** | Physical `baLla` → বাংলা |
| **Latin · macOS pass-through** | Continue with the host’s normal input and shortcuts. |

In a positional sequence, uppercase means **Shift**. [See the exact variants, controls and known differences](LAYOUTS.md). The layouts are not interchangeable with similarly named Windows or other desktop keyboards.

For suggestions, try `bhalo` in Borno Phonetic. **ভাল** stays first; press **Down**, then **Return**, to choose **ভালো**. Space and ordinary Return keep the exact typed spelling. [How suggestions work](SUGGESTIONS.md).

## Troubleshoot or roll back

If Borno does not appear after copying it, save your work, sign out of macOS, sign back in and check the Keyboard settings again. [Apple documents that InputMethodKit discovery may require a new login](https://developer.apple.com/forums/thread/775526). Do not disable Gatekeeper, strip quarantine or grant extra permissions to get an unsigned download running.

The first key after switching can still be delayed or come through as Latin. The guide does not change startup behavior. To compare, switch from the input menu and then with **Ctrl+Space** if configured. [Run the short blank-document test or restore your old copy](docs/START-HERE.md#first-key-delay).

## Build and verify

On an Apple Silicon Mac with Xcode Command Line Tools, Rust 1.85+ and Python 3.10+:

```sh
make BUILD="$PWD/build/local" verify
```

- **`make verify`** runs local build checks, Rust/C and AppKit fixtures, and isolated InputMethodKit startup. It does not change the active input source. Live typing in your editor is a separate check.
- **`make verify-headless`** runs the repository’s CI checks without GUI automation, installing an input method, or uploading binaries.
- **`make bench-bridge`** measures a warm synthetic Rust–Swift bridge, not latency from selecting the input source to typing the first key.

[Architecture](ARCHITECTURE.md) · [Core and test corpus](CORE.md) · [Troubleshooting and comparison](docs/START-HERE.md)

### Preparing a download

Current development version: **0.4.1**. For a versioned local archive containing both apps,
run `make release-preflight` from a clean checkout. It builds and tests both apps in a
fresh directory, removes known local build-path references, verifies the unpacked archive,
and writes SHA-256 checksums. It does not install anything, use a Developer ID certificate,
contact Apple, or publish a release.

For an **unsigned local beta**, `make release-package-beta` also creates a
home-directory-only `.pkg` and a disk image containing it. This requires no
Apple membership. The package does not enable Borno or modify your preferences,
and macOS may block downloaded unsigned software. It is not a public installer.
[Read the distribution checklist](docs/DISTRIBUTION.md).

### Data and code notices

Borno uses Apple’s InputMethodKit for macOS integration and Rust for typing rules. The suggestion worker reads the bundled [CC0 vocabulary](data/bn/NOTICE.md). Borno does not use a global key monitor, cloud suggestions or personal typing history. For the corresponding data and source notices see [Avro/MPL-1.1](crates/borno-core/data/avro/NOTICE.md), [Khipro/MIT](crates/borno-core/data/khipro/NOTICE.md) and [XKB positional layouts](crates/borno-core/data/fixed/PROVENANCE.md).
