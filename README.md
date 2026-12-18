# Borno

**Native development build for Apple Silicon (0.2.1).** Borno is an offline Bengali keyboard for Apple Silicon. Swift handles macOS text input through InputMethodKit; an original Rust reducer handles phonetics. No dictionary, external code, network, clipboard access, global key monitor, dependency download or background daemon is required.

Borno's macOS controller uses the same phonetic profile as the standalone Rust CLI.
See [CORE.md](CORE.md) for more examples and known layout differences.

## Build and verify

On an Apple Silicon Mac with Xcode Command Line Tools and stable Rust (1.85 or newer), from this folder:

```sh
make verify
```

The Rust arm64 target is `aarch64-apple-darwin` (native toolchain default). The build reports the architecture, links against Apple frameworks, ad-hoc signs the development app and verifies the signature. It installs nothing. The app is built at **`build/Borno.app`**. The current minimum deployment target is 13.0, not a compatibility claim for that untested macOS version. Intermediate outputs stay in `build/`.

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
Borno/Avro parity and has no dictionary or suggestions. Nonempty selections
at the start of a composition are left to the host. The keyboard bypasses
composition when macOS reports Secure Event Input; that public signal can
apply beyond the current field.

## Install in a test account

1. Copy **`build/Borno.app`** to `~/Library/Input Methods/`. Building,
   signing, or launching the bundle on its own does not enable it.
2. In **System Settings → Keyboard → Text Input → Edit**, add **Borno**
   under Bengali and choose it from the input menu. If it is not listed after
   copying, save your work, sign out of macOS and back in, then retry.
   [Apple DTS confirms this discovery limitation for new input sources](https://developer.apple.com/forums/thread/775526).
3. In a new blank TextEdit document type the synthetic examples above. Test
   two separate documents or fields, then select ABC and confirm typing
   returns to Latin. Repeat in Safari or Chrome before relying on it daily.

The keyboard has a fresh source/bundle ID, `org.borno.inputmethod.Borno`.
It will appear separately from the earlier prototype if both are installed.
Nothing automatically migrates or removes the earlier source. To remove
this test build, select another input source, remove **Borno** from the
list, and remove only the **Borno.app** copy you installed.

The automated suite reproduces the older one-character fallback and the
0.2.0 burst failure when a host reported the right mark two edits behind.
The controller now checks a bounded history of exact widths at the same
client and anchor, accounts for canonically decomposed Bengali and delayed
carets, and still refuses unrelated text ranges. The test uses synthetic
IMK clients backed by actual AppKit text views; it is not a measurement of
your physical keystrokes or a freshly installed system source. The app server smoke test does not register, select, or send
cross-process keystrokes to a system input source. Cross-process TextEdit
and browser checks require the manual steps above. The local bundle is
ad-hoc signed and is not a notarized release.

See [the architecture](ARCHITECTURE.md) for later milestones, privacy, benchmarks, and reference provenance. This milestone uses independently written code and shared spelling examples as behavior checks. None of the reference projects' code, rules tables, binaries, images or dictionaries is bundled.
