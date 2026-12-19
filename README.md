# Borno

**Borno 0.4.0 release candidate, Apple Silicon.** An offline Bangla keyboard for macOS. Swift uses Apple's InputMethodKit; the Rust engine handles layout rules and offline suggestions. It does not capture global keys, read your documents, learn from typing, or send anything over the network.

**Local candidate:** `build/releases/0.4.0-rc.1/Borno.app`, also `build/latest/Borno.app`.
**ZIP:** `build/releases/0.4.0-rc.1/Borno-0.4.0-rc.1-arm64.zip`.
**Rollback:** `build/releases/0.3.2/Borno.app` (or your saved installed copy).
Building or unpacking does not install, enable or select an input source.

## Install or try an update yourself

1. Use the local signed app above. From Finder, use **Go → Go to Folder** and enter `~/Library/Input Methods/`. If adding Borno for the first time, create that folder if necessary. Do not install two copies in both user and system Input Methods folders.
2. For an update, first choose **ABC** or another known input source. Move the previous **Borno.app** to your own backup folder outside **Input Methods**; do not lose your working copy. Copy the new **Borno.app** into `~/Library/Input Methods/`. Confirm in Finder **Get Info** that it shows **0.4.0**.
3. To enable, open **System Settings → Keyboard → Text Input → Edit**, add **Borno** under Bengali, and choose it in the macOS input menu. If the keyboard doesn't appear or the old process still runs, save your work, sign out and back in, then retry. [Apple DTS documents the new-input-source discovery limitation](https://developer.apple.com/forums/thread/775526). These steps are manual; the build never writes Input Sources preferences.
4. To roll back, choose **ABC**, move only the candidate copy out, and copy your backed-up **Borno.app** (or the 0.3.2 archive) back to the same place. Again sign out and back in if macOS retains the previous process. To remove Borno instead, switch away, remove Borno in Keyboard Settings, and remove only the copy you installed.

This is an arm64, **locally ad-hoc-signed test build**, not a Developer ID/notarized public download. Do not bypass Gatekeeper, strip quarantine, or grant extra system permissions to run it. If macOS blocks an externally transferred copy, build from this checkout on the Mac instead. The deployment target is macOS 13.0; suitability with every supported release is not yet established.

## Type a quick example

From the macOS input menu, select **Borno**, then **Typing layout** or **Borno Preferences…**. The checked layout and **Show offline suggestions in composing layouts** are saved only in Borno. Switching layouts preserves the current word's literal spelling on its owning client before the next typed key. It does not move composing text between fields.

| Layout | Type these synthetic keys | Expected |
| --- | --- | --- |
| Borno Phonetic | `ami bangla likhi.` then Space | আমি বাংলা লিখি। then one space |
| Avro Phonetic (iAvro) | `ngO` then Return | ঙ্গো |
| Khipro Classic | `baxla` then Return | বাংলা |
| National (Jatiya, XKB) | physical `fhQVh` | বাংলা |
| Probhat (XKB) | physical `baLla` | বাংলা |
| Latin · macOS pass-through | `abc` | the host's normal Latin text |

Uppercase in the positional examples means hold **Shift** for that key. National Right Option + **4** gives **৳**; Probhat Right Option + **R** gives **₹**, when macOS supplies that key's right-side modifier. Read [layouts and sources](LAYOUTS.md) for exact variants and known differences.

In a blank TextEdit document, choose Borno Phonetic and pause after `bhalo`. The typed **ভাল** stays first. Press **Down** to highlight **ভালো**, then **Return** to apply it. Without a deliberate selection, **Return** and **Space** keep what you typed. **Escape** dismisses a selected candidate before a second Escape cancels preedit; **Tab** and shortcuts are not candidate acceptance keys. If there is only reliable caret geometry but no independently owned mark, the panel is literal-only. If both are unavailable, text still works but no panel is shown. [How suggestions work](SUGGESTIONS.md).

### Manual candidate checklist

In TextEdit, try two new blank documents or fields, not personal text. Type `ami` immediately after selecting Borno, try two words with Space, Backspace before committing, press Escape, and switch fields mid-word. Repeat on the bundled [blank typing fixture](tests/browser/blank-typing.html) in Safari/Chrome and a fresh untitled file in VS Code. Check the checkmark, preferences after reopening, and one explicit alternate commit. This tests actual OS source activation; the build’s controller fixture does not.

For an issue, the Input menu → **Test diagnostics** can record a short, optional trace while you type synthetic words. Start **45-Second Test Diagnostics**, reproduce, then **Stop and View Test Diagnostics…**, and clear it when done. It is off by default and stays in memory for at most three minutes. It records only fixed lifecycle/disposition labels with 100 ms timing buckets (cap 256 rows); no text, keys, documents, titles, apps, ranges, logs, or clipboard. It stops before secure-input events. It cannot see keys routed elsewhere by macOS before Borno receives a callback.

## Developer build

On an Apple Silicon Mac with Xcode Command Line Tools, Rust 1.85 or later, and Python 3.10 or later:
```sh
make BUILD="$PWD/build/borno-0.4.0" verify
```
This verifies rustfmt/clippy, the Rust workspace, C bridge, test generators, source/resources and arm64 bundle signature. Synthetic AppKit IMK peers exercise switching, layout insertions, opt-in diagnostics, safe candidate selection, and settings; the real IMK listener starts under a separate smoke identity. Offline light and dark previews do not verify VoiceOver or real routing on an installed 0.4.0 input source. No installer or public signing certificates are used. To assemble a new local archive after verification, run the same command with target `package-local`; an existing release directory is never overwritten. `make bench-bridge` is a synthetic Rust/Swift ABI warm benchmark, not production typing latency.

GitHub Actions runs the headless checks on an Apple Silicon macOS runner for main and pull requests: `make verify-headless` validates the immutable data, Rust workspace, native C ABI, and the Swift executable source. It does not run an input method, require credentials, upload binaries, or publish a release. Retain the full local `make verify` for AppKit window/candidate QA and signed bundle checks.

### Included notices and matching source

See `Borno.app/Contents/Resources/Notices/` for the Khipro MIT and XKB terms and the Avro MPL-1.1 notices. The exact unmodified Avro input data, generated table, generator and relevant Rust matcher are at `Notices/Avro/corresponding-source/` within the app; no Windows or iAvro installer or dictionary is bundled. `Contents/Resources/Lexicon/` contains only the CC0 dictionary pack, its provenance notice and checksum manifest. For release notes see [RELEASE-0.4.0-rc.1.md](RELEASE-0.4.0-rc.1.md); for the original design see [ARCHITECTURE.md](ARCHITECTURE.md).
