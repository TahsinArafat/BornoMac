# Borno layout reference

**Change your typing layout:** select Borno in the macOS input menu, reopen the menu, and choose **Typing layout**. You can also choose the layout in **Borno Preferences…**.

**See the keys first:** in the guide build, open **Layout Guide…** in the input menu, use its button in Preferences, or launch **Borno Guide.app**. See [how to build it](README.md#try-it-in-60-seconds). Browsing and practice do not change your selected macOS input source. The 0.4.0 RC1 has the chooser and preferences but predates the visual guide.

## Which type of layout should I use?

- **Phonetic** (Borno, Avro and Khipro): spell a Bangla word with Latin keys. The next letter can change what appears before it. Treat standalone examples as starting points, not as a key-by-key promise in every context. For example, Borno displays **ক** for `k` and **খ** for `kh`. Select a suggested word deliberately if you want to change the typed spelling.
- **Positional** (National and Probhat): type the mapped character at a physical ANSI key. In the guide, use **Base**, **Shift**, **Right Option**, and **Shift + Right Option** to explore the exact four levels. A dotted circle is only a visual anchor for a combining sign; it is not inserted. An unmapped key is left to macOS.
- **Latin** sends ordinary input and shortcuts to macOS without transliterating.

## Exact variants

The branding identifies the app, not upstream authors' endorsement of this port.

| Layout | Exact source and behavior | Important limits |
| --- | --- | --- |
| **Borno Phonetic** | Original Rust implementation tested against published [Borno Phonetic](https://borno.codepotro.com/docs/guide/layout-borno.html) and the pinned BornoTSF desktop behavior. [Core examples and exceptions](CORE.md). | No claim of complete Borno desktop parity; desktop ancillary Unicode tools and dictionary are not copied. |
| **Avro Phonetic** | Original Rust matcher using [classic MIT rules published by the original Avro author](crates/borno-core/data/avro/NOTICE.md). Borno 0.4.2 matched the earlier Mac profile across 644,428 test comparisons, including numeric and contextual cases. Case matters (e.g. `ngO`), and this is not a Windows dictionary port. | No Windows Avro spell correction, user dictionary, fixed Avro layouts, or legacy ANSI keyboard format. The Avro mode searches written Bengali prefixes rather than treating Avro keystrokes as Borno. |
| **Khipro Classic** | Original Rust executor over [the pinned desktop Classic m17n MIT rule file](crates/borno-core/data/khipro/NOTICE.md). `baxla` → **বাংলা**. | Not Khipro Dark. Honors the MIT file's complete predicates and backslash blinder; BornoTSF's wrapper differs in those cases (e.g. `png/`, `nng/`). Native AppKit controls stay native; normal whitespace finishes a word. |
| **National (Jatiya, XKB)** | [XKeyboardConfig 2.48, Debian 2.48-2](crates/borno-core/data/fixed/PROVENANCE.md), `bd(basic)` fixed ANSI positions. Physical `fhQVh` → **বাংলা**, `jgk` → **ক্ত**. | Not BSTI BDS 1738:2018 certification, Codepotro National Regular/Traditional, or a smart vowel/reph engine. |
| **National (Jatiya, vowel shortcuts)** | Optional National/XKB positional profile plus nine short sequences from the BCC 2006 user guide: key g followed by a documented vowel-sign key. The existing XKB mode and saved selections are unchanged. | [Practice and exact sequence table](docs/NATIONAL-VOWELS.md). This is not a BDS 1738:2018 claim. |
| **Probhat (XKB)** | Pinned XKB `in(ben_probhat)` via `bd(probhat)`. Physical `baLla` → **বাংলা**, `k/f` → **ক্ত**. | Just the pinned positional layout, not a Codepotro variant. Current pin has ₹ on Right Option + R rather than Right Option + 4. |
| **Latin · macOS pass-through** | Existing macOS text and shortcuts remain with the host. | Not an alternate custom Latin layout. |

**Fixed layouts:** Shift selects a second level, Right Option and Shift+Right Option select provided extended levels. Left Option, ambiguous Option flags, undefined extended keys, unsupported ISO/JIS extra keys, Cmd, Control, navigation, Space, and Return remain with macOS. Backspace stays with macOS unless the shortcut mode has a pending g; then Backspace or Escape cancels just that mark. Enter Unicode logical order: the consonants with a virama between them, vowels in logical position. Direct positional typing uses no unfinished mark; the optional vowel shortcut mode temporarily marks only a pending **g**. Neither mode uses the suggestion panel or reads surrounding text. Hosts that do not report the right-side modifier keep their normal Option behavior.

**Developer CLI:** `cargo run --locked --offline -p borno-core -- --layout avro ngO`. Use `borno|avro|khipro|national|national-vowels|probhat|latin`. Fixed-layout CLI accepts US-ANSI labels incl. Shift (uppercase and shifted punctuation); Right Option is exercisable through the native bridge/C tests, not the CLI.

This app keeps one InputMethodKit source ID and does not need system shortcut overrides. Normal layout preferences reuse that ID and can be changed without adding multiple macOS sources.
