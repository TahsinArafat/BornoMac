# Standalone Borno phonetic core

The standalone CLI is a convenient way to test rules without enabling the
keyboard. The new macOS bundle selects the same Borno profile. Building it
does not change or replace any installed input source.

## Try it

From the project directory with stable Rust 1.85 or newer:

```sh
cargo run --locked --offline -q -p borno-core -- 'ami bangla likhi.'
# আমি বাংলা লিখি।
cargo run --locked --offline -q -p borno-core -- 'borrNo 12.34'
# বর্ণ ১২.৩৪
cargo run --locked --offline -q -p borno-core -- 'Borno\\ ebong bangla'
# Borno এবং বাংলা
printf '%s\n' 'ami.' '12' | cargo run --locked --offline -q -p borno-core
# আমি।
# ১২
cargo run --locked --offline -q -p borno-core -- --literal 'Borno 12.34'
# Borno 12.34
```

The default CLI profile converts Borno keystrokes, including Bengali digits,
danda and phonetic punctuation. `--host-keys` retains the earlier adapter's
ASCII punctuation, digits, and unmapped keys. Standard input is UTF-8; its
line breaks and unsupported characters are preserved. Entire-line Latin
input is an explicit mode, not a guess about the language of a string.

## How the core works

- `transliterate` converts complete text. It uses the same rule writer as
  `Session::new(Profile::Borno)`, which turns a single typed key into one
  bounded mark, clear operation, commit, or pass-through. The Rust-only
  `set_script(Script::Latin)` explicitly finishes the active composition
  once and leaves subsequent text input to the caller. No edit state is shared
  between clients.
- The scanner folds only non-semantic case. It handles vowel signs vs.
  independent vowels, inherent `o` versus explicit `O`, aspiration, explicit
  Unicode output, common consonant joins, ra-/ya-/ba-phala, and
  explicit reph (`rr` before a consonant). It does not normalize the input
  or unrelated Unicode. Example: `korrmo` gives কর্ম; `kormo` is not
  dictionary-corrected.
- A trailing pair of backslashes makes the current run literal. A single
  backslash is visible, and Backspace removes one raw key and reinterprets
  the remaining run. Whitespace or another non-phonetic key delimits the run.
  For an entire English phrase, use Latin mode instead.
- Explicit hasanta inputs `,,`, `,.` and `,..` preserve U+09CD and,
  where requested, U+200C or U+200D. Vowels after nuktas stay attached.
  The rich profile also handles visarga, khanda-ta, chandrabindu, decimals,
  danda and three-dot ellipses.
- The per-session raw buffer caps at 256 ASCII keys. A long run commits a
  bounded chunk and processes the new key once. Bulk conversion has no
  word-size cap and does not simulate this interactive rollover.
- The C ABI retains both version-1 structs. The original session constructor
  selects `Profile::HostKeys`; the additive constructor lets Swift select
  `Profile::Borno` and observe hidden pending keys without inspecting them.
  The keyboard supports the literal-run escape; use your ABC source for
  continuous Latin input. Nothing captures, logs or transfers keystrokes.

## Evidence and differences

Primary behavior guide: [Codepotro's Borno keymap](https://borno.codepotro.com/docs/guide/layout-borno.html).
Compared locally with the unchanged Kiebord snapshot `68819cf` and BornoTSF
`2a4c96f` (Windows dictionary/autocorrect disabled in the probe). Temporary
executables invoked the original reference parsers read-only. None of their
code, mapping tables, test suites, dictionaries, or binaries is bundled.

All 269 independently authored cases are checked as exact UTF-8 strings in
both batch and incremental modes. On the original 149 cases, Kiebord
matched **140/149** and BornoTSF matched **138/149**. Those cases remain in
the suite.

BornoTSF is the first desktop behavior comparator, not a runtime dependency.
In the separate [targeted stress probes](crates/borno-core/tests/fixtures/desktop-probes.txt),
exact output agreement with BornoTSF rose from **89/126** (0.2.0)
to **119/126** (0.2.1) and **125/126** (0.2.2). The one retained difference
in that set is `book`: the documented `oo` gives বুক here; both reference
snapshots output বওক. On the separate
[69 ambiguity and Bengali probes](crates/borno-core/tests/fixtures/desktop-boundary-probes.txt),
BornoTSF agreement rose from **52/69** to **68/69**. The exception,
`ThaNDA`, keeps the Android-style chandrabindu (ঠাণ্ডঁ, not ঠাণ্ডা);
`ThaNDa` gives ঠাণ্ডা.
The corpus targets likely differences rather than estimating real-world
accuracy. Examples fixed include `udghaTon` → উদ্ঘাটন, `polTon` → পল্টন,
`oZar` → অ্যার, and unwanted chaining after a completed conjunct.
All ASCII letters and both cases are tested as consumed in Bangla mode;
this isolates lost macOS events from spellings the Rust core chooses.

| Deliberate difference / gap | Expected here |
| --- | --- |
| `ee` / `oo`, including after consonants | Follow the published keymap (ঈ/উ and corresponding vowel signs). Both pinned parsers split these into separate vowels. |
| Caret | Follow the keymap: `ca^d` gives চাঁদ. Both pinned parsers in this comparison left the caret literal. |
| Hasanta already written before র | Keep just one U+09CD; keep the requested joiner with `,.` or `,..`. Both snapshots emitted an extra hasanta in these combinations. |
| Vowel after decomposed nukta | `D./a` emits U+09A1 U+09BC U+09BE rather than appending independent আ. |
| Capital A inside a word, and consecutive vowel pattern `aia` | Follow tested Android behavior for `paA` (পাঁ) and `vaia` (ভাইয়া); the pinned Windows outputs differ. |
| Ambiguous aspiration and raw aliases | Follow BornoTSF's exact precedence at the checked boundaries: `St` does not join like `sht`; `lDh`, `nDh`, `lTh`, `sTh`, `TTh`, and `DDh` take the earlier conjunct and then হ. Standalone `Dh` and `Th`, the longer explicit `nTh`/`NTh`, and `NDh` still give the expected aspirates. |
| Unreviewed consonant combinations and spellings | Explicit supported orthographic families only; no general “join all consonants,” correction, or automatic English detection. |
| Later milestones | Wider two-device compatibility corpus, alternate Avro/fixed layouts, ranking, dictionaries, cross-process macOS testing and release qualification. |

## Reproduce verification

```sh
cargo fmt --all --check
cargo clippy --locked --offline --workspace --all-targets -- -D warnings
cargo test --locked --offline --workspace
cargo run --locked --offline --release -p borno-core --example throughput
```

The benchmark reports five warmed Rust-only trial means and their median.
It times the bulk converter and incremental returned edits separately on a
fixed synthetic corpus. In six alternating runs per version on the same
Mac and unchanged corpus, median streamed time was about **58 ns/key** for
0.2.0 and **52 ns/key** for 0.2.1. These are benchmark averages for the
Rust reducer, not the actual system keyboard latency. They exclude
AppKit/IPC, rendering, memory, and dictionary performance. In eight
alternating comparisons with 0.2.1, the 0.2.2 parity changes measured
**50.2 → 52.35 ns/key** streamed and **99.85 → 100.25 ns/word** bulk.
This is a small difference on the synthetic workload, not a measured
interactive speedup.
