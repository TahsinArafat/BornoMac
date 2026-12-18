# Borno

**Native development build for Apple Silicon (0.3.1).** Borno is an offline Bengali keyboard for Apple Silicon. Swift handles macOS text input through InputMethodKit; an original Rust reducer handles phonetics. Word suggestions use a small offline sample vocabulary. No network, clipboard access, global key monitor, dependency download, or separate daemon is required.

Borno's macOS controller uses the same phonetic profile as the standalone Rust CLI.
See [CORE.md](CORE.md) for more examples and known layout differences.
See [offline suggestions](SUGGESTIONS.md) for the candidate behavior,
provenance, developer CLI, and measured engine performance.

## Build and verify

**Latest verified build:** `build/releases/0.3.1/Borno.app` (also `build/latest/Borno.app`).
**Rollback build:** `build/releases/0.3.0/Borno.app` (Git tag `v0.3.0`).
The installed source is not updated by building.

On an Apple Silicon Mac with Xcode Command Line Tools and stable Rust (1.85 or newer):

```sh
make BUILD="$PWD/build/borno-0.3.1" verify
```

The Rust arm64 target is `aarch64-apple-darwin` (native toolchain default). The build reports the architecture, links against Apple frameworks, ad-hoc signs the development app and verifies the signature. It installs nothing. The command places the compiled app under the selected build directory. The current minimum deployment target is 13.0, not a compatibility claim for that untested macOS version. Intermediate outputs stay in `build/`.

| Command | Purpose |
| --- | --- |
| `make app` | Rebuild and locally sign the arm64 app. |
| `make core-test` | Run deterministic Rust transliteration, editing and isolation tests. |
| `make ffi-test` | Compile the real C header and exercise the linked Rust static library. |
| `make controller-test` | Drive the production controller with synthetic keys and independent IMK clients backed by actual AppKit text views; no user document or keyboard settings are touched. |
| `make smoke` | Start the compiled app's real IMK server in an isolated test bundle, check it starts and exit. This does not enable or select an input source. |
| `make bench-bridge` | Measure a synthetic warmed key path through Rust and the Swift ABI wrapper. This excludes host IPC and rendering and is not an interactive typing benchmark. |

## Type in Borno

| Synthetic keys | Expected result |
| --- | --- |
| `ami bangla likhi.` then Space | আমি বাংলা লিখি। followed by one space. |
| `borrNo 12.34` then Return | বর্ণ ১২.৩৪ without adding a Return/newline during composition. |
| `k`, then `h`, then Backspace | ক → খ → ক. Editing changes raw phonetic keys before commit. |
| `Borno\\ ebong bangla` then Return | Borno এবং বাংলা. Two trailing backslashes preserve the current Latin run. Switch to ABC for continuous English. |
| Escape | Removes a verified current preedit; no host text is deleted on an unknown selection. |
| Switch fields or apps | Old and new fields do not share a Rust draft. A host-finalized word is not replayed. |

The keyboard has contextual vowels, common conjuncts, reph, explicit hasanta
and joiners, and Bengali digits and punctuation. It is not a claim of full
Borno/Avro parity. Nonempty selections
at the start of a composition are left to the host. The keyboard bypasses
composition when macOS reports Secure Event Input; that public signal can
apply beyond the current field.

## Try the word suggestions

In a blank TextEdit document, type `bhalo` and pause. **ভাল** is what you
typed; **ভালো** should appear as the first alternate. Press **Down**, then
**Return** to apply the highlighted alternate. Ordinary **Return** and
**Space** still commit the typed spelling. **Escape** first closes an active
candidate selection without changing the draft; press it again to cancel
the draft. Tab, Left/Right and shortcuts are not repurposed. A word with
no alternate still gets a **Phonetic preview** row. Try `xyzz` as a synthetic
no-match example. If a host supplies a verified caret but no mark range,
Borno shows the typed row only. When it gives Borno neither a trustworthy
mark nor caret, no panel is shown.

The app and input-source artwork use Bengali **ব** (U+09AC), the letter
mapped by `b` in the [official Borno layout](https://borno.codepotro.com/docs/guide/layout-borno.html).
The icon is newly composed from that letter, not a copy of Codepotro artwork.

## Install in a test account

1. If testing an update, switch to another input source first. Copy the chosen
   signed `Borno.app` build to `~/Library/Input Methods/`. Building,
   signing, or launching the bundle on its own does not enable it.
2. In **System Settings → Keyboard → Text Input → Edit**, add **Borno**
   under Bengali and choose it from the input menu. If it is not listed after
   copying, or you still see the previous build after swapping it, save your
   work, sign out of macOS and back in, then retry.
   [Apple DTS confirms this discovery limitation for new input sources](https://developer.apple.com/forums/thread/775526).
3. In a new blank TextEdit document type the synthetic examples above. Test
   two separate documents or fields, then select ABC and confirm typing
   returns to Latin. For Safari or Chrome, open the local
   [blank typing fixture](tests/browser/blank-typing.html), and try the two
   fields and the editable region. In VS Code, use a fresh untitled tab.
   Type only synthetic text: `ami bangla likhi.`, two consecutive words,
   Backspace, Escape, Return, and then change focus mid-word. Do not type
   private content in a test. These app-level checks are not run by make.

The keyboard has a fresh source/bundle ID, `org.borno.inputmethod.Borno`.
It will appear separately from the earlier prototype if both are installed.
Nothing automatically migrates or removes the earlier source. To remove
this test build, select another input source, remove **Borno** from the
list, and remove only the **Borno.app** copy you installed.

For a source-switch check, use a blank document: type `ami` in Borno,
switch to ABC and back, then immediately type `ba`. Borno 0.3.1 fixes a
reproduced case where the same field still reported the just-committed
mark after reactivation. The first letters Borno actually receives should
stay Bengali. It cannot change keys macOS routed to ABC before the switch
reached Borno, and does not use a global event monitor or request access.

The automated suite reproduces the older one-character fallback, delayed
AppKit marks during typing and after Space or Escape, and first keys after
same-client reactivation. The controller checks bounded
histories of exact UTF-16 widths at the same client and anchor. It allows a
just-retired mark report only with a matching next caret, and refuses
unrelated ranges or selections. The fixture uses actual AppKit text views
and synthetic IMK clients, not your keystrokes. The isolated server smoke
does not register a system input source. The native fixture verifies both
candidate commit paths and offscreen light and dark renders. A real
installation, the input-menu icon at runtime, VoiceOver, and cross-process
TextEdit/browser/VS Code checks for 0.3.1 are still outstanding. The local bundle is
ad-hoc signed and is not a notarized release.

See [the architecture](ARCHITECTURE.md) for later milestones, privacy, benchmarks, and reference provenance. This milestone uses independently written code and shared spelling examples as behavior checks. None of the reference projects' code, rules tables, binaries, images or dictionaries is bundled.
