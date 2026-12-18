# Offline suggestions

Borno 0.3.1 connects the standalone Rust index to a non-activating native
AppKit panel. It keeps the typed Bengali as the first row and only changes
the committed word when you choose an alternate with Down and apply it with
Return. The **Phonetic preview** row is painted before optional ranking and
stays visible when an index is unavailable, a word has no matches, or only
safe caret geometry is available. The previous installed build is not
replaced by compiling this one.

## Try it on synthetic input

```sh
cargo run --locked --offline -p borno-lexicon --example borno-suggest -- bhalo bangla shomoy xyzz
```

`bhalo` types **ভাল** immediately and offers **ভালো**, **ভালোবাসা**,
**ভালোবাসি**, and **ভালোই**. `bangla` types **বাংলা** and can offer
**বাংলাদেশ**. The first row is always exactly what the reducer typed, even
if another spelling ranks higher. A word absent from the sample index gets
only the typed row. The CLI does not use keyboard history or your documents;
avoid passing private words as command arguments, which can be saved by your
shell. No candidate is accepted or written back automatically.

## Boundaries and lifecycle

1. The unchanged Rust reducer produces Bengali preedit first. The eventual
   controller asks for candidates after rendering a mark in
   the active Bengali client, never for a secure field, Latin pass-through,
   a lost mark, or a finished word. Snapshot only the current ASCII-letter
   reading (up to 48 bytes) and the exact displayed Bengali word (up to 192
   UTF-8 bytes). Punctuation, unsupported operators, mixed scripts and
   overlong words receive no search, but still type normally.
2. Submit to one optional worker. Its mailbox keeps one replaceable pending
   snapshot and one consumable result; the worker may hold one in-flight query.
   Caller methods do not wait for the worker or a mailbox lock. If the slot
   is busy, a new attempt still invalidates the older result; callers can
   retry the newest snapshot later or leave the typed text alone. Swift
   schedules one short main-loop debounce and polls only an active query
   for a bounded time. The worker parks when idle and loads the seed itself.
   Native eligibility and geometry are rechecked before showing a result.
   A short, bounded retry accepts hosts that publish marks after the event
   callback. Try the end of the known mark, the full mark, and then verified
   caret/line geometry. Do not reuse a location from another client or guess
   from the mouse position. A known caret without a mark is typed-only.
3. Results include the original *(session, activation, composition, lexicon,
   settings)* identity. The mailbox serial rejects superseded work even when
   submitted IDs coincide. At presentation, a controller must additionally
   check the identity again and confirm that the same native client and mark
   still own focus. Edits, commit, Escape, focus loss, and teardown invalidate
   pending answers. An explicit choice comes only from a displayed snapshot and
   must match the same observed mark again at Return. Space, plain Return, a
   shortcut, and a host finalization still use the original spelling. The
   panel does not take keyboard focus or consume clicks. VoiceOver has
   accessible text and navigation announcements, but has not been tested live.
4. The worker has no input event, app/field accessor, commit function, settings
   store, clipboard, disk or network access. It never writes or learns.
   Snapshots and results are bounded and short-lived in memory; they are not
   logged or used as analytics. An unavailable, stale or empty result never
   prevents literal typing or commits.

The lexicon accepts up to 100,000 TSV rows and 8 MiB (whichever comes first).
Case is significant. Exact-reading alternates precede prefix completions;
within each group the tie-breaks are weight descending, shorter reading,
then Bengali lookup key. Sorted reading bounds plus a range tree with the
best five distinct words at each node avoid scanning large prefix buckets
at query time. At most five rows including the literal are returned. The
index only folds the five explicit Bengali canonical decompositions within
this supported script for matching; it does not reorder marks, strip joiners,
or normalize displayed text. Candidate IDs are stable within the same lexicon
revision. The caller must assign a new revision when its data changes.

## Provenance and quality

[`seed.tsv`](crates/borno-lexicon/data/seed.tsv), revision 1, is a small
development vocabulary: 197 independently selected reading rows covering
181 Bengali words. The reading aliases and weights are hand-authored here
for examples, **not** corpus frequencies. No entries or rankings were
extracted from BornoTSF, Kiebord, Lekho, Bongo, iAvro, another dictionary, or
user data. No external code, dependency, or network access was added.
The development app and standalone CLI embed this TSV.
Its SHA-256 is `18e4d3fbcad565f581c38d373ea894485e18a877a853e38b0c219c353459aae3`.

For a public vocabulary, approve per-file redistribution provenance and
review a held-out set of real Bengali words before shipping. The seed only
demonstrates common cases. It is not a complete dictionary, does not measure
general top-five recall, and is not fuzzy correction, next-word prediction,
autocorrect, or personal ranking. A versioned binary pack can replace the
developer TSV once there is a licensed corpus and a size/latency reason.

## Verification and timing

```sh
cargo test --locked --offline -p borno-lexicon
cargo clippy --locked --offline --workspace --all-targets -- -D warnings
cargo run --locked --offline --release -p borno-lexicon --example bench-suggestions
make BUILD="$PWD/build/borno-0.3.1" verify
```

Ten tests cover ranking, case, Bengali canonical equivalences and joiners,
malformed/oversized input, stale result IDs across edit/focus, a deliberately
stalled worker with 500 newer queued requests, and literal commit both with
and without a candidate. Exact top-five ranking agreed with an exhaustive
sort for 156 queries on a 30,000-word generated fixture.

On Apple M4, macOS 27.2.1, Rust 1.90.0, optimized native builds with a
deterministically generated 50,000-word / 54,546-reading file (1,264,167
bytes; FNV-1a-64 `8dbf0cdcc3127e62`), three final warm runs measured:

| Measurement | Samples per run | p50 | p95 | p99 |
| --- | ---: | ---: | ---: | ---: |
| Indexed search | 5,000 | 0.33–0.38 µs | 0.96–1.29 µs | 1.29–2.17 µs |
| Enqueue to caller polling a result | 2,000 | 2.75–2.88 µs | 4.29–4.83 µs | 5.79–13.79 µs |

In-memory TSV parse/index build had 16.6–17.1 ms run medians (eight builds
each; observed range 16.32–18.31 ms). The warm worker result is well within
the 20 ms design budget **in this harness**. The detection loop yields and
checks for the result; it is not production polling and excludes native
field events, drawing, real dictionary quality, cold I/O, and process memory.
The 0.3.1 build verifies candidate behavior, safe geometry fallbacks, and reactivation
on synthetic clients and renders typed-only and multi-row light/dark previews offscreen. Real cross-process panel timing and
installation are not covered by this benchmark.
