# VoodooTracker X Roadmap

This is the single canonical phase/milestone roadmap: completed foundations,
current work, remaining outcomes, and the gates between phases. Read
[agent-current-state.md](agent-current-state.md) for present product/runtime
facts and [AGENTS.md](../AGENTS.md) for permanent rules. Accepted ADRs and
specialized docs own their domains; release notes and git preserve detailed
history.

VTX 1.0 is a self-contained, native macOS XM-style sample/instrument tracker
for creating complete songs from scratch. Phase 3 pattern and song editing is
next, followed by Phase 4 instrument and sample editing. Owned-path persistence
follows the editor foundations. Native editable Amiga belongs to the later
settings and document-creation design. Standalone MIDI is later pre-v1
planning. AUv3 remains post-v1.

## Project Overview

| Phase / milestone | Progress | Remaining completion boundary |
| --- | --- | --- |
| Foundation and Phase 1 — Core Tracker | Shipped | Preserve the parser, tracker navigation, and audio foundations as later work extends them. |
| Phase 2 — XM Playback, Effects & Backend Freeze | **SHIPPED/CLOSED** in v0.5.0-alpha.1. | The backend freeze is active through v1.0. |
| Phase 3 — Pattern and Song Editing | Next product phase. Composition, canonical Undo and live-loop editing shipped. | After operational consolidation, direct instrument/volume/effect field editing, structured selection/clipboard, and existing-pattern length adjustment. |
| Phase 4 — Instruments, Samples and Interchange | Follows Phase 3. Creation/import, essential metadata and sample lifecycle shipped. | Instrument Duplicate/Clear/Reorder, envelope/autovibrato controls, manual sample Rename, loop/PCM editing, additional generators, XI and selective transfer. |
| Owned-path persistence and export | XM/audio export shipped; Save / Save As deferred | Approve explicit editable ownership and a tested save/reopen lifecycle; scope advanced export separately. |
| Standalone MIDI | Later pre-v1 product milestone, after Phase 2 | Approve a bounded standalone MIDI v1 contract, implement it, and verify it before Beta/v1; AU-host MIDI remains post-v1 under ADR 011. |
| Phase 5 — Visualization and Analysis UI | Display/follow/diagnostic foundations shipped; live visualization deferred | Live scopes, channel/output activity meters, and focused synchronized analysis UI. |
| Phase 6 — Module Management, Settings, UI and Accessibility | Readouts, theme, navigation and accessibility foundations shipped; remainder deferred | Song metadata, user preferences, document creation, native editable Amiga design and assistive operation. |
| Pre-v1 user guide and GitHub Wiki | Planned | Publish maintained, versioned help for the supported workflow. |
| Phase 7 — Beta / v1 Hardening | Alpha verification/distribution established; beta/v1 gate deferred | Revalidate the integrated release scope, performance, compatibility and existing distribution pipeline; close identified release blockers. |
| Post-v1 | Direction accepted; implementation separately gated | Native macOS AUv3 tracker instrument first; general hosting and iPadOS later under their approved boundaries. |

An implemented foundation closes only its stated milestone. Phase completion
requires its remaining outcomes and exit gate; later foundations already in the
product do not move outstanding work ahead of the current phase. Deferred work
below identifies actual gaps or explicit planning decisions. Separately scoped
enhancements need an approved release scope before becoming acceptance criteria.

## Baseline / shipped foundation

The shipped baseline is **v0.5.0-alpha.1 — Playback & Composition Foundation
Alpha**. These completion boundaries anchor the project.

| Milestone | Completed boundary |
| --- | --- |
| Foundation / CI | Repository hygiene, native AppKit app, parser harness, public synthetic fixtures, golden snapshots, and basic CI. |
| Core parsing | Supported classic MOD/XM read-only loading, isolated from UI, playback, and editable mutation. |
| Phase 1 — Core Tracker foundation | Blank startup/New, static highlight row, shared gutter/body geometry, wraparound navigation, pattern selection, keyboard note entry, and isolated audition. Narrow editor additions remain in Phase 3. |
| Audio bring-up / deterministic C mixer | CoreAudio-hosted C mixer runtime, shared offline render core, transport/pattern-loop foundation, reference comparison, and runtime diagnostics. |
| Pattern/song and export foundation | Song / Order composition alpha (`v0.2.0-alpha.3`), supported-subset XM export (`v0.2.0-alpha.4`), and whole-song WAV/AAC-M4A export (`v0.2.0-alpha.5`). |
| From-Scratch Composition Alpha | [v0.3.0-alpha.1](release-notes/v0.3.0-alpha.1.md): instrument creation, sample generation/import, essential metadata, manual keymap assignment, and compose/play/export/reopen workflow. |
| Sample Lifecycle Alpha | [v0.3.0-alpha.2](release-notes/v0.3.0-alpha.2.md): sparse sample identities; Clear, exact-slot population, Duplicate, Move/Swap; canonical navigation; explicit editable-copy planning; document-replacement/export safety. |
| Playback & Composition Foundation Alpha | [v0.5.0-alpha.1](release-notes/v0.5.0-alpha.1.md) ships the qualified XM playback and composition foundations, with canonical Undo and live editable pattern Loop. |

<a id="phase-2--xm-playback-effects--backend-freeze-active"></a>

## Phase 2 — XM Playback, Effects & Backend Freeze

The v0.5 alpha ships qualified XM semantics, C-engine rendering, CoreAudio
delivery and composition playback. The [closure matrix](ft2-xm-closure-matrix.md)
records the bounded contracts, retained differences and remaining compatibility
work.

### Completed milestones

- Documentation/context authority and diagnostic-tool consolidation are
  complete. The six-family `tools/vtx_diag` surface and compatibility wrappers
  are established; [diagnostic-tools.md](diagnostic-tools.md) owns the inventory.
- Nonzero Fxx timing and supported Linear/Amiga portamento scaling are corrected
  with public regression coverage.
- Shared channel-volume/effect-memory foundations, tremolo `7xy`/`E7x`, and
  shared vibrato including the Amiga vibrato foundation are implemented.
- Envelope/release/integer-fadeout semantics and shared final-L/R output
  foundations are established, including silent channel clocks and resets.
- G06 makes the existing panning-envelope segment audible through that final-L/R
  authority, preserving neutral/static baselines, exact routes and both-rate parity.
- Bounded G07 Lxx panning-envelope positioning is closed under the raw
  volume-sustain flag, preserving volume Lxx and G06. Bounded G40 is closed;
  [logical pan release](design/xm-reset-output-ramp.md#intentional-logical-pan-sustain-release)
  is an intentional difference accepted through merged #563. Broader
  pan-envelope parity remains open.
- Bounded G31 volume Q8 arithmetic is closed with direct/carried and both-rate
  delivery/reference/performance verification. Bounded volume-Lxx loop/end
  positioning is closed by PR #538 and its specific performance exception.
  Cold before-first initialization is closed by PR #539. The bounded
  [warm-reset policy](design/xm-reset-output-ramp.md#intentional-warm-volume-reset)
  preserves VTX's first-value reset and is CLOSED through merged #564.
  The independently accepted [before-first Lxx policy](design/xm-reset-output-ramp.md#intentional-before-first-volume-lxx)
  preserves first-value holding and authored point/slope arrival; bounded
  codification is CLOSED through merged #565.
- Instrument-only default restoration and ordinary note-only exact-keymap
  routing/state carry are implemented without fabricated sources or fallback.
- G01 sample-header/channel-volume ownership consumes song output once.
  Header 0/16/64 controls preserve defaults, exact routes and preview policy;
  represented zero-header PCM remains active while silent and later Cxx reveals
  its continuing source, with matched runtime/offline/window output at both rates.
- G08 ordinary volume-column slide timing is closed with effective Fxx speeds,
  silent state and shared runtime/offline/window evidence at both sample rates.
  Other volume-column timing/mapping and envelope/pan arithmetic remain open.
- Bounded G33 Pxy and G34 Txy contracts are CLOSED through accepted
  [PR #514](https://github.com/syncomm/voodootrackerx/pull/514) and
  [PR #515](https://github.com/syncomm/voodootrackerx/pull/515).
  G40 interactions and retained pan/cold boundaries remain open.
- Bounded offline source admission is CLOSED: one mixer admits sequential
  generations through ordered checkpoints, including same-frame physical-stop
  capacity recovery. Q2 does not qualify general memory optimization or backend
  closure.
- G35 ordinary EEx is CLOSED for the bounded post-merge timing/dispatch contract:
  real held ticks, effective Fxx clocks, single fresh entry, ongoing effects and
  real ED/E9/R generations share runtime/offline delivery. Both modes/rates,
  protected no-EEx controls, actual-host frames and optimized guardrails are
  qualified. G38A implements bounded local combined pending-position precedence;
  G38B closes bounded traversal policy. The closed #516 contract covers
  bounded live entry and explicit Loop.
- G36 E3x is CLOSED for its [bounded post-merge tone-output contract](design/xm-final-pitch-publication.md#g36-e3x-tone-output-glissando):
  Gregory accepted the eight-WAV listening study and merged
  [PR #521](https://github.com/syncomm/voodootrackerx/pull/521). Its
  persistent channel control projects 3xx/300, 5xy and volume Fx output while
  preserving continuous tone state and source identity. Both-mode/rate reference,
  actual-host/offline, protected-control and optimized guardrails qualify the
  bounded parent for default-origin playback. Direct selected-range adapter and
  prepared-runtime plans start cold. The bounded #516 contract extends that
  selected cold origin to product preparation; wider integration remains separate.
- G38A local B/D/E6/EE pending-position precedence is CLOSED: ordered row
  writes, local channel counters, held skips and short-pattern valid D bounds
  have both-mode/rate reference, source/frame, actual-host, protected-byte and
  paired Release qualification.
- G38B closes the bounded G38 composition/safety policy: pattern-local E60 or
  implicit row 0, independent channel counters and natural row-0 entry replace
  accidental FT2 inheritance. G38A precedence, long-pattern behavior and finite
  guards remain; non-BCD/extended-break and one-pass restart scope is explicit in
  [effect support](xm-effect-support.md#bounded-g38b-pattern-local-loop-and-traversal-policy).
  Bounded G37 cold live entry is covered by the closed #516 contract below.
- G21 offline E9/Rxy outgoing-source retirement is CLOSED for its bounded
  post-merge delivery contract: runtime and offline share native 5 ms retirement
  of the exact outgoing generation, including overlapping tails and source/window
  checkpoints. Both modes/rates, actual CoreAudio comparisons and unchanged
  no-E9/R controls qualify this closure. G20–G22 semantics remain CLOSED.
  The [accepted C4 policy](design/xm-reset-output-ramp.md#bounded-musical-study-numerical-difference)
  records the exact PCM16 words for the two public musical studies at
  44.1 and 48 kHz. The original Linear 48 kHz regression retains its
  scope. Frame, state and Float32 requirements remain exact.
- The [#516 live-entry and explicit user-Loop contract](design/user-pattern-loop-continuation.md)
  is CLOSED. [PR #552](https://github.com/syncomm/voodootrackerx/pull/552) prepares
  a changed ordinary origin off Main through the two-slot channel. Compatible
  completed full plans remain reusable. Explicit Loop carries source births and
  accepts compatible edits at an acknowledged boundary. Ordinary batches use
  version 2 scoped IDs. Full-plan/offline IDs retain their original meaning.
- With user Loop off, valid authored Bxx returns preserve cumulative state across
  bounded batches. Finite analysis and SONG TIME keep their guards. Duration after
  Open or a timing edit uses the independent timing worker. See the merged
  [ordinary playback contract](design/ordinary-cold-start-continuation.md).
- The same bounded contract uses the native C head for normal/Loop live position,
  Stop/Pause capture and resume context. End timers wait for the actual mapped
  song/tail deadline. UI polling is not a second musical clock; AUv3 remains
  outside this implementation.
- First-Play performance stabilization covers history indexing, runtime queue
  reuse, compact cold-plan ordering/materialization, semantic row/control
  sharing, and the empty-cell construction fast path.
- Causal release-result extraction establishes the architecture seam for causal
  finalization; the remaining whole-song projection is still present.
- [XM support classification](xm-effect-support.md) separates implementation,
  FT2 closure, memory and mode coverage and agrees with the closure matrix.
  The support-status documentation cleanup is complete; compatibility closure
  remains open.
- The bounded `VTX-D1-001` [song callback contract](design/song-callback-ownership.md)
  is **CLOSED** through [#578](https://github.com/syncomm/voodootrackerx/pull/578).
  Its detector coverage applies to the monitored operations and exercised
  workloads. The separate [editor audition transition](design/editor-note-audition-preview.md#release-and-replacement)
  is **CLOSED** through [#579](https://github.com/syncomm/voodootrackerx/pull/579)
  with maintainer listening acceptance of the 2 ms residual and immediate
  incoming attack.
- Bounded Wave A release precedence, retained scalar publication, G41 lifecycle,
  and post-song tail repair are closed in their accepted scopes. The precedence
  parent stays PARTIAL for the unavailable historical EE2 input provenance and
  integrated qualification, owned by Gregory with Codex execution. The
  [#574 performance exception](design/xm-reset-output-ramp.md#c14-integration-only-performance-exception)
  expired at merge. Retain the [exact signed musical-study disposition](design/xm-reset-output-ramp.md#bounded-musical-study-numerical-difference)
  and existing accumulation order through Wave C.
- B9 empty-cell storage is **CLOSED** through [#575](https://github.com/syncomm/voodootrackerx/pull/575).
  Retained planner storage for that component, whole-process retained memory,
  and construction peaks are separate measures. Physical 8 GiB desktop
  qualification remains deferred under proposed [ADR 015](decisions/015-playback-planning-history-resource-budgets.md).
- B11 canonical edit and Undo authority is **CLOSED** through [#581](https://github.com/syncomm/voodootrackerx/pull/581).
  Shipped content actions and eligible active editable Loop cell edits share
  the [ADR 010 history](decisions/010-whole-document-edit-undo.md). Undo and Redo
  run while stopped.
- B12 [live Speed/BPM and stopped timing authority](tracker-behavior-spec.md#speed-and-bpm)
  is **CLOSED** through [#582](https://github.com/syncomm/voodootrackerx/pull/582).
  Gregory verified stopped edits, live readouts across multiple XMs, Stop
  restoration, note entry, and Undo/Redo.
- B13 is **CLOSED** for [supported effect letters](tracker-behavior-spec.md#effect-column-display)
  and [local candidate prioritization](diagnostic-tools.md#regenerable-corpus-inventory).
  Existing inventory filters cover the needed command forms and module traits.
  Qualified maintainer merge closes the targeted Wave B engineering work.
- The controlled Tartarus update and profile revalidation are **COMPLETE** for
  the merged #583 product tree. macOS 27.3 (26C62), standalone CLT 27.3 and
  selected Xcode 27.3 (27C47) were verified, with matching selected tool and SDK
  hashes. Both unchanged physical Debug lifecycle tests passed. Fresh ordinary
  Release processes at 44.1 and 48 kHz delivered nonzero host output and retired
  cleanly. This targeted revalidation credits the existing #583 native seal.
  The later C4 qualification covers the integrated build inputs. Ordinary hosted CI,
  ROWSTACK1 and reduced scopes follow the [workload policy](design/native-ci-workload-recommendation.md)
  and [manual physical admission](native-qualification.md).
- **C1 bounded independent cross-family audit is COMPLETE.** The
  [independent report](reports/v0.5.0-alpha.1-cross-family-audit.md) records
  `VTX-C15-C1-READY-FOR-C3`, one reviewer and zero delegated agents. Four probe
  groups and twelve public offline cases matched the independent pitch, timing,
  window and release expectations within their stated scope. The existing Debug
  CLI was checked by modification-time ordering without a fresh source-bound
  build. Live host, traversal, app XCTest, export roundtrip, live edit/Undo and
  performance qualification were outside the newly executed probes. The closure
  matrix and routing-scope reconciliation record the bounded dispositions.

- **C3 composition and tracker input integrity is CLOSED.** Gregory accepted
  the A–E original composition workflow and the focused keyboard correction.
  [#585](https://github.com/syncomm/voodootrackerx/pull/585) completed ordinary
  and ROWSTACK1 verification, exact-tree physical admission and maintainer
  merge. The earlier musical observations and input finding are recorded in
  the [C3 acceptance report](reports/v0.5.0-alpha.1-composition-acceptance.md).

- **C4 integrated candidate qualification is CLOSED.** The
  [compatibility matrix](ft2-xm-closure-matrix.md) records the supported
  Linear and loaded Amiga paths, retained FT2 differences and Policy B
  routing limits. The native/offline matrices use the
  [accepted 449-coordinate PCM16 policy](design/xm-musical-study-pcm16-coordinates.md).
  The original Linear 48 kHz regression retains its scope. C3 musical and
  editing acceptance keeps its recorded scope.
- **Pre-tag product qualification is CLOSED.** The
  [packaging contract](https://github.com/syncomm/voodootrackerx/pull/586)
  passed ordinary CI and exact-source physical qualification and is merged.
  The registered candidate meets the 972 ms sentinel planning, 1,000 ms
  First Play API and 2,333 ms heavy planning p50 gates. Both native slices
  passed the focused actual-window and CoreAudio checks. Gregory confirmed
  audible playback in the packaged Apple silicon app.

- **Release-readiness closeout is CLOSED.** [#587](https://github.com/syncomm/voodootrackerx/pull/587)
  merged after strict Markdown classification, ordinary hosted CI and ROWSTACK1.
  It carries the admitted #586 product and build inputs.

<a id="outstanding-milestones"></a>

### Release closeout

**Phase 2 is SHIPPED/CLOSED.** `v0.5.0-alpha.1` shipped December 26, 2026
from the merged #587 source. Gregory accepted the signed installed distribution
on physical Intel and Apple silicon and activated the backend freeze through
v1.0 that day. [GitHub release](https://github.com/syncomm/voodootrackerx/releases/tag/v0.5.0-alpha.1)

The bounded G38 traversal and G39 in-song 4xy/6xy/7xy/Bx interaction contracts
are CLOSED. G39's six-family merged-source acceptance preserves G39A/B/D/E/F,
G32 composition and the event-assembly stack boundary; canonical Debug host
controls, native arm64 CI, all 608 accepted protected pairs and original matched
performance gates pass. See the
[G39 acceptance ledger and exclusions](ft2-xm-closure-matrix.md#g39-phase-consumption-and-remaining-range).
The bounded G37 live-entry contract shipped through #552.

The bounded opt-in FT2 static pan law (G40) is **CLOSED** through merged
[PR #533](https://github.com/syncomm/voodootrackerx/pull/533),
with the VTX linear/unity product policy unchanged. The
[qualification](ft2-xm-closure-matrix.md#g40-bounded-opt-in-ft2-static-pan-law)
retains exact byte routing, the native Q16 law, 360 exact VTX pairs and 248
accounted FT2 changes, and the original paired performance ceilings.
G41B admission/memory/retirement is merged in [PR #534](https://github.com/syncomm/voodootrackerx/pull/534).
G41C's bounded shared cursor/continuation and valid one-frame loop contract is
**CLOSED** with original performance gates; its [evidence and limitations](ft2-xm-closure-matrix.md#g41-bounded-offset-admission-and-shared-ping-pong-geometry)
retain 56 historical-only controls. Its original native/host and performance
qualification remains credited within that scope.
The [integrated G41 sample lifecycle](ft2-xm-closure-matrix.md#g41-integrated-sample-lifecycle)
is **CLOSED** after focused existing regressions and independent conformance
probes. Unavailable historical controls remain NOT RERUN. Gregory retains
final cross-family discovery and release acceptance.

Ordinary optimized Xcode Release test-bundle instrumentation remains a separate
future build/test policy question: current fault-injection coverage intentionally
runs in Debug, alongside a genuine optimized Release app build and full SwiftPM
Debug/Release suites. This is not a performance exception or G40 audio waiver.

### Physical idle and cold-start qualification

**CLOSED** for integrated product source [`af48fcd`](https://github.com/syncomm/voodootrackerx/commit/af48fcd54e31122558d801a86a1f588b4a1006e1)
on physical Apple silicon with the built-in output route.

- One approved unguarded 48 kHz standalone campaign retained the same unit for
  three primers and polled for global idle before each of the two restarts.
  All 20 cases met setup, timely target delivery and teardown. Including the
  polls, first Start entry to third Stop return took 146.403–165.806 ms within
  the strict 260 ms bound. Targets started 503.896–506.434 ms after that Stop
  return with the device idle and crossed 48,000 delivered frames in
  1,004.254–1,007.171 ms, within the original ten seconds. The earlier
  [#555 driver](https://github.com/syncomm/voodootrackerx/pull/555) run on this
  physical route retains its 0/20 valid setups, 20/20 timely deliveries and
  exit 2.
- Three fresh ordinary Release processes at each of 44.1 and 48 kHz launched
  from an idle route and delivered nonzero output. Normal preview startup
  preceded song Start. Separate observations at both rates measured the first
  host callback and delivery cadence. Both unchanged unassisted lifecycle
  tests passed physically in Debug, including the 44.1/48 kHz progress checks,
  engine Pause/seek and the 48 kHz ten-second retirement test with its 240-frame
  fade. The ordinary Release console run verified live Loop edit publication
  on the next pass. Ten compatible Release replays reused their original plan
  and delivered additional host frames. Full native and registered performance
  evidence carries forward from the same product tree through
  [#579](https://github.com/syncomm/voodootrackerx/pull/579).

The physical result covers the approved procedure. The historical virtual-driver
interleaving and exclusive cause of the hosted stalls remain unresolved.
[Issue #566](https://github.com/syncomm/voodootrackerx/issues/566) remains open
for nonblocking hosted monitoring within the qualified physical scope.

### Current target / exit gate

Every FT2/XM command in the chosen v1 compatibility scope must be implemented
and tested, or explicitly deferred with an accepted, evidence-backed technical
or product reason. Known reference differences and absent fixture coverage
remain open obligations until resolved or justified. The
[closure matrix](ft2-xm-closure-matrix.md) owns detailed gap/dependency evidence;
[xm-effect-support.md](xm-effect-support.md) owns command support status.

Each behavior family requires a public synthetic regression and matched
runtime/offline/window evidence where applicable. Use ft2-clone renders of the
same fixture as the primary FT2 comparison, with other renderers for
triangulation. Private evidence can prioritize work but cannot become a
committed test or release dependency. See [audio-comparison.md](audio-comparison.md).

The C3 and C4 qualification scopes are CLOSED on the approved build inputs.
Effects, DSP, host, real-time safety, and editor contracts use separately
scoped PRs.

The release-readiness change met the strict Markdown scope decision, ordinary
hosted CI and ROWSTACK1. Its product build inputs match the qualified candidate.
The annotated tag identifies the verified merged source. The tag workflow
built, signed, notarized, stapled, verified and published the universal DMG.
The distributed artifact and installed app were verified on physical Intel and
native Apple silicon. Gregory's explicit acceptance of the signed installed
distribution closes Phase 2 release qualification.
[Release workflow](https://github.com/syncomm/voodootrackerx/actions/runs/51919879483/attempts/2)

The backend freeze through v1.0 covers accepted playback, compatibility,
runtime, numerical, performance and architectural contracts. Changes to frozen
behavior or ownership require a separately approved exception. A demonstrated,
reproducible critical defect requires Gregory's explicit approval and focused
full qualification before changes to the frozen contract. UI and document
composition work continues through the Swift/C boundaries. Any proposed channel
output control first checks existing APIs. A frozen-path extension requires a
separate architecture and freeze decision.

The cross-family planning/performance/memory audit still owns wider resource
work, including high variable process RSS and Q2 copied-payload pressure.
Measured reusable VM pages leave that residual open. ADR 015 remains PROPOSED
and physical 8 GiB qualification remains untested.
[ADR 015](decisions/015-playback-planning-history-resource-budgets.md)

Gregory owns the bounded [G39E planning exception](ft2-xm-closure-matrix.md#g39e-bxe9-and-scoped-planning-exception)
as accepted performance debt pending the dedicated planning/performance overhaul.
It applies only to the frozen repair and expires at that overhaul or an earlier
producer change requiring requalification. That historical exception is not
inherited by the current G39C producer: matched planning / First Play / heavy
planning p50 values 969.629 / 970.875 / 2126.769 ms pass the original
972 / 1000 / 2333-ms gates. The planning margin is only 2.371 ms; retained
above-limit individual samples and broader planning debt remain explicit in the
closure matrix. Bounded G39 in-song acceptance is CLOSED; this does not close
planning debt or the separate tail decision. Global gates and overhaul sequencing
are unchanged.

The post-G41 manager efficiency audit also owns CI duration: the maintainer
reported roughly 15+ minutes for PR #518's macOS `basic-checks` run #1065.
Measure per-step wall time, redundant SwiftPM/Xcode tests, build-cache options,
and focused PR checks versus full merge/release gates while preserving required
protected coverage. Carry this alongside planning CPU/RSS, offline PCM,
and the cross-family audit. Change CI in a separate contract.

### Immediate post-release work

1. **C16-02** develops a proportionate qualification policy proposal based on
   measured costs and production reachability. Adoption requires a separately
   approved contract. [Qualification infrastructure](#qualification-infrastructure-simplification)
2. **C16-03** completes operational consolidation before substantial Phase 3
   implementation. [Operational consolidation](#post-v05--operational-consolidation-and-documentation-lifecycle)
3. **C16-04** assesses legacy backend retirement after operational consolidation.
   Any implementation requires separate approval. [Legacy backend assessment](#legacy-audio-backend-retirement-and-auv3-readiness)

## Phase 3 — Pattern And Song Editing

After operational consolidation, direct instrument, volume and effect field
editing is the first Phase 3 implementation.

Goal: extend the working small-song composition workflow with the specific
editing capabilities still absent, while preserving its navigation and playback.

### Completed milestones

- Note entry with the selected instrument, key-off, field clearing, and isolated
  note audition are shipped. Tracker cursor navigation includes row/page
  movement, wraparound, field movement, and Tab/Shift-Tab channel movement.
- Pattern Bank viewing and explicit order assignment are shipped, together
  with pattern New, Duplicate, and Clear. Viewing a pattern remains separate
  from assigning it to the arrangement.
- Order Insert, Delete, Duplicate, Move Up/Down, and `PTN -/+` are shipped.
  These operations already support composing multi-pattern arrangements.
- Canonical stopped POS/PTN navigation, Song / Order selection, live playback
  follow, and stop reconciliation are shipped in alpha.2.
- Normal Play/Stop, Play Current Pattern, and Loop-at-Play-start are shipped.
  Editable pattern changes refresh an active loop at its boundary; repeated
  refreshes coalesce, and Stop cancels pending work.

The composition foundation shipped in
[v0.2.0-alpha.3](release-notes/v0.2.0-alpha.3.md); alpha.1 and alpha.2 extend and
validate that workflow. It remains complete within its released scope.

### Remaining milestones

- **Direct field editing:** connect instrument-number, volume-column, and
  effect-column input to actual editable-document mutation. The app currently
  writes notes with the selected instrument and clears fields, but hexadecimal
  input does not commit through its handler. A field-edit helper and helper
  tests do not establish complete app wiring. Use the canonical edit/Undo
  authority resolved in Phase 2.
- **Structured selection and clipboard:** add row/block selection and document
  Cut/Copy/Paste/Select All. The tracker has cursor and display-text selection;
  structural clipboard menu actions remain disabled. Preserve loaded read-only
  behavior, document identity, field boundaries, and one Undo action per edit.
- **Pattern length:** add adjustment of an existing pattern's row count with
  explicit handling of preserved and removed rows, exact Undo, and stable
  order references. New and Duplicate currently retain the existing pattern
  length.
- Take these milestones in the listed order. Design consistent Space
  Play-from-cursor and restart behavior across loaded and editable documents
  under the [pre-v1 usability scope](#post-v05-pre-v1--composition-and-performance-usability).

Broader loop ranges and live retargeting remain separately scoped transport
enhancements. Additional arrangement utilities and shortcuts require a concrete
gap and scope.

Exit: the approved field/selection/length editing scope works over the shipped
arrangement workflow, with coherent navigation, one edit/Undo authority, and
verified playback and supported export of the resulting composition.

## Phase 4 — Instruments, Samples & Interchange

Goal: complete sound shaping and selective interchange over the shipped
value-owned instrument/sample model.

### Completed milestones

- Instrument/Sample Editor windows, shared selection, real PCM waveform and
  loop displays, and read-only volume/panning-envelope displays are shipped.
- New Instrument and Rename Instrument are shipped. Selected-sample volume,
  panning, relative note, and finetune are editable through exact single-edit
  Undo/Redo; essential metadata editing remains complete.
- SINE generation and WAV/AIFF/AIFC/native-FLAC import are shipped through the
  shared validation and document-ownership path. Imported names derive from the
  filename; occupied LOAD offers Replace/Add as New/Cancel.
- Sparse sample Clear, exact-slot population, tail Duplicate, Move To, and Swap
  are shipped. They preserve or atomically remap exact sample/keymap identities
  through the alpha.2 lifecycle contract.
- Manual `MAP RANGE…`, the visible ownership projection, computer/on-screen
  instrument audition, and direct selected-sample audition are shipped.
  Persistent preview remains isolated from song transport.
- Supported whole-document loaded-XM editable-copy planning is shipped with
  exact, approved normalized, and unavailable outcomes under ADR 014.

### Remaining milestones

- **Instrument lifecycle:** add instrument Duplicate, confirmed Clear in place,
  and reference-preserving reorder. New/Rename Instrument and the sample
  lifecycle above are already implemented. Instrument moves must preserve
  pattern references and the complete sample/keymap value.
- **Envelope and autovibrato controls:** make represented envelope points,
  enable/sustain/loop/fadeout state, and autovibrato parameters editable through
  `applyEdit`. Current displays/selectors work, while mutation controls remain
  disabled. Playback semantics and audible compatibility close in Phase 2.
- **Sample loop editing:** enable loop mode and start/end adjustment over the
  real sample display. Current loop controls are read-only; reuse document
  validation, preview, and exact Undo rather than adding an audition path.
- **Basic PCM editing:** add waveform-region selection and separately scoped
  trim/crop, cut/copy/paste, normalization, reverse, and fades. The edit bank
  remains disabled. Preserve unaffected PCM, loop bounds, identities, and
  reversible document state for each operation.
- **Manual sample naming:** add Rename Sample. Filename-derived import naming
  and existing sample selection/lifecycle behavior remain complete.
- **Additional generators:** add deterministic square, triangle, saw, and noise
  through the existing generation/edit path. SINE remains the implemented
  generator; the other controls are disabled.
- **XI and selective transfer:** add XI instrument import and selective
  instrument/sample transfer between instruments or from existing modules into
  value-owned songs. These need explicit compatibility/ownership contracts.
  Same-instrument sample Duplicate, audio import/Replace, and supported
  whole-document Make Editable Copy remain shipped.

Graphical range assignment and ownership-boundary editing are prioritized in the
[post-v0.5 composition usability scope](#post-v05-pre-v1--composition-and-performance-usability)
under ADR 013. Move Up/Down sample convenience controls
remain deferred over the existing Move/Swap transaction. Scope these additions
separately without reopening manual mapping or the completed sample lifecycle.

Exit: usable instrument/sample creation, editing, and interchange with exact
routing, Undo/Redo, and supported XM round-trip preservation for the approved
phase scope. [ADR 012](decisions/012-from-scratch-instrument-sample-composition-model.md)
owns composition/sample semantics; [ADR 013](decisions/013-visible-keymap-ownership-projection.md)
owns the current display-only ownership projection and supersedes the older
graphical-selection direction. Editor design notes own the bounded control
contracts; they do not change the playback or loaded-source boundary.

## Pre-v1 milestone — Owned-Path Persistence And Export

Supported-subset XM export/reopen and whole-song WAV/M4A export are shipped.
Document replacement confirmation, undoable Clear Song Data, and export
re-entry protection are also shipped. Save / Save As remain disabled, and an
exported file reopens as a loaded read-only module. The owned-path lifecycle
contract is still to be designed and approved.

Remaining work follows the composition and editor phases. `XM3` is Gregory's
candidate name for a future native format. Decide format identity, compatibility,
versioning and migration before implementation.

- Approve the owned editable-document path, format, and lifecycle contract
  before enabling Save / Save As, building on existing replacement safety and
  defining unsaved-work and future owned-path behavior explicitly.
- Deliver saving and reopening supported compositions without acquiring or
  overwriting a loaded source path implicitly.
- Scope advanced audio-export options separately: ranges, stems/channels,
  encoding/quality choices, and user-facing gain controls. Current whole-song
  Float32 WAV and fixed AAC/M4A export remain complete; the chosen advanced
  options need a release-scope decision.

Exit: explicit ownership and tested save/reopen behavior. The
[save/export model](design/editable-document-save-export-model.md) owns the
current boundary. Supported XM export and loaded-source ownership remain in
scope while the proposed native format awaits a separate decision.

## Pre-v1 Milestone — Standalone MIDI

Standalone MIDI keyboard/pad input is a later pre-v1 product milestone after
Phase 2's XM/effects/backend closure gate. Computer-keyboard and on-screen
audition are shipped; hardware MIDI input is not implemented. AUv3 and AU-host
MIDI remain post-v1 under ADR 011.

Delivery sequence:

1. Approve a bounded standalone MIDI v1 contract covering supported hardware/
   input paths, instrument/note routing, audition versus pattern-entry behavior,
   the approved velocity/controller policy, and acceptance criteria.
2. Implement only that approved standalone MIDI v1 subset.
3. Verify the implemented contract before the Beta/v1 gate, using deterministic
   checks where applicable and appropriate hardware/input validation.

Full MIDI recording, sample capture, broad controller automation, and workflows
beyond the approved v1 subset require separate scope approval.

## Phase 5 — Visualization And Analysis UI

### Completed foundations

- Sample Editor real PCM waveform/loop overview and Instrument Editor
  read-only envelope graphs are shipped.
- Tracker cursor/viewport behavior and live POS/PTN playback follow are shipped.
- Runtime/export diagnostics already expose useful audio evidence, including
  RMS/peak data. A diagnostic value is a foundation for product visualization.

### Remaining milestones

After core composition and compatibility behavior are stable, deliver live
playback waveform scopes, channel/output activity meters, and focused
tracker-friendly analysis/feedback surfaces. Dedicated live scope/meter product
views remain absent; existing sample displays and playback follow stay complete.

Exit: useful, synchronized playback feedback built on the existing audio and
follow authorities, preserving tracker geometry and callback safety.

## Phase 6 — Module Management, Settings, UI & Accessibility

### Completed foundations

- Module/control-panel readouts, instrument/sample metadata surfaces, editor
  windows, shared controls, and the initial visual theme are shipped.
- Tracker keyboard navigation and focused computer-key/on-screen audition are
  implemented. Existing editor controls expose accessibility roles, labels,
  values, and selected actions with focused test coverage.
- The tracker reads a stored beat-accent interval. This small preference
  foundation does not provide a user settings window.

### Remaining milestones

- Add editable song-title and focused module-information surfaces over current
  readouts. Preserve loaded read-only behavior and canonical edit authority.
- Add a user preferences/configuration surface for approved playback, export,
  and display settings. Share the timing authority from Phase 2 and the approved
  export options above rather than defining duplicate settings contracts.
- Extend mouse-driven editor knobs/panning controls with verified keyboard and
  assistive value adjustment, then complete focused keyboard/VoiceOver and
  usability verification across editors. Existing accessibility work remains
  complete within its tested scope.

<a id="next-milestone--native-editable-amiga-mode"></a>

### Native editable Amiga mode and document creation

After the Phase 3 and Phase 4 editing priorities, assess native editable
Amiga-frequency selection as part of settings and document creation.
Frequency mode belongs to each document or module. Gregory decides the exact
document metadata, writer and compatibility rules, and creation UI in that
contract. Loaded Amiga playback and the current copy refusal remain governed by
[ADR 014](decisions/014-loaded-xm-editable-copy-planning.md). Keep the loaded
frequency mode on open and refuse incompatible editable copies.

Broader typography, spacing, theme, and workflow polish remains deferred until
behavior is stable. Review actual usability issues against the established
editor design rather than treating every UI surface as unimplemented.

Exit: coherent settings and metadata behavior plus verified keyboard and
accessible operation. Broad UI/nostalgia polish waits for these earlier gates.

## Pre-v1 milestone — User Guide And GitHub Wiki

Maintain one versioned repository Markdown guide and publish or sync the GitHub
Wiki deliberately from that source. Start with a first-song tutorial using
the supported creation, save or export flow available at the time. Generate
or import a sample, assign keys, enter a pattern, arrange orders, play, edit
and undo, then export and reopen.

Add an illustrated keyboard and editor reference, short effect examples by
musical purpose, FT2 compatibility and documented differences with practical
alternatives, troubleshooting, glossary, platform requirements and practice
projects with redistributable fixtures. Describe confirmed controls and explain
supported, intentional-difference and unsupported cases. Link the technical
evidence for advanced readers. Add videos and demos after accessible written
help is in place.

## Phase 7 — Beta / v1 Hardening And Release Gate

Enter after the preceding pre-v1 outcomes are complete or explicitly scoped by
an approved release decision. The alpha composition/lifecycle gates, automated
build/test/hygiene checks, and universal signed/notarized DMG release pipeline
are established foundations. Beta/v1 work validates them against the final
product scope and resolves identified blockers.

Beta/v1 acceptance requires:

- Revalidation of the from-scratch create/import/map/audition/edit/arrange/play/
  reopen/XM-export/WAV-M4A-export workflow, extended with approved editor,
  owned-path Save/Save As, and input outcomes. Verify exact Undo and ownership
  safety across the integrated workflow; preserve closed alpha milestones.
- In-scope FT2/XM closure, protected MOD/XM reading, stable tracker viewport,
  runtime/offline delivery, callback health, and listening/performance gates.
- Passing applicable automated and manual verification, performance/lifecycle
  review, file/privacy hygiene, and verification of the actual beta/v1 app/DMG
  through the existing distribution pipeline. Document compatibility limits
  and resolve demonstrated toolchain, packaging, or release blockers.

Beta validates this integrated scope; v1 requires its release blockers to be
closed and the final release gate to pass.

## Post-v0.5 — Operational Consolidation And Documentation Lifecycle

In C16-03, inventory the desktop and Tartarus checkouts, worktrees,
branches, stashes, ignored and untracked work, build output, private
compositions and diagnostics, stable qualification ledger and seals, and
external tools. Recheck remote ref reachability and content equivalence.
Propose KEEP, ARCHIVE and REMOVE lists with dependencies, disk impact and an
exact deletion plan. Preserve the dirty #566 observer, distinct unmerged work,
intentional archives, the trusted ledger and the stable executor checkout.
Back up dirty, ignored and untracked files as well as Git objects. Verify
restore before Gregory approves removal. Restore ordinary development
checkouts to synchronized main where safe and retain required qualification
infrastructure.

Audit documentation authority, inbound links, tool and test references, and
current applicability. Move genuinely superseded nonauthoritative material to
`docs/archive/` with a short reason, replacement link and index entry.
Preserve active ADRs, domain docs, stable anchors, templates and runbooks.
Keep historical reports and release notes discoverable and verify links and
bootstrap retrieval. Focus release closeout on current status and leave this
inventory and archival work until after publication.

## Post-v0.5 — Focused Architecture Simplification And Responsibility-Boundary Assessment

After operational consolidation, assess production reachability and ownership of
legacy Swift timer/note-trigger paths, the Swift reference/spec mixer and shared
production types, the hybrid Swift/C parser, runtime/offline event application and
state reconstruction, and preparation, diagnostics and real-time rendering.
Review mixed responsibilities in AppDelegate, PlaybackEngine,
RuntimeCMixerRenderCore, PlaybackSongOfflineRender and BlankTrackerDocument where
they cause concrete duplication, drift risk or measurable maintenance/resource
cost. Distinguish essential complexity, independent reference/test controls and
intentional Swift/C ownership from redundant implementation. Provide a short,
prioritized design proposal with responsibility ownership, safe retirement or
isolation candidates, expected benefits, dependencies, migration risk and
behavior-preservation evidence. Use the [architecture](architecture.md) and
[independent C1 report](reports/v0.5.0-alpha.1-cross-family-audit.md) as context.
File length alone does not justify mechanical splitting, language migration,
parser unification or cosmetic cleanup.

### Qualification infrastructure simplification

In C16-02, review measured costs in the native executor, controller handoff and replay.
Propose a separate reviewed contract that retains native, real-time and PCM
checks, exact bindings, failure and reboot custody, compact independent
replay and one approval per campaign. Preserve adverse evidence and keep
pre-release gates in force.

### Legacy Audio Backend Retirement and AUv3 Readiness

C16-04 assesses any remaining AVAudioPlayerNode, AVAudioUnitVarispeed and AVAudioSourceNode
implementation, the retired `av_audio` environment compatibility value, the
duplicate `c_mixer`/`c_mixer_coreaudio` identities, always-true `usesRuntimeCMixer` branches,
and the active AVAudioEngine sample-rate probe. Distinguish unreachable legacy
implementation, intentional compatibility aliases, active functionality and
reusable host abstraction. Favor reusable engine/session interfaces consistent
with [ADR 011](decisions/011-post-v1-auv3-tracker-instrument-direction.md)'s shared
headless C-compatible engine and future host-driven macOS AUv3 adapter. The
AVAudio runtime backend remains retired. AUv3 implementation remains post-v1.

Legacy backend retirement and duplicate-path consolidation require separate
implementation approval after the assessment. The v1.0 freeze permits changes
to frozen behavior or ownership for a reproducible critical defect with explicit
approval and focused full qualification. Backend structural consolidation that
touches frozen implementation belongs after v1.0 or under an expressly approved
freeze exception.

## Post-v0.5, pre-v1 — Composition and Performance Usability

Prioritize these separately approved design/implementation candidates after
v0.5. The [C3 acceptance report](reports/v0.5.0-alpha.1-composition-acceptance.md)
records the observed composition usability boundaries. The
[Phase 2 exit gate](#current-target--exit-gate) owns the freeze through v1.0.

1. **Graphical keymap assignment and ownership-boundary resizing.** Select a
   represented sample and visually assign notes without repeated range dialogs.
   Explicitly reassign relinquished notes when shrinking ownership to S01 or
   another intended sample. Preserve the inclusive MAP RANGE operation, exact
   96-note map, unrelated/disjoint assignments, sparse sample identities,
   [Policy B](decisions/012-from-scratch-instrument-sample-composition-model.md#accepted-superseding-routing-clarification-policy-b)
   routing absence and strict sample resolution, direct Sample Editor audition,
   keymapped routes, XM persistence and one atomic `applyEdit`/Undo gesture.
2. **Consistent Space Stop and Play-from-cursor.** Use consistent cold row
   restart for loaded and editable documents, with explicit restart commands
   and the existing separate Play Current Pattern meaning. Preserve native C
   head capture, canonical navigation independent of content edits, effective
   timing and readouts, origin-sensitive caching/preparation, cancellable
   pending Play, finite/Loop continuation and the shared Undo authority.
   Cold row entry retains its established semantics.
3. **Live channel mute/solo.** Prioritize non-destructive session-level output
   control for composition and performance. Continue musical execution, sample
   source positions, envelopes, effect memory, global commands, timing/traversal,
   native continuation and retirement. Require bounded real-time-safe admission
   and de-clicked output transitions for current and future channel voices,
   isolated editor preview, preserved document/XM ownership and Undo state,
   and full-mix product export by default. Assess existing APIs first and
   preserve a reusable host adapter boundary for future AUv3. Any necessary
   frozen C output extension requires a separately approved architecture/freeze
   decision and full qualification. AUv3 and multi-output work remain deferred.

## Post-v1 Direction

Prioritize a narrow native **macOS AUv3 tracker instrument first**, then consider
general Audio Unit hosting separately. **iPadOS follows macOS** after the
headless engine and contained UI are proven. [ADR 011](decisions/011-post-v1-auv3-tracker-instrument-direction.md)
owns this direction and the separate approval gate for implementation.

Existing later possibilities remain recording/sample capture, richer resampling,
and plug-in/audio-input-to-sample experiments. Each needs separate scope approval;
none is a beta/v1 requirement. Standalone MIDI input planning belongs to the
pre-v1 milestone above; AU-host MIDI follows ADR 011's post-v1 boundary.

## Continuous Architectural Guardrails

- Preserve classic MOD/XM read-only compatibility, loaded-source ownership,
  exact sparse sample identities/keymaps, and accepted ADR boundaries.
- Keep AppKit/Swift orchestration, parser isolation, the CoreAudio C-mixer
  runtime, deterministic offline rendering, and isolated preview responsibilities.
- Route content mutation through `EditableDocumentEditCoordinator.applyEdit`;
  one user action creates at most one labeled Undo edit.
- Keep MIDI, Save / Save As, graphical keymap redesign, broad UI polish, and
  AUv3 behind their gates. One branch/PR owns one focused behavioral contract.
- Maintain this roadmap when milestone scope/order/gates change; keep present
  facts in `agent-current-state.md` and chronology in release notes/git. Effect
  status changes update the canonical support table. Private inputs and generated
  diagnostics remain outside git; public regressions use redistribution-safe fixtures.
