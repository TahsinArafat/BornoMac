# Borno | বর্ণ

**An offline Bangla keyboard for Apple Silicon Macs.** Type phonetically with Borno, Avro, or Khipro, or use physical key layouts for Jatiya and Probhat. Optional suggestions never replace your spelling unless you choose one.

[Install](#install-borno) · [Uninstall](#uninstall-borno) · [Setup guide](docs/START-HERE.md) · [Layout reference](LAYOUTS.md) · [Suggestions](SUGGESTIONS.md)

## Get Borno

Borno targets **macOS 13 or later on Apple Silicon**. There is no Intel build.

Look for **0.4.1 beta.1 (build 10)** on [GitHub Releases](https://github.com/TahsinArafat/BornoMac/releases). Choose the unsigned **DMG** for the beta installer or the **UNSIGNED-MANUAL.zip** for manual copying. If those files aren’t listed, use a local build. The **Source code** ZIP doesn’t contain runnable apps.

| What you have | How to use it |
| --- | --- |
| A **manual or local ZIP** with the two apps | Open it and follow [manual installation](docs/START-HERE.md#install-borno). Only **Borno.app** goes into Input Methods. |
| An **unsigned beta** `.pkg` or `.dmg` | Use the instructions that come with it. The beta is not notarized. If macOS blocks it, stop rather than bypassing the warning. |
| A **source checkout** | Build both apps using the commands below, then follow [manual installation](docs/START-HERE.md#install-borno). |

**Borno Guide.app** is optional. Open it to try a sample, explore the key maps, practice offline, or read the setup steps without enabling the keyboard. Choosing a layout in the Guide only changes its preview. It does not change the keyboard you use in other apps.

## Install Borno

1. **Manual ZIP or local build:** In Finder, copy only **Borno.app** to `~/Library/Input Methods/`. Keep **Borno Guide.app** outside that folder, for example in `~/Applications/`.
2. **Beta DMG instead:** Open the included `.pkg` and follow its instructions. It does not enable Borno for you. If macOS blocks the unsigned package, do not bypass the warning.
3. For either route, go to **System Settings → Keyboard → Text Input → Edit → + → Bengali**, then add **Borno**. If it does not appear, save your work, sign out and back in, then try again.

See the [step-by-step install guide](docs/START-HERE.md#install-borno), or [back up your current copy first](docs/START-HERE.md#update-or-roll-back) if you’re updating.

## Select a layout and type

Choose **Borno** from the macOS input menu. Reopen it and choose **Typing layout → Borno Phonetic**. In a blank TextEdit document, type `ami bangla likhi.` and press Space. You should see **আমি বাংলা লিখি।**

In the current Guide build, **Layout Guide…** in the Borno input menu or **Borno Preferences…** opens the key map for the selected layout. The historical 0.4.0 RC1 build predates the Guide.

| Layout | Try this |
| --- | --- |
| Borno Phonetic | `ami bangla likhi.` → আমি বাংলা লিখি। |
| Avro Phonetic (iAvro) | `ngO` → ঙ্গো |
| Khipro Classic | `baxla` → বাংলা |
| National (Jatiya, XKB) | Physical `fhQVh` → বাংলা |
| Probhat (XKB) | Physical `baLla` → বাংলা |
| Latin pass-through | macOS handles the text and shortcuts normally. |

In the physical key examples, uppercase means hold Shift. These layouts aren’t interchangeable with similarly named Windows or other desktop keyboards. The [layout reference](LAYOUTS.md) names the exact variants.

**Suggestions:** In Borno Phonetic, type `bhalo` and pause. If the panel is shown, **ভাল** is your typed form. If **ভালো** is offered, select it with the arrow keys, then press **Return**. Space and Return without a selection keep what you typed. In beta.1, `kanna` (**কান্না**) can also offer 😢; it’s never inserted unless you choose it.

## Uninstall Borno

1. Switch to **ABC** or another input source. In **System Settings → Keyboard → Text Input → Edit**, select **Borno** and click **−**.
2. Quit Borno Guide. Move only the installed **Borno.app** and, if you no longer need it, **Borno Guide.app** to Trash. Keep your preferences and any backup.
3. If Borno still appears in the input menu, save your work and sign out and back in.

See the [uninstall guide](docs/START-HERE.md#uninstall-borno), [update and rollback steps](docs/START-HERE.md#update-or-roll-back), or [first-key troubleshooting](docs/START-HERE.md#first-key-delay).

## Build locally

On Apple Silicon, use Xcode Command Line Tools, Rust 1.85+ and Python 3.10+:

```sh
make BUILD="$PWD/build/local" guide
open "$PWD/build/local/Borno Guide.app"
```

The `guide` target builds **both** apps. Building or opening the Guide does not install or select an input source. `make verify` runs the native and Rust tests; `make verify-headless` is the source-only CI check. These tests don’t establish live typing behavior in every editor.

**Packaging:** The current development version is **0.4.1**. From a clean checkout, `make release-preflight` builds a checked local ZIP; `make release-package-beta` also produces a home-only unsigned `.pkg` and a DMG containing it. See the [distribution checklist](docs/DISTRIBUTION.md). Neither command installs, contacts Apple, or publishes anything.

[Architecture](ARCHITECTURE.md) · [Core](CORE.md) · [Older 0.4.0 RC1 notes](RELEASE-0.4.0-rc.1.md)

### Data and code notices

Borno uses Apple’s InputMethodKit and a Rust typing engine. Suggestions use a bundled [CC0 Bengali vocabulary](data/bn/NOTICE.md). There is no global key monitor, cloud suggestion service, or personal typing history. See the [Avro/MPL-1.1](crates/borno-core/data/avro/NOTICE.md), [Khipro/MIT](crates/borno-core/data/khipro/NOTICE.md), and [XKB](crates/borno-core/data/fixed/PROVENANCE.md) notices.

The Guide and suggestion panel use [Bornomala](data/fonts/bornomala/NOTICE.md) Regular and Bold for Bengali text. Designed by Jayed Ahsan Saad and published by Codepotro under SIL OFL 1.0, the fonts are used inside Borno only. The keyboard doesn’t change your editor’s font.
