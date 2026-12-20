# Offline suggestions in Borno 0.4.1

In **Borno Phonetic**, type `kanna` and pause. The **Typed** row shows
**কান্না**. If the panel offers **😢** as an **Emoji** row, highlight it with
**Up/Down** and press **Return**, or click the row. **Space** keeps your
typed word even when a suggestion is highlighted. **Return** with no
alternate selected also keeps what you typed.

Emoji suggestions are on by default when offline suggestions are enabled.
To hide only emoji, turn off **Emoji suggestions** in the macOS Input menu,
or **Show emoji suggestions** in **Borno Preferences…**. **Show offline
suggestions in composing layouts** controls the whole panel.

The typed row is always first, followed by up to four dictionary
alternatives and a separate optional emoji row. Emoji use **70 curated
Bengali keywords mapped to 35 emoji**, with exact spelling matches after
Unicode normalization, not prefix matches or predictions. Neither word nor
emoji suggestions auto-replace your text. Borno does not do next-word
prediction, personalization, learning from typing, fuzzy correction, or
autocorrect.

## Where each layout searches

1. **Borno Phonetic** looks up validated exact case-sensitive Borno readings, then longer readings, then fills any remaining places from the typed Bengali spelling prefix. A frozen, independently curated seed supplements the Common Voice pack.
2. **Avro Phonetic (iAvro)** and **Khipro Classic** search the exact composed Bengali spelling prefix. Roman input is not passed into Borno matching. This is literal prefix lookup, not full Avro or Khipro phonetic word correction.
3. **National**, **Probhat** and **Latin** insert directly or let the host handle the key; they have no draft to query.

Each ranking interval uses frequency weight, then shorter key, then a stable Bengali spelling order. The engine keeps a sorted array of reading and Bengali spelling keys; binary search finds the exact and prefix intervals. A segment tree stores the best five distinct words per node, so the query combines a logarithmic number of cached groups instead of scanning a large bucket. Five explicit Bengali canonical decomposition equivalents are folded for matches; stored spelling and literal text are not changed, and joiners are kept.

## Scheduling, privacy, and provenance

Borno shows its typed mark and locally eligible preview without waiting. One background worker lazily opens and validates the immutable bundled UTF-8 TSV (max 8 MiB and 100,000 rows incl. fallback); invalid/missing pack falls back to the authored seed. The worker has one replaceable pending request, one consumable result and at most one request in flight. It parks when idle; when a query is visible Swift checks briefly then backs off, bounded to about two seconds. A late valid result can appear without another key. Focus, edit, settings revision, commit, cancel or a stale mark revoke the request. The active controller must independently verify ownership and geometry before presenting or applying any alternate. An absent or untrusted location permits no panel or alternative, never a guessed overlay.

The worker only receives raw keys if needed for a Borno query, a bounded copy of the owned preedit, and version metadata. It never reads prior words, other apps, passwords, clipboard, or document contents. It only reads one bundle resource, never saves typed text or goes online. Secure input disables composition and candidates where macOS reports it; mixed/overlong words remain supported as normal typing but may have no search.

The [offline pack](data/bn/NOTICE.md) uses only the **CC0 Bengali validated text** from the pinned Mozilla Common Voice release, with reproducible filtering and data checksums. No audio, speaker records, source sentences, commercial dictionary or upstream keyboard dictionary is shipped. See [generator and measurement commands](tools/dictionary/README.md). The independently authored [small seed](crates/borno-lexicon/data/seed.tsv) remains the cold/missing-pack fallback. `cargo run --locked --offline -p borno-lexicon --example borno-suggest -- bhalo bangla shomoy` demonstrates the **seed**, not the final pack. Use only public synthetic text for command arguments.

## Measured on Apple M4

The pack has **60,000** spellings and **86,000** rows in **3,111,214 bytes**. With the curated seed, the combined index has **60,004** distinct words and **86,049** reading/spelling rows. In a split of 28,466 withheld distinct Common Voice sentences, the vocabulary covers **94.17%** of word tokens and **71.79%** of unique word types. This is corpus coverage, not correctness of romanization. In 46 independently authored casual-typing probes, literal-only found 18, the seed 19, and the full candidate feature 22. Better aliases and independent real typing data are still valuable.

The combined index built in **70.7 ms** in the optimized benchmark after reading the file; the process peak was **about 37.6 MiB** including data read/parse/build, not the resident footprint of the macOS keyboard. Warm lookup p95 was **1.166 µs** for full reading, **0.583 µs** for two-key reading, and **0.750 µs** for Bengali prefixes, each over 47,022 core-only queries. These exclude Swift, AppKit, drawing and OS delivery; they are not interactive user typing latency.
