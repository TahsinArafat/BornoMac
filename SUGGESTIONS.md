# Offline suggestions in Borno 0.4.2

In **Borno Phonetic**, type `kanna` and pause. The first row shows
**কান্না**. If the panel offers **😢** as an **Emoji** row, highlight it with
**Up/Down** and press **Return**, or click the row. **Space** keeps your
typed word even when a suggestion is highlighted. **Return** with no
alternate selected also keeps what you typed.

Emoji suggestions are on by default when offline suggestions are enabled.
To hide only emoji, turn off **Emoji suggestions** in the macOS Input menu,
or **Show emoji suggestions** in **Borno Preferences…**. **Show offline
suggestions in composing layouts** controls the whole panel.

### Stable preview and optional choice memory

The first row is always the literal Bengali text with a small **Preview** label on the right. The label does not switch when suggestions arrive. Up to four dictionary words appear beneath it, followed by a separate optional emoji. Emoji use **70 curated Bengali keywords mapped to 35 emoji**. There is no sentence prediction, cloud model or silent autocorrect.

**Since 0.4.2 Beta 3 (build 15):** on an edit within the same verified word, the Preview shows the new typing immediately. The old rows can remain on screen for up to 180 ms while the next lookup runs, but cannot be selected by mouse, keyboard, or VoiceOver. New results replace them together; no matches, an unavailable lookup, or expired refresh returns to the current preview and any exact emoji. Moving away, committing, or turning off suggestions clears the old display. [Try the smoother suggestions](docs/SUGGESTION-REFRESH.md).

For example, **Borno Phonetic** renders `matrrivasha` as **মাতৃভাশা**. The offline dictionary now offers **মাতৃভাষা** as an alternative. The raw preview remains **মাতৃভাশা**; Space always keeps it.

**Optional phonetic memory.** In **Borno Preferences…**, enable **Remember my word choices on this Mac**. Click a dictionary word, or select it with an arrow and press Return. When you next type that *exact* sequence of letters in the *same layout*, Borno highlights your prior choice if it is still among the visible word suggestions. Return accepts it; Space still commits your literal spelling. Escape dismisses the selection without replacing your word. Case matters. Highlighting alone, a literal commit, and selecting an emoji never teach a mapping. Forget choices clears the saved choices immediately; turning memory off clears them too.

## Where each layout searches

1. **Borno Phonetic** checks exact case-sensitive Borno readings; for sufficiently long unknown Bengali spellings, it probes a small set of single, common Bengali substitutions such as শ/ষ/স, ন/ণ and short/long vowel signs. Verified exact readings take priority, then whole dictionary words with one such substitution, then Roman and written completions. This does not guess arbitrary typos or meanings.
2. **Avro Phonetic** and **Khipro Classic** use their own reducer’s written Bengali; the same bounded written-spelling neighbors and prefix matching apply. Roman input is not reinterpreted as Borno.
3. **National**, **Probhat** and **Latin** have no composing word to query.

The main index is still sorted reading/spelling arrays, binary search, and cached top-five ranking. Each spelling neighbor is a whole-word lookup (at most 48 extra searches), not a scan of 60,000 spellings. Attached marks, conjunct links and joiners are preserved; only an authored confusion is changed at one position. Candidates are deduplicated, typed text never normalized for display, and cancelled worker queries stop.

## Scheduling, privacy, and provenance

Borno shows its typed mark and locally eligible preview without waiting. One background worker lazily opens and validates the immutable bundled UTF-8 TSV (max 8 MiB and 100,000 rows incl. fallback); invalid/missing pack falls back to the authored seed. The worker has one replaceable pending request, one consumable result and at most one request in flight. It parks when idle; when a query is visible Swift checks briefly then backs off, bounded to about two seconds. A late valid result can appear without another key. Focus, edit, settings revision, commit, cancel or a stale mark revoke the request. The active controller must independently verify ownership and geometry before presenting or applying any alternate. An absent or untrusted location permits no panel or alternative, never a guessed overlay.

The worker only receives raw keys if needed for a Borno query, a bounded copy of the owned preedit, and version metadata. It never reads prior words, other apps, passwords, clipboard, or document contents. The search worker reads one bundle resource and never writes or goes online. With choice memory OFF (default), no user choice data is stored. When enabled, the app keeps up to 128 explicitly confirmed dictionary choices in local Borno preferences as keyed reading/word identifiers with a per-store random key, not readable words, raw key streams, sentences, host identifiers or timestamps. This is not encryption; someone with access to the file could test guesses. The store is not synced by Borno. Ordinary search and protected input never populate the store. Secure input disables composition and candidates where macOS reports it; mixed/overlong words remain supported as normal typing but may have no search.

The [offline pack](data/bn/NOTICE.md) uses only the **CC0 Bengali validated text** from the pinned Mozilla Common Voice release, with reproducible filtering and data checksums. No audio, speaker records, source sentences, commercial dictionary or upstream keyboard dictionary is shipped. See [generator and measurement commands](tools/dictionary/README.md). The independently authored [small seed](crates/borno-lexicon/data/seed.tsv) remains the cold/missing-pack fallback. `cargo run --locked --offline -p borno-lexicon --example borno-suggest -- bhalo bangla shomoy` demonstrates the **seed**, not the final pack. Use only public synthetic text for command arguments.

## Measured on Apple M4

The pack has **60,000** spellings and **86,000** rows in **3,111,214 bytes**. With the curated seed, the combined index has **60,004** distinct words and **86,049** reading/spelling rows. In a split of 28,466 withheld distinct Common Voice sentences, the vocabulary covers **94.17%** of word tokens and **71.79%** of unique word types. This is corpus coverage, not correctness of romanization. In 46 independently authored casual-typing probes, literal-only found 18, the seed 19, and the full candidate feature 22. Better aliases and independent real typing data are still valuable.

The combined index built in **70.7 ms** in the optimized benchmark after reading the file; the process peak was **about 37.6 MiB** including data read/parse/build, not the resident footprint of the macOS keyboard. Warm lookup p95 was **1.166 µs** for full reading, **0.583 µs** for two-key reading, and **0.750 µs** for Bengali prefixes, each over 47,022 core-only queries. These exclude Swift, AppKit, drawing and OS delivery; they are not interactive user typing latency.

In 0.4.2 beta 1, the same pre-existing 46 authored casual-typing probes now return the target in **24/46** cases including the literal, previously **22/46**. This is not a general accuracy percentage.
