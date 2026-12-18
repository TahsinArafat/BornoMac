# Borno architecture

**Design v0.1 · 18 December 2026 · proposed for implementation**  
**Target:** an offline Bengali input method native to Apple Silicon macOS. **Status:** design snapshot. The implementation and current verification status are in [README.md](README.md), and the implemented phonetic scope is in [CORE.md](CORE.md). This document does not imply release certification or full parity.

## 1. Design in one page

Use **one native macOS IME process**, with a Swift/AppKit InputMethodKit adapter and a statically linked Rust text engine. A keystroke passes through exactly one synchronous reducer before Swift updates the host’s marked text (the unfinished word). The reducer requires no dictionary, network, disk access, worker, or callback into Swift. Candidate ranking runs separately; if it is slow or unavailable, typing and committing still work. The default is what the user sees, never a late prediction.

**Three invariants**
1. Only the active native input client owns its unfinished text. A late event cannot finish a word in another field or app.
2. One key has one disposition. A handled key must not also be delivered as the same raw key; a pass-through key must not be inserted by Borno.
3. One composition revision has one committed result at most. The selected display string is captured at commit time and cannot subsequently change.

```text
Host text field ⇄ macOS text services ⇄ Swift IMK controller (one per input session)
                                           │        │
                                 typed key │        └── candidate panel / accessibility
                                           ▼                     ▲
                               versioned C ABI                   │ token-checked results
                                           ▼                     │
                              Rust session reducer ──snapshot──> bounded search worker
                                 │      ▲                              │
                                 ▼      │                        shared immutable lexicon
                            marked text, commit, consume/pass     opt-in rank snapshot
                                 └──────┘
                     Swift applies host edits on the UI thread only.
```

A native settings window and a build-time lexicon compiler are separate **components**, not background daemons. There is no online translation, global key hook, Accessibility permission requirement, clipboard watcher, or privileged helper in the MVP.

## 2. Product contract and scope

The native target is `aarch64-apple-darwin` + Swift arm64. No Rosetta, embedded browser, bundled language-model runtime or separate background service. **Proposed** minimum macOS 13; keep a deployment-target check and test on the oldest supported macOS before declaring a release. An arm64 binary alone does not prove support for that OS.

| Layer | Behavior we owe the user | First acceptance evidence |
|---|---|---|
| M1 native slice | Miniature, explicitly incomplete Borno phonetic rule set; ordinary system input-source switching, composition, literal pass-through, delete/cancel/commit | App receives keystrokes through IMK, not just a demo text box; two-client isolation and real editor smoke |
| M2 desktop parity | Full Borno phonetic, Avro phonetic, Khipro, National and Probhat; digits, punctuation, layout switching, documented literal escape | Per-layout corpus with upstream revision, intent, expected Unicode scalars and output; mark exceptions, fixed-layout/physical-key differences and unverified cases. Do not infer Borno phonetic from a layout called “Borno”. |
| M3 suggestions | Offline top-five suggestions, stable literal option, explicit user selection and opt-in personal ranking | Candidate quality on held-out Bengali examples, bounded search, no missed/stalled/duplicate commit under stale results |
| M4 shipping | Accessible preferences/panel; onboarding, signing, notarization, per-user install, upgrade, uninstall | Clean-account enable/use/upgrade/remove on a signed candidate without altering other input sources |
| Later, opt in by feature | Fuzzy completion, next-word ranking, emoji/search, additional language packs where desktop use and measured cost justify them | Separate budget, quality, provenance and privacy review. Phone touch surfaces, haptics, voice and clipboard capture are not implicit macOS parity. |

Source-of-truth policy: product-owned Borno examples and a reviewed behavior corpus take precedence over undocumented quirks in one reference. Maintain a tagged discrepancy table rather than silently choosing different output. A physical-layout key is not necessarily the character printed on a US keyboard; test ANSI/ISO/JIS assumptions and alternate hardware mappings before promising them.

## 3. Repository and ownership

Proposed paths; none are created by this design apart from this document.

| Component | Owns | Must not own |
|---|---|---|
| `crates/borno-core/` | Pure Rust key intents, layout registry, phonetic/Khipro parser, fixed-layout maps, raw editing tokens, composition reducer, deterministic outputs | Cocoa objects, files, networking, threads, logging typed text, retained C pointers |
| `crates/borno-lexicon/` | Versioned read-only index reader, bounded prefix lookup/ranking, candidate IDs, cancellable request snapshots | Host client/session mutation, synchronous waits in typing, automatic remote assets |
| `crates/borno-ffi/` + `include/borno.h` | Single reviewed unsafe boundary; opaque handles, status codes, typed length-checked event/results, owned allocation/free pairs; staticlib | Rust-native layouts, `String`, panic, mutable aliases or exceptions crossing the ABI |
| `macos/InputMethod/` | Lifecycle/focus, key normalization, native editing calls, captured host identity, UTF-16 conversion, InputMethodKit server and plist | Transliteration rules, user text collection, blocking lexicon work |
| `macos/UI/` | Presentation-only candidate list, VoiceOver, settings and local privacy controls | Modifying a host directly; using panel hover or delayed response as a commit |
| `tools/lexbuild/`, `rules/`, `tests/`, `bench/` | Offline asset compiler, licenses and fixture manifests; equivalence, Unicode, host and release benchmarks | Runtime downloads, tests against personal text or an unpinned external dependency |

Build graph: Swift UI/IME → C ABI → core and optional lexicon. The core knows neither FFI nor macOS. Use locked Rust dependencies and a reproducible Command Line Tools + Rust arm64 build; archive compiler/SDK versions. In M1, a Makefile/CLI must both build the app bundle and run a headless controller harness. Bundle identifier, input source ID and connection name are explicit and stable; the Info.plist connection name, class and server initialization must agree. Build is not install. Installation, signing credentials and notarization are separate release operations.

## 4. Event and text contract

Use **one** IMK input dispatch route (NSEvent key-down via `handleEvent:client:`), not overlapping handlers that process the same event. Translate only events delivered by macOS to this IME. The adapter preserves key code, modifier semantics, repeat, and composed `characters`; it sends either a typed editing intent or text, never raw host objects. Layout policy determines when to use physical position versus characters. Command/Control shortcuts, system switches and unrecognized keys pass to the host. Do not accidentally swallow Option/dead keys or synthesize shortcuts; only consume combinations explicitly mapped by the active layout and covered by fixtures.

**State:** `Inactive → Idle → Composing → Idle`. Suggestion visibility is presentation state, not a prerequisite to composition. Every controller owns a Rust session, a process-local increasing session ID, an activation epoch, a monotonic revision, its current host identity, and (only while composing) the last rendered preedit and selected candidate. A process-wide dictionary may be shared; an editable buffer may not. App bundle IDs are not session keys: two fields in the same app are distinct clients. Never rely on a singleton “last active client” as a write destination.

| Event | While idle | While composing |
|---|---|---|
| Supported text token | Begin raw buffer, convert and mark | Append input token, recompute bounded preedit, invalidate old requests, update host mark |
| Backspace | Pass through | Remove the last input editing unit and rerender; when empty remove *only our mark*. Do not delete committed host text. |
| Escape | Pass through | Cancel current preedit, hide panel and invalidate results. This is not a commit. |
| Space / boundary punctuation | Host handles delimiter unless layout consumes it | Apply layout rules first; if a boundary, commit displayed word plus intended delimiter once, consume. Do not separately forward the same delimiter. |
| Return | Pass through | Commit displayed word once and consume; next Return with no composition behaves normally. |
| Selection via panel/keys | Ignore stale selections | Selection applies only to a visible candidate snapshot from this revision; rerender or commit explicitly according to control. Digits remain text unless in explicit candidate navigation. |
| Shortcut, navigation, host click, layout switch | Let host/system perform the action | Finalize current mark **in its owning client** if ownership is still valid, then pass the shortcut/navigation or apply the mode change. Never overtype a new selection. |
| Host `commitComposition`, deactivate, close | Idempotent no-op | If still the owning client and mark is valid, commit displayed text exactly once. On lost/destroyed/mismatched client, invalidate local state and abandon writes rather than type elsewhere. |

In fixed layouts, a key that has no dependency on future input may commit directly; backspace, undo and selections then belong to the host. Long-buffer limit: initially 256 input tokens and 4 KiB normalized payload per composition, to be tuned with genuine language fixtures. At the bound finalize existing word safely and process the new token as fresh, never silently drop it. Large pasted content is normal host paste, not an invitation to transliterate the clipboard.

**Host edits and reentrancy.** Swift tracks the native client supplied by the event, on the main/UI thread. Do not retain text clients in workers. Store a local revision/commit guard and mark finalization as in progress *before* calling into a host that might re-enter. Reentrant `commitComposition` on the same sequence is a no-op. After host failure, do not retry an ambiguous insert into another field. Use `setMarkedText:selectionRange:replacementRange:` for preedit and `insertText:replacementRange:` for final text. Use the platform’s “current mark/selection” convention where supported. Verify the same client still owns a mark before cancel/replacement; never infer a replacement span from a previous field’s caret. Explicit cancel must remove only our preedit; `unmarkText` can accept existing text and is **not** a generic erase operation. Adapters must test what each host actually does rather than simulating global Delete. Unsupported marking or bad ranges degrade to a conservative literal/pass-through path, not arbitrary document edits.

**Unicode.** Preserve raw phonetic input tokens and display/commit Unicode as distinct values. Phonetic backspace undoes one raw input action (e.g. the last Latin letter in a digraph); committed text deletion belongs to the host. Use a documented normalization rule for dictionary *lookup keys* (default NFC) without blanket-normalizing user text or stripping joiners. Store canonical-equivalent fixtures, explicit virama, nukta, ZWJ/ZWNJ, dependent vowels, conjuncts, Latin/Bengali digits, emoji and mixed scripts. Normalize an output only where the layout spec requires it. Swift alone converts Cocoa `NSRange` values in UTF-16 code units; Rust byte offsets are not NSRange and grapheme counts are not UTF-16 lengths. Use verified scalar boundaries and checked bounds/conversions. Never normalize an unrelated host selection. Test an emoji/non-BMP prefix before the marked word to catch accidental offsets.

## 5. ABI and concurrency contracts

**API sketch for review, not compiled code.** Version 1 is a small handwritten or generated C header with fixed-width integers, ABI version, structure sizes, opaque handles, and read-only length-delimited UTF-8 spans. ABI errors distinguish unsupported version, malformed input, size/range failure, stale selection and internal failure. No filesystem path, callback or native client is accepted by the reducer.

| Boundary operation | Semantics |
|---|---|
| `core_create(config, out_core)` / `core_release` | Validate version and configuration. Own per-process immutable rules; session holds its own Rust reference so caller cannot free rules out from under it. |
| `session_create(core, layout, out_session)` / `session_close` | One opaque mutable handle per input session; use on exactly one serialized owner thread. No concurrent calls, release once. Closing invalidates jobs and UI epochs; search jobs own snapshots, not the session. |
| `session_step(session, event, out_edit)` | One bounded transition; returns `consumed` plus at most one host text mutation (`none/mark/clearMark/insert`), revision, full displayed text and optional boundary information. A pass-through after finalization is allowed; Borno must not also insert the passed key. |
| `query_snapshot(session, out_snapshot)`, `search(index, snapshot, limits, out_list)` | Snapshot owns a bounded input copy; transferable to worker. Search reads only immutable data. No host references, main-thread locks, or process-wide editable word. |
| `select(session, versionedCandidate, out_edit)` | Validate session/epoch/revision and candidate membership in the displayed snapshot; a stale selection produces no edit. |
| `edit_release`, `snapshot_release`, `list_release` | Matching Rust-owned release per successful allocation. Swift copies bytes before release. C input spans are borrowed only for call duration. |

Each owning output starts empty, including on error. Validate UTF-8, lengths and null/length combinations before interpretation; Rust cannot validate arbitrary dangling C pointers, so the sole Swift wrapper enforces lifetimes, deinit, non-reentrancy and UI-thread confinement. Never expose `Vec` capacity or allocator internals. Version mismatch refuses initial activation for that binary and leaves normal keyboard input intact. No callback may unwind through FFI. Choose `panic=unwind` where supported and contain unexpected unwinds in exported wrappers; on internal failure poison/retire that session, drop the affected mark safely, and fall back without duplicating an applied key. This does not catch aborts or OOM; design ordinary operations to return errors without panics and exercise runner restart behavior. Keep `unsafe` out of the parser; any necessary mmap/FFI unsafe block has a stated invariant and boundary tests.

**Candidate contract.** Synchronous raw/phonetic result is always usable; async ranking cannot replace preedit or selection automatically. Worker input and response carry `(sessionID, activationEpoch, compositionRevision, lexiconRevision, settingsRevision)`. On each key, issue the newest bounded request; cancel obsolete work cooperatively. Keep a bounded executor (start with one worker and one replaceable pending request per active controller, release slots on deactivation); never spawn a thread per key. On completion, return to the UI thread and apply only if all five IDs match, the client still owns focus and the matching mark, and no teardown/commit occurred. Results carry stable IDs within their snapshot, and the literal option stays first by default. Finalization reads the last displayed selection, never waits for ranking. Hide candidates rather than steal focus when screen geometry is invalid. VoiceOver labels and keyboard navigation are required before the panel ships.

**M3 developer checkpoint (0.3.2):** See [offline suggestions](SUGGESTIONS.md)
for the deterministic index, mailbox, and native candidate panel. The
additive C ABI snapshots only a matching reducer revision. Swift renders a
typed-row preview independently of ranking, does bounded geometry retries,
and requires a verified owning mark before offering or committing alternates.
Read-only geometry is separately guarded so it can discard stale results
rather than making a reentrant, delivered phonetic key pass through. The
existing panel keeps its last verified same-word caret briefly during edits,
but its stale alternatives are revoked before changing the composition.
For a quick explicit handoff, an exact retired span can survive at most
450 ms for the same client and matching caret, but not any draft/text or
pending search. The listener registers before optional worker setup. Any key
routed elsewhere before this IME is called remains outside its control. The
bundled sample TSV is a test asset, not the eventual public pack; live
cross-process/assistive technology testing and corpus quality remain gates.

## 6. Storage, privacy and provenance

- V1 rule assets are bundled, versioned, immutable and usable without a dictionary. Lexicon packs are offline, replaceable and read-only. Start with an indexed deterministic baseline; compare sorted tables/trie/mmap with that baseline for exact or explicitly specified top-K behavior. Adopt mmap only after measurement, not because another keyboard uses it.
- Proposed pack header: magic, format major/minor, language/layout IDs, input-rule and normalization versions, byte length, section offsets/counts, source manifest ID and digest. Compiler runs offline and emits deterministic output plus provenance; loader bounds-checks offsets/counts, ordering and UTF-8. Trust bundled assets from the signed app, not a checksum as proof of authorship. Missing, incompatible or corrupt pack disables suggestions for it, **not typing**.
- No raw keys, sentences, context, bundle IDs or suggestions in production logs/telemetry. No network requests or clipboard use by the IME. Use synthetic text and text-free timing counters in benchmark mode. Do not inspect host document content to “improve” predictions. Respect system suppression in secure fields. If a host explicitly signals sensitive input, disable learning/suggestions and do not retain text; do not claim all secure contexts are detectable.
- Learning is off by default. If enabled later, store **only explicitly selected dictionary candidate IDs/counts** under a namespaced local app-support directory; no per-app history, full typed phrase logs, or iCloud sync. Off-thread coalesced/atomic writes, restrictive user permissions, bounded size, data schema version, clear/reset, and isolated opt-in export if requested. A corrupt store falls back to defaults without blocking input or logging contents. Turning learning off cancels unsaved writes; clear requires explicit action. Preferences use an immutable snapshot with version; layout conversion never changes halfway through an active word.
- **Release-blocking provenance manifest:** for each rule set, generated table, dictionary, font/icon and branding: source URL/path + pinned revision, copyright, file-specific license, origin of generated inputs, modification record, notice/distribution obligations, approval. Unverified assets stay out. Describing or observing feature behavior, independently writing a compatible implementation, and copying code/data are different choices. A repository root license does not settle every asset’s status; Borno branding also needs a confirmed basis. No third-party code or dictionary was imported for this design.

## 7. Baselines, tests and gates

**Do not benchmark from README claims.** Targets below are proposals for the user’s M4, not measured facts, and are not CI guarantees on shared hardware.

| Metric | Candidate acceptance target | What to measure |
|---|---|---|
| Rust + C bridge, warm | p95 ≤0.5 ms | Timestamp before/after the same synthetic key; binding conversion/allocations included, rendering excluded |
| Native key-to-marked-text | p95 ≤16.7 ms, report p99 | Separately report key receipt→host API return **and**, in an instrumented test host, receipt→visibly presented frame. Do not call API return actual on-screen latency. |
| Suggestions at steady state | p95 ≤20 ms warm | Timed query to eligible panel update, core-only separately; include cancellation, burst-typing, quality and stale drops |
| Cold availability | p95 ≤250 ms design target | Report OS process launch→ready and first delivered key→mark separately; do not hide dictionary first-touch faults |
| Memory/idle | warmed physical footprint ≤25 MiB; zero idle polling or network | Separate cold, dictionary off/on, learning on/off, and peak traces. Report physical footprint distinct from mapped file sizes/RSS and download size. |

Record machine, OS/SDK, compiler profile, corpus hash, test app, lexicon hash/size, cold/warm method, repeat count, p50/p95/p99 and memory tool. For warm paths use at least 1,000 synthetic samples per case with repeated trials; for slower cold starts publish run count and uncertainty instead of claiming spurious percentiles. Use the same scripted corpus/key cadence on matched releases of iAvro-arm64, Lekho and Bongo. Compare feature-on with like settings; pair latency with conversion and top-K accuracy. Flag dropped inputs, duplicate commits, stale updates, idle wakeups and hitches; a faster wrong answer fails. Do not record real typing or require Accessibility permission for the shipping IME.

**Required test layers**
1. Rust table and property tests: fresh product-owned input/output corpus (100–200 cases to start), determinism, editing reversibility before commit, representative conjuncts/digits/escapes, malformed/long input, saturation and cancellation. Dictionary/compiler equivalence against a deliberately simple lookup oracle, plus deterministic artifact digest.
2. C ABI tests: struct sizes/version mismatch, Unicode spans, zero lengths, statuses, balanced resource ownership and error recovery. Sanitizers for the Swift/C harness where supported; Rust fuzz/property testing on pure parser/pack input with synthetic fixtures. No native app needed.
3. Real Swift IMK controller + synthetic text-client doubles: held keys, Enter/Space exactly once, Cmd shortcuts, host queries during commit, double deactivate/commit, IME disable/re-enable, cancel with initial selection, host gone, same app/two fields; **A types → switch to B → delayed A candidate → B unchanged**. Also **A word 1 → reset → A word 2 → A word 1 result discarded**. Tests must assert host edits and consumed/pass-through separately.
4. Actual IME through macOS: TextEdit/Notes, Safari and Chrome (input/textarea/contenteditable), and an Electron editor. Before GA add Word/Google Docs, terminal shortcuts, two displays, VoiceOver, changed host selection, input-source cycling and secure fields. Test app/OS limitations are recorded rather than worked around with event taps; use explicit, user-approved installation in a test account. Native mock-client success is not real-host proof.
5. Release qualification: inspect app binary architecture; correct bundle and server metadata, codesign and notarization where distributing outside the App Store, verify offline launch and safe upgrades. Clean-account install/enable/switch/remove before stable release. No user changes are implicit in a build or test target.

## 8. Decision ledger and implementation order

| Decision | Rejected for v1 | Why / when to reconsider |
|---|---|---|
| Swift IMK + static Rust | Electron client, global event capture, separate RPC on every key | Per-session native integration and a small bounded call. Revisit separate process only on concrete crash-isolation or platform need. |
| Independent session state + immutable shared assets | A global active transliterator | Correctness under app switches outweighs a small per-client buffer. |
| Exact phonetic result first; async optional ranking | Blocking current word/commit on dictionary or worker | Typing must work even with no dictionary. Escalate to more workers only if measured latency demands it and footprint holds. |
| Local first, no learning by default | Saving all input or using a remote model | Privacy, offline use and predictable performance are product requirements. |
| Plain reference implementation first | Premature trie/DFA rewrite or vendor-specific fast path | Compare correctness, memory and tail latency on identical input before changing representation. |

**First PRs after approval to implement:**
1. Add workspace, bundle metadata/build target, header skeleton and fake-client harness. Prove native arm64 load and preserve normal shortcut/pass-through with an empty core.
2. Implement a versioned Borno phonetic vertical slice and independent session reducer; test begin, edit, commit, cancel and non-BMP range boundaries. This is deliberately *not* full phonetic parity.
3. Bridge and trace the slice with synthetic events in two independent clients and conduct first approved native host smoke. Publish baseline metrics with dictionary disabled. Do not add dictionaries or onboarding to paper over an IMK lifecycle issue.
4. Expand the provenance-reviewed corpus and layout coverage, then candidate index/UI, then optional learning, compatibility and distribution. A failed gate creates a tracked discrepancy, not a reason to hide an incompatible fallback.

**Open decisions:** confirm min macOS version and oldest test hardware; choose copyright/license and Borno branding permissions before distribution; identify an approved dictionary/data source; resolve layout discrepancies and ambiguous host-specific Option/Return behavior from fixtures. Default v1 decisions above let the first native slice proceed without guessing those external permissions.

## 9. Evidence behind these choices

Local reference snapshots, inspected under `../Reference_Projects/` (reference, not dependencies):

| Project / revision | Evidence to reuse as a design input |
|---|---|
| BornoTSF `2a4c96f` | Windows TSF, `layoutParsers/`, desktop layout and literal-escape behavior; README marks fixed layouts WIP. GPL-family source; do not copy without resolving distribution terms. |
| Kiebord `68819cf` | Android `native/borno-engine/src/translit/borno_phonetic.rs` and Rust dictionary patterns: strong behavioral comparator, not a macOS UI or an automatic data license. GPL-family root. |
| Lekho `5c4385e` | `Lekho/Sources/InputController.swift`, Swift/Rust bridge, candidate behavior and native baseline; MPL-2.0 root. |
| Bongo `4213cce` | Lekho derivative, not independent proof of speed. `platforms/macos/tests/integration/main.swift` exercises a production input controller against a fake client; launcher addresses native setup. MPL-2.0 root; inspect vendored notices. |
| iAvro-arm64 `59a849d` | Native Swift arm64 fork; `tools/engine-check/main.swift`, reference-equivalence check and dictionary representation. MPL-1.1 root. Reported RAM/search gains are not Borno measurements. |

**Primary interfaces:** Apple’s [InputMethodKit](https://developer.apple.com/documentation/inputmethodkit) and [IMKInputController](https://developer.apple.com/documentation/inputmethodkit/imkinputcontroller); local macOS SDK `IMKInputController.h` documents per-session controllers, alternative input dispatch handlers and host-requested composition finalization. See also [AppKit text input client](https://developer.apple.com/documentation/appkit/nstextinputclient), [Rust FFI and unwinding](https://doc.rust-lang.org/nomicon/ffi.html), [Unicode normalization](https://www.unicode.org/reports/tr15/), [Unicode text segmentation](https://www.unicode.org/reports/tr29/) and [Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/). The ABI names, limits, budgets and UI policies in this document are Borno design decisions, not promises made by Apple or by the reference projects.
