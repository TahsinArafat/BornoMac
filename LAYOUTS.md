# Borno 0.4.0 layout guide

Use **Borno → Typing layout** in the macOS input menu. The branding identifies the app, not upstream authors' endorsement of this port.

| Layout | Exact source and behavior | Important limits |
| --- | --- | --- |
| **Borno Phonetic** | Original Rust implementation tested against published [Borno Phonetic](https://borno.codepotro.com/docs/guide/layout-borno.html) and the pinned BornoTSF desktop behavior. [Core examples and exceptions](CORE.md). | No claim of complete Borno desktop parity; desktop ancillary Unicode tools and dictionary are not copied. |
| **Avro Phonetic (iAvro)** | Original Rust matcher using [pinned iAvro data, MPL-1.1](crates/borno-core/data/avro/NOTICE.md). Verified with two independently generated sets against that iAvro parser. Case matters (e.g. `ngO`), and this is not a Windows dictionary port. | No Windows Avro spell correction, user dictionary, fixed Avro layouts, or legacy ANSI keyboard format. The Avro mode searches written Bengali prefixes rather than treating Avro keystrokes as Borno. |
| **Khipro Classic** | Original Rust executor over [the pinned desktop Classic m17n MIT rule file](crates/borno-core/data/khipro/NOTICE.md). `baxla` → **বাংলা**. | Not Khipro Dark. Honors the MIT file's complete predicates and backslash blinder; BornoTSF's wrapper differs in those cases (e.g. `png/`, `nng/`). Native AppKit controls stay native; normal whitespace finishes a word. |
| **National (Jatiya, XKB)** | [XKeyboardConfig 2.48, Debian 2.48-2](crates/borno-core/data/fixed/PROVENANCE.md), `bd(basic)` fixed ANSI positions. Physical `fhQVh` → **বাংলা**, `jgk` → **ক্ত**. | Not BSTI BDS 1738:2018 certification, Codepotro National Regular/Traditional, or a smart vowel/reph engine. |
| **Probhat (XKB)** | Pinned XKB `in(ben_probhat)` via `bd(probhat)`. Physical `baLla` → **বাংলা**, `k/f` → **ক্ত**. | Just the pinned positional layout, not a Codepotro variant. Current pin has ₹ on Right Option + R rather than Right Option + 4. |
| **Latin · macOS pass-through** | Existing macOS text and shortcuts remain with the host. | Not an alternate custom Latin layout. |

**Fixed layouts:** Shift selects a second level, Right Option and Shift+Right Option select provided extended levels. Left Option, ambiguous Option flags, undefined extended keys, unsupported ISO/JIS extra keys, Cmd, Control, navigation, Space, Backspace, and Return remain with macOS. Enter Unicode logical order: the consonants with a virama between them, vowels in logical position. No preedit or suggestion panel is used for direct positional typing; Borno never reads text back from a host to simulate one. Hosts that do not report the right-side modifier keep their normal Option behavior.

**Developer CLI:** `cargo run --locked --offline -p borno-core -- --layout avro ngO`. Use `borno|avro|khipro|national|probhat|latin`. Fixed-layout CLI accepts US-ANSI labels incl. Shift (uppercase and shifted punctuation); Right Option is exercisable through the native bridge/C tests, not the CLI.

This app keeps one InputMethodKit source ID and does not need system shortcut overrides. Normal layout preferences reuse that ID and can be changed without adding multiple macOS sources.
