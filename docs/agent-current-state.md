# Agent Current State

This is the concise present-tense snapshot for a new development session. Read
`AGENTS.md` for permanent rules and `docs/roadmap.md` for sequencing. Load
specialized docs only for the domain being changed.

The historical VoodooTracker source is not a repository dependency or canonical
implementation authority. Current decisions come from accepted VTX ADRs,
current design documents, tests, and redistribution-safe project fixtures.

## Shipped baseline

The shipped baseline is `v0.5.0-alpha.1 — Playback & Composition Foundation
Alpha`. The universal macOS 26+ DMG was published December 26, 2026.
[GitHub release](https://github.com/syncomm/voodootrackerx/releases/tag/v0.5.0-alpha.1)
· [Release notes](release-notes/v0.5.0-alpha.1.md)

VTX remains an alpha-quality, native AppKit XM-style tracker. The VTX 1.0 goal is
a self-contained sample/instrument composition workflow, not a DAW or plug-in
host.

## Qualification policy

Full native PR qualification uses the [manual physical admission gate](native-qualification.md),
with one preapproved campaign and an exact zero-method discovery transition.
The [C16-02 workload policy](design/native-ci-workload-recommendation.md) selects
Linux checks for verified documentation, named app coverage for bounded
composition work, and full native admission and ROWSTACK1 for high-risk or
integrated changes. Weekly and explicit-SHA hosted native runs remain full
surveillance. The physical idle and cold-start obligation is **CLOSED** for the
qualified product source and physical route.
[Physical qualification](roadmap.md#physical-idle-and-cold-start-qualification)

The split Debug image verification fix closes #591. The #592 merge makes the
narrow mechanical verifier-correction procedure active and exhausts its
one-time adoption transition.
[#591](https://github.com/syncomm/voodootrackerx/issues/591)
· [#592](https://github.com/syncomm/voodootrackerx/pull/592)
· [Evidence reuse policy](design/native-ci-workload-recommendation.md#mechanical-evidence-checker-corrections)

The C3 composition and tracker input contract is CLOSED through
[#585](https://github.com/syncomm/voodootrackerx/pull/585).
The release packaging contract is admitted through
[#586](https://github.com/syncomm/voodootrackerx/pull/586). C4 candidate
qualification is CLOSED on its build inputs. The paired Linear and loaded
Amiga studies use the accepted exact signed PCM16 policy. Both native slices
passed packaged transport and host-delivery checks, and Gregory confirmed
audible playback in the packaged Apple silicon app. Gregory accepted the signed
installed distribution on physical Intel and Apple silicon on December 26, 2026.
Phase 2 release qualification is CLOSED and the backend freeze is active through
v1.0. [Phase 2 exit gate](roadmap.md#current-target--exit-gate)

## Runtime and audio

- Runtime playback uses the CoreAudio DefaultOutput Audio Unit host and the C
  mixer render core. `VTX_AUDIO_BACKEND=c_mixer` and
  `VTX_AUDIO_BACKEND=c_mixer_coreaudio` name the same path.
- The retired `av_audio` value falls back to the CoreAudio C mixer with a
  diagnostic reason; retired AVAudio runtime paths are not supported.
- Swift playback/adapter code plans module events. The C mixer renders runtime
  playback and bounded offline work.
- Normal Play with Loop off and reset-seek resolve the cold order/row before
  preparation. Reuse requires the same origin, source generation, rate and mode;
  full traversal bounds preserve later backward jumps. Stopped loaded navigation
  updates speculative intent. Unchanged editable revisions reuse their snapshot.
- Product Play prepares a new ordinary cold origin asynchronously through the
  existing bounded native channel; a compatible admitted full plan is reused.
  Pending Play is cancellable, and source/revision/intent checks reject stale
  admission. Navigation-only editable changes preserve a fresh snapshot; transport
  reset reuses the immutable row resolver. Finite batches retain musical state
  across orders and finish at the existing C-owned song/tail boundary. The
  [cold-start contract](design/ordinary-cold-start-continuation.md) uses approved
  version 2 scoped diagnostic IDs and preserves full-plan/offline IDs and source
  births. The bounded repair is CLOSED through merged #552. SONG TIME uses an
  independent asynchronous timing-only traversal after Open and editable timing
  changes; finite totals do not depend on Play or a mixer plan. Cyclic, malformed,
  guarded or absent content remains unknown. Exact live rows/ticks still use C.
- Valid song-authored Bxx cycles continue with ordinary Loop off through the same
  bounded native channel. Global volume, Hxy/H00 memory and source births carry
  across successors; zero volume does not end transport. Finite analysis retains
  cycle guards and SONG TIME remains `--:--`. A guarded cached analysis plan cannot
  install a natural-ending tail; genuine finite songs keep their end/tail and cache.
- Explicit user-pattern Loop interprets the cold selected-row suffix and later
  iterations through the existing row interpreter and semantic folds. Bounded
  terminal state and original source-birth bindings continue across immutable
  native batches; wrap preserves native cursors, envelopes and effect clocks.
  One active batch and at most one preparing/ready successor share the existing
  preparation worker. Numeric event/source IDs retain their existing meanings.
  The [bounded continuation contract](design/user-pattern-loop-continuation.md)
  is CLOSED. The larger resource design in ADR 015 remains PROPOSED. Physical
  8 GiB qualification remains untested.
- Compatible editable Loop revisions coalesce and enter at the first safe
  eligible natural boundary under measured readiness/fallback guards, retaining
  actual executed state. Native acknowledgement owns the admitted revision;
  stale candidates cannot
  install. Incompatible changes stop explicitly and require cold reload/retry.
- A real missing successor seals admission at its exact native boundary, completes
  the existing C-owned 5 ms retirement, then silences and reports planning-underrun
  Stop asynchronously. Late work is rejected. Qualified ordinary workloads have
  zero unintended underruns; this fault policy grants no dropout allowance.
- Normal full-plan, finite continuation and explicit user-Loop playback use one C sample-head
  observation for transport position, effective timing and follow presentation.
  UI timers poll that observation; they do not advance a second musical clock.
  Stop/Pause quiesce the host and capture before Core reset. Pause retains the
  captured resume row; Stop uses the existing stopped-navigation reconciliation.
  Automatic normal song-end Stop waits for the mapped native frame to reach the
  existing song-end/tail deadline. This adds no AUv3 host or audio backend.
- Finite full plans and terminal continuation batches carry existing envelope and
  fade targets through the configured post-song tail, retaining the incoming
  checkpoint and actual source/key state. Musical end, zero-tail writer order and
  C-owned clearing/completion remain unchanged. The bounded correction has local
  numeric/native/CoreAudio evidence in both modes/rates and Gregory's listening
  acceptance through merged #574. Its performance exception expired at merge.
  The integrated release candidate meets the three registered planning
  limits. The [C4 musical-study policy](design/xm-reset-output-ramp.md#bounded-musical-study-numerical-difference)
  pins exact architecture-specific PCM16 words at the enumerated coordinates,
  including the original 102 at Linear 48 kHz.
- During an uninterrupted planning pass, consecutive empty cells on each channel
  share one immutable control snapshot. Each occurrence keeps its position and
  diagnostic ordinal. The first empty cell after a writer captures the post-tick
  state. Full diagnostic inspection resolves empty-cell details from their
  coordinates. Exceptional details retain their complete recorded values.
  B9 qualifies this retained storage under #575. Whole-process retained memory
  and peak construction costs are characterized separately in C4.
- Runtime full row captures retire after semantic construction and before event
  materialization/sorting; ordinal ownership survives. Inspection callers can
  deliberately retain full captures. Construction polls cancellation within row,
  envelope and event work; traversal, some derived projections and sorting still
  have uninterrupted segments, so no absolute cancellation bound is claimed.
- Release semantics are decided once at their execution frame. Current
  whole-song backward trigger/mapping/diagnostic release annotations are an
  immediate mechanical projection of that immutable result.
- Semantic channel rows capture complete immutable controls once. Row grouping
  and history views share those snapshots; per-tick carried-instrument lookup
  uses a compact projection that preserves nil carries and final-row tail fallback.
- Cold adapter plans sort lightweight frame/tick/priority/source/identity keys
  and permute owned event storage in place. Exact payloads and stable writer
  ties survive; categories are collected during construction and sorted
  lexically. Final assembly allocates no second full-width event array.
  Large immutable note-trigger payloads are indirect, and semantic publication
  runs share category storage; neither change alters event values or PCM ownership.
- Runtime queues reuse immutable adapter-event storage through lightweight
  ordered references. Each registration has one admitted render owner.
  Inspection reads completed snapshots. Queue replacement and reset require
  host quiescence, including across pattern-loop iterations.
- Fine/extra-fine source eligibility builds one planning-only scalar pitch/cut
  index per adapted plan. Source-event identities remain generation keys;
  strict-before position lookups reuse the existing lifetime predicate without
  rescanning song-wide pitch histories. G17/G18 semantics and runtime/window
  delivery are unchanged; no index survives into a replacement plan or callback.
- Nonzero Fxx speed/BPM commands govern their own row from tick 0 through the
  shared frame plan, including runtime event application and sample-time follow.
  F00 preserves positive speed/BPM and continues finite/bounded traversal under
  the [intentional safe policy](xm-effect-support.md#intentional-f00-safe-zero-speed-policy).
  Raw cells remain intact; a later F00 cannot supersede nonzero writers. Bounded
  tests/docs codification is CLOSED through merged #572.
- Regular `1xx`/`2xx` directional memory is admitted by executed nonzero ticks.
  Effective speed-1 rows neither seed nor replace it; `100`/`200` replay only
  admitted history. Linear and Amiga `1xx`/`2xx` share this admission rule.
- G27 Amiga `1xx` subtracts `16 * resolved parameter` per nonzero tick; `100`
  replays independent upward memory without restarting a source. G30B adds native
  UInt16 storage and the signed upward minimum of 1 (VTX period 4). Downward
  slides have a distinct signed-threshold rule and continue beyond that threshold.
- G25 Linear `0xy` in-range tick ordering is closed. Ordinary tick zero uses base pitch;
  later ticks select `[base,x,y][(effectiveSpeed - tick) % 3]` using command-row
  Fxx timing. `000` is inert with no parameter memory; pitch updates retain the
  source generation/cursor. G30A owns conversion precision; G30B's bounded inverse
  projection gives B-7 `037` periods 1540/1540. The base phase remains unprojected;
  an X/Y phase projects even when its selected nibble is zero.
- Retained-source arpeggio row handoff restores canonical pitch before the next
  row's writer. Pure volume-column Bx output is held through the first arpeggio
  tick zero; subsequent phases and blank/000 exits use canonical pitch. Incoming
  arpeggio/fine writers subsume the prior exit across delivery/history consumers,
  retaining its raw diagnostic evidence.
- Instrument autovibrato now composes one independent canonical-tick delta after
  each ordered ordinary native pitch intent, with folded births and causal blank-tick
  delivery through the existing C step protocol. Playback-only metadata interpretation,
  symmetric rounding, bounded sweep/release and retained-source bounds follow the
  [approved VTX policies](design/xm-final-pitch-publication.md). The bounded G32
  contract is closed by maintainer acceptance; its approved intentional reference
  differences remain explicit.
- G02 new-source onset uses an independent C voice multiplier from zero to the
  existing target over 240 output frames at 48 kHz / 220 at 44.1 kHz. Source
  timing/cursor and final targets remain independent, including silent/zero-step
  births and window continuation. Its bounded contract is closed after passing
  CI and Gregory's independent listening acceptance. G03 song retirement now
  uses the same C-owned 5 ms interval with current-value `1-k/N` output, one
  deadline per displaced generation and retained physical pitch/cursor. Its bounded
  contract is closed after [PR #510](https://github.com/syncomm/voodootrackerx/pull/510),
  green CI and Gregory's listening acceptance. G21's bounded offline E9/Rxy
  retirement uses this same native policy. Slot-order rounding and fused
  retirement-gain arithmetic account for the bounded
  [musical-study residuals](design/xm-reset-output-ramp.md#bounded-musical-study-numerical-difference).
  The [onset contract](design/xm-reset-output-ramp.md#g02-new-source-onset)
  retains its exact source and frame requirements.
- G05 represented XM song sources join the single C-owned final mono/L/R
  authority at valid birth, including zero initial gain; previously plain sources
  receive sparse changed targets under existing ordinary tick-length/quick 5 ms
  policies. The bounded final-output admission contract is closed after merged
  [PR #512](https://github.com/syncomm/voodootrackerx/pull/512), green native arm64
  CI and Gregory's October 27, 2026 bounded musical-listening acceptance.
  G02/G03/G04, G32 physical IDs/order, exact source/keymap identity and generic
  non-XM/editor-preview ramp policy remain protected.
- G26 Amiga `0xy` is closed for in-range quantized pitches. It reuses G25's
  phase selector and the existing Amiga note/finetune lookup and sample-step
  conversion. Tuning, relative-note/octave crossings, effective Fxx speed,
  retained/released sources and both-rate delivery are pinned. Paired Release
  planning/cache checks and startup attribution pass. The registered C4
  First Play API median passes the 1 s limit. `000` remains inert. G30B closes bounded
  extreme projection; bounded modulation interactions are closed under G39,
  without a universal Amiga pitch-parity claim.
- G30B ordinary mapped-note admission uses UInt8 note-plus-relative arithmetic:
  1...119 starts PCM with lookup pitch, 0 starts PCM retaining current/base pitch,
  and 120...255 refuses source replacement. Exact raw-note routing precedes pitch
  admission. Refusal preserves generation/cursor/pitch and latent tone state while
  independently applying proven instrument resets to the retained source. Explicit
  instruments restore the sounding cache before later volume/pan writers; immediate
  note-only refusal does not reset. EDx classifies and resets at actual dispatch.
  Cold effective-zero PCM receives an existing explicit zero-step update before
  its first rendered frame. No C DSP or callback change is involved.
- G30B Amiga ordinary lookup spans VTX periods 88...116096. Shared native-word
  slide arithmetic and direction-specific tone comparisons preserve in-range
  units, timing and memory; zero-speed tone execution can still clamp a crossed
  target. Arpeggio projection and Amiga vibrato UInt16 wrap remain distinct
  policies. G30A supplies downstream quantization/conversion unchanged. The
  combined bounded G30 contract is closed; broader pitch interactions remain open.
- Cold Amiga E10/X10 apply the upward signed minimum to owned current pitch
  even with zero amount and no memory provenance. Completed/empty semantic
  owners clamp without fine-pitch PCM publication; unowned channels stay absent.
  Cold Amiga 100 applies the same signed-negative clamp on its first nonzero
  tick without seeding memory. Both-rate combined G30 verification covers these
  consumers; G31 remains separate.
- G19 E90 is a special row-entry source trigger at cursor zero, with no interval
  memory. Instrumentless rows carry volume, pan, envelopes, release/fadeout and
  effect memory; explicit instruments resolve the exact note map and reset once
  before same-cell overrides. NOTE_OFF suppresses the start. Cold/unavailable
  routes create no source; completed sources can restart from retained identity.
  Nonzero E9 and Rxy retain their separate contracts; mixer ramps are unchanged.
- Rxy G20–G22 is closed: independent zero-initialized mode/speed bytes and a
  persistent channel counter survive source absence and order/loop transitions.
  Each eligible invocation increments the counter; reaching the interval resets
  it and executes. Interval zero executes every invocation. Volume-column
  tick-zero gating follows the pinned FT2 dispatch; memory always resolves.
  R restarts the exact retained route at cursor zero while carrying envelope,
  release/fadeout and effect state. Instrument triggers reset the counter,
  preserving nibble memory; note-only starts and E90 preserve it.
  Initialized source-less channels retain semantic volume changes. Only the
  fully uninitialized bookkeeping mutation is excluded as C: the first
  note+instrument resets it before observable output. Exact integer volume
  modes cover all inputs 0...64; mode 6 sums
  separately truncated `v/2 + v/8 + v/16`, correcting 32→22. G20 memory and
  G21 execution/carry semantics are unchanged.
- G21 offline E9/Rxy outgoing-source retirement is CLOSED for its bounded
  post-merge contract. All offline delivery paths use the existing native 5 ms
  retirement of the exact outgoing generation, preserving its continued cursor,
  held pitch, reached onset and immutable deadline across overlapping tails and
  window checkpoints. New generations keep their original birth frame and onset.
  Both modes/rates, actual CoreAudio PCM16 comparisons and unchanged no-E9/R
  controls qualify this delivery contract. The
  [musical-study PCM16 policy](design/xm-reset-output-ramp.md#bounded-musical-study-numerical-difference)
  applies to the named runtime/offline comparisons. See the
  [G21 contract](design/xm-reset-output-ramp.md#g21-offline-e9r-outgoing-source-retirement).
- G23 instrument-only `ED1...EDF` selects the valid carried instrument at row
  entry, then dispatches the retained note through its exact map at tick x.
  Represented routes start one new cursor-zero generation per eligible dispatch
  and reset defaults, envelopes, key/fadeout and permitted modulation phases then. Empty routes
  retire the old source without PCM; cold channels invent no retained note.
  Explicit column volume/pan setters follow the delayed reset; ordinary slides
  keep their nonzero ticks and fine/Ax tick-zero writers are skipped. Out-of-row
  delays keep the owner without a delayed reset/start; instrument-only ED0
  resets immediately without restarting on fresh entry; G35 held local-zero
  dispatch restarts the retained note. Rxy and mixer ramps retain their own contracts.
- G24 note97/raw `K00` selects the carried owner, releases once, restores
  admitted cached defaults, then applies volume/pan writers. Raw K00 suppresses
  ordinary starts and skips instrument reset; note97+K00 is one release.
  Source/cache/envelope ownership and cursor stay unchanged. Nonzero Kxx uses
  the low five bits after that tick's column writer: K21 releases at tick 1,
  all seven nonliteral masked-zero aliases stay inert at fresh and held phases,
  and out-of-row releases are omitted while
  ordinary row-entry resets remain. Cold releases carry key/fadeout into later
  note-only consumers without a source; channel finalization runs once per tick.
  The bounded G24 contract, both-rate canonical-host delivery and startup
  attribution gates are closed. The overall product ≤1 s startup target remains
  outstanding; G24 does not change startup architecture.
- Bare note97+EDx with zero instrument/volume bytes releases at its eligible
  local tick under the approved pure-release policy. ED0 includes fresh and held
  local zero; out-of-speed requests never dispatch. Existing release clocks and
  source/cursor identity continue without reset or re-key. The accepted bounded
  pure-release contract is CLOSED. Ordinary note97 without EDx now publishes its
  accepted final scalar to the retained sounding event through the existing
  writer/output path. Its bounded publication contract is CLOSED. The precedence
  decorated ED contract also composes eligible release → sounding cached defaults
  → authored setters, skipping fine-volume commands while preserving legal slides
  and note97 pitch/memory eligibility. No reset/re-key occurs. Its bounded contract
  is CLOSED and accepted through merged #570. The precedence parent stays
  PARTIAL for unavailable historical EE2 input provenance and integrated
  cross-family qualification, owned by Gregory with Codex execution under a
  separate contract. Masked-zero Kxx Policy A is accepted through merged #571;
  the separate F00 bounded codification and its acceptance gates are stated above.
  Admitted raw K00 releases once at entry without held repetition; later
  no-envelope slides can recover volume. See
  [the intentional masked-zero policy](design/xm-volume-ownership.md#intentional-masked-zero-kxx-and-raw-k00-held-policy) and
  [decorated release ownership](design/xm-volume-ownership.md#decorated-delayed-key-off).
- Ordinary volume-column `6x/7x` slides update base/output on nonzero ticks of
  the effective Fxx row speed, including silent channel state. Speed 1 has no
  slide; zero amounts restore output without memory. Fine `8x/9x` stay at tick
  zero, and A/5/6 retain their independent memory and writer order.
- Volume-column `Dx/Ex` move stored pan on nonzero ticks of that same effective
  row speed, including silent state. `D0` forces zero; `E0` preserves pan without
  memory or reconversion. G09 feeds current stored pan to the existing envelope
  and final-L/R targets; Cx mapping, Pxy and static pan law remain separate.
- Volume-column `Cx` sets stored pan to `16 * nibble` at tick zero: C8 is 128
  and CF is 240. Header/Cx/8xx precedence, G09 and G06/G07 remain intact;
  header/8xx conversion and preview are unchanged. Qualified G40 corrects only
  the opt-in FT2 coefficient law.
- XM envelope/release targets and integer fadeout consume that same tick plan
  in runtime and offline rendering. One C final-L/R state interpolates ordinary
  targets over the current tick and carries in-flight window progress.
  Direct and carried volume factors use signed Q8 slopes with exact point
  reassignment under the bounded G31 contract. Pan uses independently verified
  normal-domain signed Q8 and playback-only endpoint limiting to 63; raw point
  64 survives writer/reopen. G06's bounded, non-wrapping output remains unchanged
  in both profiles; the extreme native byte-wrap witness remains an intentional
  known difference under the [bounded pan policy](design/xm-reset-output-ramp.md#bounded-normal-domain-pan-envelope-q8).
  Volume-Lxx now qualifies exact loop ends immediately and preserves past-end
  traversal through the existing segment state, accepted in PR #538 with its
  contract-specific performance exception. The cold contract accepted in #539
  retains zero before the first point without delaying source birth.
  [Warm volume reset](design/xm-reset-output-ramp.md#intentional-warm-volume-reset)
  intentionally adopts the first represented value and clears the old slope;
  note-only segment carry remains separate. That policy is CLOSED through #564.
  [Before-first volume Lxx](design/xm-reset-output-ramp.md#intentional-before-first-volume-lxx)
  intentionally holds the first value and reaches its authored point/slope.
  Its bounded codification is CLOSED through merged #565. The
  [roadmap](roadmap.md#current-target--exit-gate) owns release qualification.
  Non-retriggering resets use a 5 ms transition from current audible output
  through that same state. Ordinary instrument-only cells restore the last
  selected declared header's cached volume/pan and reset channel semantics;
  a live source receives the reset without retriggering.
  Carried instrument memory stays separate from the sounding sample. Declared
  empty slots retain source-only defaults/tuning and silent channel clocks, with
  no fabricated sample or voice. Ordinary note-only cells resolve the carried
  instrument's exact keymap, restart represented sources, and carry tracker
  volume/pan, envelope/release state and modulation memory across either route.
  G06 consumes the existing pan segment through that same final-L/R target;
  neutral envelopes preserve static audio. Lxx positions that pan clock when the
  sounding instrument's raw volume-sustain flag is set, including disabled volume
  envelopes. The bounded G07 Lxx panning-envelope positioning contract is closed
  with automated controls and maintainer-reported Xcode/listening acceptance.
  The [logical pan release policy](design/xm-reset-output-ramp.md#intentional-logical-pan-sustain-release)
  preserves sustain on release and resumes its tail next tick. The bounded
  intentional difference is accepted through merged #563. Broader onset/output
  obligations stay open.
- Offline C-mixer render/export is the deterministic comparison context. Runtime
  capture and smoke checks validate the app host and delivery path; they do not
  create a second playback authority.
- Parent `4xy`/`6xy` execute channel-local memory and phase updates across exact
  empty sample routes without a voice. Later playable `400`/`600` consume that
  state; prior-E4 instrument resets and note-only carry remain intact. Public
  Linear/Amiga and both-rate regressions pin this prerequisite.
- Volume-column Ax/Bx reuse the same 4xy/6xy vibrato memory and pitch engine.
  Ax writes speed at tick zero; Bx writes depth and executes on nonzero ticks,
  before any same-tick 4xy/6xy execution. G10's bounded Linear/Amiga contract
  is closed, including silent routes and runtime/window carry. Broader pitch
  interactions, onset, instrument autovibrato and final pan law remain separate.
- Song gain consumes channel/output volume once with global volume. Sample
  headers initialize/restore cached defaults without another song multiplier.
  Exact mapped represented PCM remains a valid source at header volume 0;
  zero initializes/restores silent channel state without invalidating the route.
  Empty/unrepresented routes remain source-less. Direct editor preview retains
  its existing availability and header/headroom policy.
- Supported same-cell note+instrument tone portamento restores the retained
  sounding-header volume/pan, restarts its enabled envelopes, restores key-on
  and full fadeout, then applies explicit writers. Sounding metadata, generation and
  cursor stay retained; carried instrument and target pitch are independent.
  This covers 3xx/5xy/volume Fx in both modes. G28 Amiga 5xy composes existing
  3xx progression with the shared A/5/6 writer; Fx stores its nibble << 4 in
  shared tone-speed memory. Cold 500 and F0 reuse their established zero/replay rules.
- Tone targets are latent channel state. Ordinary mapped triggers replace the
  sounding source without clearing the target or tone speed; existing note-only
  carry and explicit-instrument default/reset rules remain intact. Later 300 can
  resume on the new generation. Explicit 3xx/5xy/Fx
  notes replace the target and latch a channel-owned period direction. Equality
  installs no direction; unrelated pitch/source changes preserve it. Later
  300/500/F0 consumes that latch. An executed target clamp leaves the
  higher-period direction latched; implicit zero speed can clamp a crossed
  target without creating speed memory. G29 pitch writers preserve this state.
- Cold supported note+instrument tone portamento restores volume 0/pan 128
  without a source/header cache. Instrument, neutral target and speed still carry;
  explicit writers follow. Later ordinary note-only starts its exact mapped source
  while carrying tracker volume/pan and clocks. Declared empty headers retain
  their own defaults; completed/released retained-source reset stays distinct.
- Gxx fresh notes capture the global volume visible at their channel turn;
  later same-tick writers do not backfill earlier birth/held targets. Real later
  volume publications compare against the source generation's held target,
  including repeated C40/Gxx and G00 repair. Whole/window/runtime delivery uses
  the same causal events; plain holds and envelope tick refresh remain distinct.
- Nonzero Hxy mutates one song-global volume on ticks `1..<effectiveSpeed` in
  channel order. Explicit channel-turn gain targets can differ and plain targets
  remain held until a volume publication. Volume envelopes/release refresh each
  tick; later notes inherit final canonical state. Runtime/offline/window paths
  share these targets. G12 remains authoritative for resolved Hxy/H00.
  G13 H00 effect-memory replay is closed: independent channel-local whole-byte
  memory, established only by executed nonzero ticks. Cold H00 is a true no-op;
  FT2's zero-memory target-refresh artifact is intentionally not emulated.
- Global-volume target projection carries only output volume beside immutable
  row references, materializing complete diagnostic controls only for a target
  publication. This temporary plan-local representation preserves Gxx/Hxy
  channel-turn visibility, source-generation held gains and all G12/G13 semantics;
  canonical channel-state/snapshot width and runtime delivery are unchanged.
- Cold A00 executes a compatibility-supported zero slide on nonzero ticks,
  restoring output from current base volume through causal local publication.
  It creates no Axy/5xy/6xy memory provenance and preserves tremolo/E7 state;
  seeded replay and the distinct cold-H00 no-op policy remain intact.
- Cold 600 retains its zero-slide base-to-output assignment on nonzero ticks
  and declares local publication even when base/output are unchanged. The
  current source's held target refreshes if stale; equal targets deduplicate.
  Slide memory stays absent and vibrato is preserved.
- G15 cold Linear 500 executes the zero-slide volume half on nonzero ticks
  independently of tone target/speed availability. It restores current base to
  output and refreshes a differing held source target without creating memory,
  retriggering or changing tone admission. G28 reuses this same volume half
  for Amiga; conversion/range policy and broader pitch interactions stay separate.
- G16 EAx/EBx execute once at tick zero with independent per-channel up/down
  memories. Seeded EA0/EB0 replay their own amount; cold forms restore output
  from base and publish a differing held target without creating memory
  provenance. Clamps, silent routes and trigger/order carry preserve those
  memories. Cold H00 remains intentionally inert; A00/500/600 stay unchanged.
- G17 Linear E1x/E2x own independent per-channel directional fine-pitch memories.
  Seeded E10/E20 replay once at tick zero. Cold forms leave canonical pitch
  unchanged and restore a differing held output from it without provenance.
  Converged targets deduplicate; uninitialized and completed sources receive no
  step publication or new voice. FT2's source-less cold-E10 0→1 clamp artifact
  is intentionally omitted. G29 extends these same stores to Amiga.
- G18 Linear X1x/X2x own independent per-channel directional extra-fine memories,
  separate from E1/E2 and regular/tone/modulation state. Seeded X10/X20 replay
  once at tick zero. Cold forms perform zero arithmetic and restore meaningful
  canonical pitch to held output without provenance. Converged targets deduplicate;
  empty/completed routes cannot receive C step writes or a new voice. Uninitialized
  pitch stays absent, intentionally omitting FT2's cold-X10 0→1 clamp artifact.
  Parent units/ranges remain unchanged; G29 shares these stores with Amiga.
- G29 in-range Amiga E1x/E2x and X1x/X2x execute at tick zero through the
  existing fine/extra-fine memories: fine uses ±16 times the resolved nibble,
  extra-fine ±4, in VTX's 4x period domain. Same-cell forms fold into one
  ordinary trigger; no-note forms retain source/cursor and silent semantic
  ownership. Same-cell E5 uses `16 * nibble - 128` through the existing exact
  mapped note lookup, preserving relative note and ordinary defaults/reset.
  No-note E5 is inert with no memory or later-trigger retune. All five writers
  preserve latent tone target/direction/speed. Both-rate whole/window/core/host
  checks and reference audio pass with known onset/interpolation residuals.
  G30B closes bounded range/minimum separately; universal Amiga parity remains open.
- G30A closes valid-domain Linear finetune quantization and shared reference-step
  conversion: `7680 - 64*(effectiveNote-1) - 4*floor(finetune/8)` and a Q16
  sample step converted exactly to Double. Existing pitch consumers share that
  adapter authority at 44.1/48 kHz, with zero sustained cursor drift. Source
  admission, carried periods, signed arithmetic, extreme target/direction and
  arpeggio projection are owned by G30B above and verified together under the
  closed bounded G30 contract. C DSP, onset,
  interpolation rounding and generic 32-frame ramps remain separate from G03
  song retirement.
- G33 Pxy now uses the native adapter's ordered nonzero-tick pan writer and own
  channel byte, feeding the existing G06/G07 and final-output path. Speed 1 does
  not admit memory; pan-only commands preserve held global gain. The bounded
  contract is CLOSED after accepted [PR #514](https://github.com/syncomm/voodootrackerx/pull/514).
  G40/cold/pan-clock boundaries and legacy-engine cleanup remain separate.
- G34 Txy is CLOSED under accepted
  [PR #515](https://github.com/syncomm/voodootrackerx/pull/515): independent
  nonzero-tick memory/counter state alternates held output through the existing
  quick final mono/L/R target while preserving base volume and source cursor.
  The C4 host/offline policy and G40 pan law have separate bounded scopes.
  Planning and RSS work beyond the candidate characterization stays open.
- Bounded offline source admission is CLOSED: capacity-selected frame
  checkpoints reuse one native mixer and preserve source-array order, complete
  continuations and logical generation ownership. Same-frame physical stops
  free capacity before an atomic 256-source group; a concurrent 257-source group
  fails visibly. The 256/4096 native limits and 8 MiB selector budget remain.
  High variable process RSS remains unresolved despite measured reusable VM
  pages, owned by the post-G41 planning/memory audit.
- G35 ordinary EEx is CLOSED for the bounded post-merge contract: last-channel
  delay (including EE0 cancellation) holds `(x+1)*S` actual ticks at effective
  same-row Fxx speed/BPM. Cells and fine/reset entry execute once; later elapsed
  ticks use nonzero dispatch, including wrapped local zero. Envelopes, release,
  G32 composition, T11 and pitch clocks continue; ED/E9/R create real cursor-zero
  generations at eligible dispatches. Both-mode/rate chronology, bounded delivery,
  protected no-EEx identities and actual-host frames are qualified. Bounded local
  EEx+B/D/E6 pending-position precedence is implemented under G38A below;
  G38B defines the bounded pattern-local and safe traversal policy. G21 retirement
  and the accepted musical-study PCM16 policy have separate bounded contracts.
  The [closure matrix](ft2-xm-closure-matrix.md) tracks differences beyond those scopes.
- G36 E3x is CLOSED for the [bounded post-merge tone-output contract](design/xm-final-pitch-publication.md#g36-e3x-tone-output-glissando).
  Gregory accepted the eight-WAV listening study and merged
  [PR #521](https://github.com/syncomm/voodootrackerx/pull/521).
  E30 disables and every nonzero nibble enables a persistent per-channel control.
  Actual 3xx/300, 5xy and volume Fx invocations project audible output onto the
  established Linear/Amiga note/finetune grid after continuous movement/clamping.
  Period, target, direction, speed and source generation/cursor remain unchanged;
  E30 holds the last output until the next pitch writer. Semantic base and audible
  output stay distinct through G32 composition. Both-rate reference and host/offline
  qualification preserves no-E3x controls and existing native capacity. Direct
  cold selected-range plans ignore earlier controls. Product live selected-order
  starts resolve their selected cold origin before preparation under the
  [#516 contract](design/user-pattern-loop-continuation.md).
  The [closure matrix](ft2-xm-closure-matrix.md) records the bounded G40 and
  G41 closures and the integrated audit disposition.
- G38A is CLOSED for bounded channel-ordered B/D/local-E6 pending-row writes,
  per-channel local loop counters, short-pattern D00...D63 reset, and EE-held
  pending-position skips without another timing/planning owner. Both-mode/rate
  reference, source/frame, whole/window/stream and optimized actual-host checks
  qualify the slice; protected JSON/PCM and paired Release guardrails pass.
- G38B closes the bounded G38 composition/traversal contract: each pattern uses
  its own executed E60 anchor or implicit row 0 and independent channel counters;
  natural advancement enters row 0. FT2's inherited numeric anchors/counters and
  stale entry rows are intentional compatibility differences. G38A ordered
  B/D/E6/EE precedence and finite guards remain qualified. Invalid B/BCD,
  extended decimal D64...D99 and one-pass song-end behavior retain their safe
  documented scope; long patterns remain supported. See
  [the boundary policy](xm-effect-support.md#bounded-g38b-pattern-local-loop-and-traversal-policy).
  G37 cold live entry is CLOSED for the bounded
  [#516 contract](design/user-pattern-loop-continuation.md), preserving G38B's
  current-pattern anchor/counters and implicit row 0.
- G39A is CLOSED for the qualified bounded post-merge ramp-tremolo phase
  contract: every invocation consumes canonical vibrato phase, including Bx
  history, ordered Bx/4xy/6xy and within-row Bx/7xy crossings through EEx.
  Legacy diagnostic snapshots, pitch/source identity, G05/G21 output ownership
  and the 96 G38B protected pairs remain exact. Gregory accepted all seven
  listening files.
- G39B is CLOSED for bounded Linear 4xy/6xy/Bx native-word output. Only temporary
  modulation output wraps; canonical base/portamento, shared phase/memory/order,
  G30 conversion, G32 publication, Amiga and source ownership remain unchanged.
  Both-rate native periods/steps/frames, source/cursor and actual optimized
  CoreAudio qualify the slice. All 600 unaffected inherited WAV/full-JSON pairs
  remain exact; eight named Linear range-target artifacts have reference-qualified
  changes, with original snapshots preserved. Full suites and paired Release
  guardrails pass. Gregory reports no obvious anomaly in the audible studies.
  Low-note listening was non-discriminating; native period/step, waveform and
  host proofs qualify those cases.
  [Bounded G39 in-song interactions are CLOSED](ft2-xm-closure-matrix.md#g39-phase-consumption-and-remaining-range):
  merged-source six-family acceptance and native arm64 CI qualify the contract.
  G40/G41 and #516 have their own recorded qualification scopes.
- G39D closes bounded Bx + 3xx/5xy dispatch and ordered physical delivery.
  Bx runs before tone on each real nonzero tick; final tone output owns the G32
  physical ordinary-intent latch on later automatic-only ticks. Both causal
  requests, semantic publication, source/cursor and unrelated ordering remain
  independent. Both-mode/rate native/host/partition and protected-output gates
  qualify the slice and the bounded parent G39 in-song contract.
- Merged bounded G39E Bx + nonzero E9 preserves source-stable
  raw birth supersession and newborn pitch ownership with frozen diagnostics.
  Its [historical planning exception](ft2-xm-closure-matrix.md#g39e-bxe9-and-scoped-planning-exception)
  remains specific to that frozen repair. Merged G39F preserves Bx on audible
  released sources and per-tick ramp-tremolo projection.
- G39C isolates event assembly after adaptation, removing the registered
  Bx+303 and held-traversal Debug prewarm stack-guard crash without changing
  the worker stack policy or effect semantics. Measured x86_64 Debug vibrato-entry
  headroom rises from 9,032 to 133,752 bytes; this is not native arm64 proof.
  Real canonical Debug host controls and all 608 accepted WAV/full-JSON targets
  pass. Matched planning / First Play / heavy planning p50 values are
  969.629 / 970.875 / 2126.769 ms, within unchanged 972 / 1000 / 2333-ms gates.
  The planning margin is 2.371 ms and high-tail samples remain; no guaranteed
  sub-second operation is claimed. The bounded G39 in-song contract is CLOSED
  after merged-source acceptance and successful native arm64 CI, including the
  actual canonical Debug prewarm regression. The roadmap owns the post-song
  tail and integrated G41 boundaries.
- G40's bounded opt-in FT2 static pan law is CLOSED through merged
  [PR #533](https://github.com/syncomm/voodootrackerx/pull/533). FT2 final evaluation recovers all 256
  header/8xx bytes and the 16 Cx positions for the C-owned immutable Q16 table,
  including byte 255's nonzero left coefficient. FT2 scale remains 0.3125;
  VTX linear/unity runtime, preview and WAV/M4A defaults are unchanged.
  The protected partition is 360 exact VTX WAV/full-JSON pairs plus 248
  explicitly accounted FT2 coefficient/audio-diagnostic changes, with semantic
  fields and original expectations preserved. Full Xcode Debug, SwiftPM
  Debug/Release, optimized app build and original paired median gates pass.
  See the [bounded qualification](ft2-xm-closure-matrix.md#g40-bounded-opt-in-ft2-static-pan-law).
  G06/G07 retain their intentional extreme output-wrap and logical
  sustain/release differences. The [native admission suite](native-qualification.md)
  uses a separate optimized test build for coverage that needs DEBUG hooks.
- G41's bounded integrated in-song sample lifecycle is CLOSED without a
  production change. Offset admission/memory/refused retirement (G41B) and shared
  C cursor/Swift continuation (G41C) compose with natural completion, E90/E9/Rxy,
  delayed/held births, exact routing and selected/sounding ownership. Period `2L`,
  upper turn `loopEnd`, reads capped at `loopEnd-1`, valid one-frame loops and
  exclusive new-offset admission remain unchanged. The
  [integrated evidence and limits](ft2-xm-closure-matrix.md#g41-integrated-sample-lifecycle)
  distinguish fresh conformance probes from 56 historical-only controls and
  historical performance/host evidence. Broader runtime/offline parity remains
  open outside the qualified release scope.
- Editor audition uses a persistent preview stream isolated from song playback.
  Audible release and replacement use a bounded 2 ms stereo transition.
  The next note attacks in the first eligible callback. Context invalidation
  drops pending previews and transitions.

Use `docs/audio-comparison.md` for reference-render work,
`docs/playback-trace.md` for runtime traces/captures, and
`docs/xm-effect-support.md` for the canonical effect-support table.

## Document and persistence boundary

- Opened MOD and XM files are read-only sources. MOD opens for metadata
  inspection. Supported XM files also provide song playback and audio export.
  Source ownership stays with the loaded file. Editable copies follow ADR 014.
- Blank documents and editable copies are value-owned. Tracker entry and
  clearing, pattern/order operations, Clear Song Data and instrument/sample
  edits use `EditableDocumentEditCoordinator.applyEdit` and share one 20-level
  Undo history. Rejected and unchanged requests leave the content revision and
  history intact. Active editable Loop accepts tracker cell edits in its playing
  pattern while Edit mode is on. Stop retains their history for stopped-only
  Undo and Redo. See [ADR 010](decisions/010-whole-document-edit-undo.md).
- [ADR 014](decisions/014-loaded-xm-editable-copy-planning.md) owns loaded-XM
  editable-copy planning. Its results are `exact`,
  Profile-v1 `normalized`, or `unavailable`. Exact and approved normalized plans
  create untitled documents; the loaded source remains read-only and untouched.
  Required empty headers with nonzero volume, pan or tuning are unavailable for
  copying because the editable writer cannot preserve those playback semantics.
  Proven inert cosmetic/trailing cases remain normalized.
  A normalized later export may differ structurally. Amiga frequency mode is
  never silently converted to Linear.
- Save and Save As are disabled. `File > Export XM...` is the persistence
  boundary for the supported editable subset; exported files reopen as loaded,
  read-only modules.
- `File > Export Audio` provides non-mutating whole-song 48 kHz Float32 WAV and
  fixed 192 kbps AAC/M4A export for stopped loaded or editable documents. WAV is
  the high-quality/diagnostic format; M4A is the sharing format. Export uses the
  windowed offline C-mixer path, writes only to the selected destination, and
  keeps source ownership and Save state unchanged.

See [ADR 012](decisions/012-from-scratch-instrument-sample-composition-model.md)
for the editable composition model and
[ADR 014](decisions/014-loaded-xm-editable-copy-planning.md) for copy admission
and normalization details.

## Sample and keymap lifecycle

- When an instrument has routing, its canonical XM keymap is exactly 96 notes
  from C-0 at index `0` through B-7 at index `95`, and every entry retains its
  exact Sxx identity. A nil map is honest routing absence, not implicit S01.
- Represented and canonical empty S01...S16 identities are stable. Sparse
  identity and routing survive the supported Export XM/reopen and editable-copy
  paths without compaction, fabricated PCM, or fallback redirection.
- Clear removes the exact represented selection in place; SINE or LOAD can
  repopulate that destination. Duplicate appends at the next tail identity.
  Move and Swap transform sample identity, all keymap references, and selection
  together. Successful operations are exact single-edit Undo/Redo transactions.
- Only neutral first-S01 population establishes an all-S01 map when routing was
  absent. Other population, replacement, clear, and duplicate operations
  preserve the existing map.
- The Instrument Editor's manual `MAP RANGE…` action is the current explicit
  assignment surface. The visible ownership strip is only a projection of the
  canonical map; graphical selection/painting is not implemented.
- Instrument Editor/tracker audition, song playback and product audio export
  resolve instrument + note through the exact keymap. Ordinary explicit notes,
  tone targets, note-only, E90 and retained-source restart request strict routing;
  nil maps create no new PCM source. Ordinary instrument-only cells restore
  cached defaults without selecting a sample; nonzero instrument-only EDx uses
  the strict retained-note path. Selected sample remains editing focus; Sample
  Editor audition alone resolves that represented selection directly. Both
  preview routes retain positive-header availability, distinct from song
  represented-PCM eligibility.
- Exact mapped declared-empty ordinary ED0/in-row EDx cuts the prior source at
  dispatch and applies the header/default/reset state without new PCM or fallback.
  Represented PCM with header volume zero is a different source condition;
  ordinary note+instrument ED0/in-row EDx restores the selected header volume
  at dispatch before an explicit column volume setter. Song gain consumes it
  once, including quiet/zero headers; note-only volume carry stays separate.
- Noncanonical short/partial loaded XM headers can retain PCM with nil maps.
  Ordinary routing now refuses that unavailable route without normalizing the
  input or acquiring a mapped-empty cut of a prior voice. The bounded ordinary
  [Policy B correction](xm-effect-support.md#absent-keymap-compatibility-gap) is
  CLOSED through merged #559. Approved routing requires the exact map in this
  case. The bounded `VTX-J-002` Clear Song Data admission contract is CLOSED.
  A retained nil-map/PCM instrument blocks the whole loaded bridge at availability,
  confirmation and factory boundaries. Exact sparse palettes and retained neutral
  instruments remain supported. The bounded `VTX-XM-WRITER-NILMAP1` writer
  serialization safety contract is CLOSED through merged #561. Independent
  nil-map/PCM inputs receive a typed instrument-specific
  preflight refusal before atomic export. Neutral sampleless nil maps and exact
  dense/sparse output remain supported under the
  [writer serialization contract](design/editable-document-save-export-model.md#export-xm).
- Sample import accepts the currently supported WAV/WAVE, AIFF/AIF, AIFC, and
  native FLAC subset through one validation/decode/normalization path. A
  successful import owns canonical mono 16-bit PCM in the document, retains no
  source path, revalidates asynchronous state, and commits once through
  `applyEdit`.
- Current stopped-editable metadata includes instrument name and selected-sample
  panning, volume, relative note, and finetune. Preserved envelope/autovibrato
  controls remain read-only; preserved autovibrato metadata now drives playback.

## Editor and transport boundaries

- The tracker highlight row is static; the gutter and pattern body share the
  viewport slot model and rendered row geometry.
- The [XM effect field](tracker-behavior-spec.md#effect-column-display) uses
  `0`–`9`, `A`–`F`, `G/H/K/L/P/R/T/X`, or `?` with the original parameter.
  The empty `00/00` field displays `...`.
- For stopped editable documents, `BlankTrackerDocument.currentPosition` and
  `currentPatternIndex` are the song/order navigation authority shared by the
  main window and Song / Order editor. Empty allocated patterns remain visible
  and selectable.
- Pattern-bank viewing is distinct from order assignment. Normal Play follows
  the selected order, Play Current Pattern follows the viewed pattern, and live
  POS/PTN follow is transient rather than an editable document mutation.
- The control panel shows authored starting Speed and BPM while stopped.
  Stopped editable documents can change either field in the shared Undo
  history. During playback the fields show the effective timing from the
  current playback head, including timing changes at a repeated row coordinate.
  Pending Play shows starting values. Stop restores the current source's
  starting values. See the [timing control behavior](tracker-behavior-spec.md#speed-and-bpm).
- Note entry writes the selected instrument. Key-off and field clearing work.
  On `main`, EDIT accepts instrument and volume bytes, effect commands and
  effect parameters in stopped editable patterns and the installed editable
  Loop pattern. Two-digit fields show a draft until a valid second digit
  completes the entry.
  Each changed field uses canonical Undo and, in editable Loop, the existing
  pattern refresh. Instrument references to unpopulated slots retain their
  numbers and export with empty XM headers. The published `v0.5.0-alpha.1`
  DMG predates direct field entry. [#590](https://github.com/syncomm/voodootrackerx/pull/590)
- Cursor navigation and display-text selection work. Structured pattern
  clipboard actions remain disabled. Existing-pattern length adjustment
  remains planned.
- The tracker admits musical text keys without Command, Control, Option or
  Function modifiers. Modified shortcuts retain AppKit routing. The admitted
  physical key releases its exact preview generation across modifier changes.
- Pattern New/Duplicate/Clear/assignment and order Insert/Delete/Duplicate/Move/
  PTN-step work. Shipped content actions share the [ADR 010](decisions/010-whole-document-edit-undo.md)
  history through #581. Editable Loop cell edits publish the changed pattern through
  the existing refresh channel. The current pass retains its source until an
  eligible boundary, newer requests coalesce, and Stop cancels pending refresh.
- Meaningful editable work is confirmed before New or Open replacement. Clear
  Song Data is stopped-only, confirmed, and undoable. WAV and M4A export share a
  re-entry gate.

## Diagnostic tooling

- Diagnostic-tool consolidation is complete. The package-authoritative
  `tools/vtx_diag` surface has exactly six command families: `audio_compare`,
  `reference_triage`, `effect_coverage`, `residual_scan`, `runtime_trace`, and
  `corpus_map`.
- Migrated script paths remain compatibility wrappers. Tested reference-triage
  archive candidates remain standalone, as do cross-family local corpus
  orchestration, `mc_dump`, `vtx_render_bounded_xm`, fixture generation,
  benchmarking, hygiene, privacy, golden, and release-packaging helpers.
- The [local corpus inventory](diagnostic-tools.md#regenerable-corpus-inventory)
  selects candidates by stored effect forms and module traits. It reports
  listed-order counts and leaves actual execution and admission to runtime evidence.
- `docs/diagnostic-tools.md` owns detailed command and helper boundaries. No
  archive or deletion work is required for consolidation to remain complete.

## Callback qualification

- The bounded `VTX-D1-001` [song callback contract](design/song-callback-ownership.md)
  is **CLOSED** through [#578](https://github.com/syncomm/voodootrackerx/pull/578).
  It uses prepared sample ownership, bounded observations and registration-scoped
  retirement. Timing and detector coverage apply to the exercised workloads and
  monitored operations.
- The separate [editor audition transition](design/editor-note-audition-preview.md#release-and-replacement)
  is **CLOSED** through [#579](https://github.com/syncomm/voodootrackerx/pull/579)
  with maintainer listening acceptance. The 2 ms outgoing residual tapers
  while the incoming attack starts immediately.

Documentation/context authority and diagnostic-tool consolidation are complete.
Nonzero Fxx timing and the supported Linear/Amiga portamento units are corrected.
The [closure matrix](ft2-xm-closure-matrix.md) records the qualified XM
playback scope, intentional differences and outstanding compatibility
boundaries. XM support classification separates implementation, FT2 closure,
memory and mode coverage. The Phase 3 roadmap owns the pending editor
follow-ups and milestone sequence. [Roadmap](roadmap.md#phase-3--pattern-and-song-editing)

## Focused context pointers

- Diagnostic inventory and authoritative command surface:
  `docs/diagnostic-tools.md`.
- Effect status and frequency-table coverage: `docs/xm-effect-support.md`.
- Editable-copy outcomes:
  [ADR 014](decisions/014-loaded-xm-editable-copy-planning.md).
- Tracker viewport behavior: `docs/tracker-behavior-spec.md`.
- Build, fixture, and verification commands: `docs/testing.md`.
- Historical audits and release gates: `docs/reports/`; consult only for the
  specific evidence thread being investigated.
