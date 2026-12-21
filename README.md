# Borno · বর্ণ

**Bangla typing on Apple Silicon Macs.** Write with Borno, Avro, or Khipro phonetics, or use the National and Probhat key maps. Borno works offline and keeps your spelling unless you choose a suggestion.

[**Download for macOS (DMG)**](https://github.com/TahsinArafat/BornoMac/releases/download/v0.4.2-beta.3/Borno-0.4.2-beta.3-build15-macos-arm64-UNSIGNED.dmg) · [Manual ZIP](https://github.com/TahsinArafat/BornoMac/releases/download/v0.4.2-beta.3/Borno-0.4.2-beta.3-build15-macos-arm64-UNSIGNED-MANUAL.zip) · [Release notes](https://github.com/TahsinArafat/BornoMac/releases/tag/v0.4.2-beta.3) · [All releases](https://github.com/TahsinArafat/BornoMac/releases)

**0.4.2 beta 3 (build 15)** · **macOS 13 or later** · **Apple Silicon only**

[Install](#install-borno) · [Practice in the Guide](#try-it-in-60-seconds) · [Typing layouts](#select-a-layout-and-type) · [Uninstall](#uninstall-borno)

> **Unsigned beta:** The installer is not Developer ID-signed or notarized. If macOS blocks it, stop rather than bypassing the security warning.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/borno-guide-phonetic-dark.png">
  <img src="docs/media/borno-guide-phonetic-light.png" alt="Borno Guide in the Borno Phonetic layout. The practice field shows ami bangla and the preview reads আমি বাংলা. Example tiles show Roman keys and Bangla output." width="860">
</picture>

*Borno Guide running with sample text. You can practice here before enabling the keyboard.*

## Install Borno

1. **Choose one download.** Open the DMG and follow its package instructions, or open the manual ZIP and copy only **Borno.app** to `~/Library/Input Methods/`. The package puts the optional **Borno Guide.app** in `~/Applications/`; keep the Guide out of Input Methods if copying it yourself.
2. **Enable the input source.** Go to **System Settings → Keyboard → Text Input → Edit → + → Bengali**, then add **Borno**. If it is not listed, save your work, sign out and back in, and try again.
3. **Select Borno** in the macOS input menu. Open a blank document and try `ami bangla` in **Borno Phonetic**. Press Space to commit **আমি বাংলা**.

[Full installation guide](docs/START-HERE.md#install-borno) · [Verify downloads](https://github.com/TahsinArafat/BornoMac/releases/download/v0.4.2-beta.3/SHA256SUMS) · [Update or roll back](docs/START-HERE.md#update-or-roll-back)

GitHub’s **Source code** ZIP does not contain runnable apps. Intel Macs are not supported by this build.

## Try it in 60 seconds

In Finder, press **Shift–Command–G**, enter `~/Applications`, and open **Borno Guide.app**. If you used the manual ZIP and saved the Guide elsewhere, open it there. [Find Borno Guide](docs/START-HERE.md#find-borno-guide). You can also select Borno in the macOS input menu, reopen the same menu and choose **Layout Guide…**.

Choose **Try a sample**, or choose **Layouts** to see a different key map. For phonetics, click an example, or switch to **ABC** before typing Roman keys in the practice field. Nothing you do in the Guide switches the keyboard in another app. [More on practicing](docs/START-HERE.md#practice-without-changing-the-keyboard) · [Build the Guide from source](#build-locally)

### Practice National and Probhat

Click in the Guide’s practice field and type with the physical keyboard, or click the on-screen keycaps. Hold **Shift** or **Right Option** while typing; the modifier tabs change the on-screen keys. Try `f h Shift–Q Shift–V h` in National or `b a Shift–L l a` in Probhat to type **বাংলা**.

Choose **National (Jatiya, vowel shortcuts)** to try the optional shortcuts: press and release **g**, then press **h**, **d**, or **Shift+d** for **আ**, **ই**, or **ঈ**. [See all nine shortcuts](docs/NATIONAL-VOWELS.md).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/borno-national-vowels-dark.png">
  <img src="docs/media/borno-national-vowels-light.png" alt="Borno Guide showing the National vowel-shortcut layout. The practice field contains আ ই ঈ, and the practice instructions list keys for each of those vowels." width="744">
</picture>

*The optional vowel shortcuts, introduced in 0.4.2 Beta 2 and available here.*

## Select a layout and type

Select **Borno** in the menu bar, reopen the input menu, then choose **Typing layout**. You can also use the layout picker in **Borno Preferences…**.

| Layout | Try it |
| --- | --- |
| **Borno Phonetic** | `ami bangla likhi.` → আমি বাংলা লিখি। |
| **Avro Phonetic** | `ngO` → ঙ্গো |
| **Khipro Classic** | `baxla` → বাংলা |
| **National (Jatiya, XKB)** | Physical `fhQVh` → বাংলা |
| **National (Jatiya, vowel shortcuts)** | Press **g**, then **h** → আ |
| **Probhat (XKB)** | Physical `baLla` → বাংলা |
| **UniJoy** | Physical `fhQVh` → বাংলা |
| **Latin pass-through** | Plain typing and shortcuts are handled by macOS. |

In the physical-key examples, an uppercase key means hold **Shift**. National and Probhat are specific XKB variants, not every layout sold or published under those names. See the [layout reference](LAYOUTS.md) for their exact mappings.

The [National vowel shortcut mode](docs/NATIONAL-VOWELS.md) is separate and opt-in. Your saved National (XKB) selection stays as it is.

## Suggestions are your choice

In **Borno Phonetic**, type `matrrivasha`: the first **Preview** row stays **মাতৃভাশা** while **মাতৃভাষা** appears below it. **Space** keeps what you typed. To insert an alternative, click it or select it with the arrows and press **Return**.

**New in Beta 3:** As you edit the same word, the Preview updates immediately and the panel keeps the previous rows briefly instead of blanking. While new matches load, those rows can’t be selected. [Try the smoother suggestion list](docs/SUGGESTION-REFRESH.md).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/borno-suggestion-refresh-dark.png">
  <img src="docs/media/borno-suggestion-refresh-light.png" alt="Borno suggestions while updating. The Preview row shows ভালবাস and old rows stay in place beneath it. The footer reads Updating suggestions." width="306">
</picture>

Want Borno to remember the word you chose? In **Borno Preferences…**, turn on **Remember my word choices on this Mac**. Next time you type the exact spelling in that layout, a still-available match is highlighted as **Remembered**. **Return** accepts it; **Space** still keeps the preview. **Forget choices** clears the saved choices. Memory is off by default and never learns emoji.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/borno-choice-memory-dark.png">
  <img src="docs/media/borno-choice-memory-light.png" alt="The first row shows মাতৃভাশা with a Preview badge. The next row highlights মাতৃভাষা with a Remembered badge." width="310">
</picture>

Try `kanna` for an optional crying emoji. Word and emoji suggestions run offline. You can turn emoji off by themselves or hide the entire panel in **Borno Preferences…**. Suggestions require an active phonetic composition, so they don’t appear in National, Probhat, or Latin pass-through. [More about suggestions](SUGGESTIONS.md)

## Uninstall Borno

Switch to **ABC** or another keyboard first. Remove **Borno** from **System Settings → Keyboard → Text Input → Edit** with **−**. Quit the Guide, then move your installed **Borno.app** and, if you don’t want it, **Borno Guide.app** to Trash. You don’t need to delete your preferences. [Full uninstall steps](docs/START-HERE.md#uninstall-borno)

## Beta limitations

- macOS can require a fresh login to discover a new input method. Some apps may still show a delay or missed first key right after you switch to Borno. [How to check first-key behavior](docs/START-HERE.md#first-key-delay)
- Bornomala is used **inside the Guide and the suggestion panel**. Borno does not install a system font or change the font in your editor.
- No suggestion is guaranteed for every spelling or field. Borno never silently autocorrects. [How suggestions work](SUGGESTIONS.md).

## Build locally

On Apple Silicon, install Xcode Command Line Tools, Rust 1.85 or later, and Python 3.10 or later:

```sh
make BUILD="$PWD/build/local" guide
open "$PWD/build/local/Borno Guide.app"
```

The `guide` target builds both apps but does not install them. `make verify` runs the Rust, native, and packaging-input checks; `make verify-headless` is the source CI check. See the [architecture](ARCHITECTURE.md), [engine notes](CORE.md), and [distribution checklist](docs/DISTRIBUTION.md).

### Credits and data

Borno uses Apple’s InputMethodKit with a Rust engine and a bundled [CC0 Bengali vocabulary](data/bn/NOTICE.md). It does not use a global key monitor, save a typing log, or send your typing to a cloud suggestion service. Only explicitly accepted dictionary choices can be remembered, locally, after you opt in.

[Bornomala](data/fonts/bornomala/NOTICE.md) Regular and Bold were designed by Jayed Ahsan Saad and published by Codepotro under SIL OFL 1.0. See the [Avro](crates/borno-core/data/avro/NOTICE.md), [Khipro](crates/borno-core/data/khipro/NOTICE.md), and [XKB](crates/borno-core/data/fixed/PROVENANCE.md) notices for their source and licensing details.

## License

Borno’s first-party source code is licensed under the [GNU General Public
License, version 3 only](LICENSE) (`GPL-3.0-only`). This grant does not
relicense material from other authors.

The [Khipro rules](crates/borno-core/data/khipro/NOTICE.md) and
[XKB mappings](crates/borno-core/data/fixed/PROVENANCE.md) retain their
original notices. The [Bengali word list](data/bn/NOTICE.md) is CC0 1.0; the
[Bornomala fonts](data/fonts/bornomala/NOTICE.md) are SIL OFL 1.0.

The [classic Avro rule data](crates/borno-core/data/avro/NOTICE.md) are
derived from original Avro author Mehdi Hasan Khan's MIT-licensed
`libavrophonetic` project and retain its full MIT notice. Avro Phonetic is
still selectable; the previous iAvro rules are not bundled in 0.4.2.
