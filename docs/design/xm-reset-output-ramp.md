# XM Non-retriggering Reset Output Contract

This note owns the implemented XM semantic tick, ordinary audible final-L/R,
non-retriggering 5 ms reset, G02 new-source onset, G03 song retirement,
bounded G04 ECx retained-source behavior, G05 represented-XM final-output
admission and G21 offline E9/Rxy outgoing-source retirement. These contracts are
CLOSED within their stated bounds.
It does not claim broad FT2 mix parity. Volume/reset ownership is described in
[XM volume ownership](xm-volume-ownership.md#instrument-only-cached-defaults-and-reset).
Instrument-only dispatch reuses these contracts. Ordinary note-only carries
their semantic state into the new route. G06 adds the existing pan segment's
audible factor through this same final-output authority.

## Current gain path

| Stage | Authority and behavior |
| --- | --- |
| Tracker base/output volume | Base writes synchronize output; tremolo and tremor can change output independently. Both use `0...64`. |
| Planned scalar gain | The shared adapter consumes output volume once with global volume. The sample header initializes/restores base/output defaults, with no independent song multiplier (G01). |
| Semantic envelope/fadeout | `PlaybackXMEnvelopeTimeline` publishes instantaneous state at canonical Fxx tick frames, separately from audible interpolation. |
| Final output targets | `PlaybackXMAudibleTimeline` combines typed factor writes with volume/pan-envelope and release targets. `VTXCMixerOutputState` alone interpolates their final mono/L/R gains. |
| Gain/pan updates | For managed XM voices, scalar/pan writes update factor metadata without a second 32-frame ramp. Generic voices retain the existing independent 32-frame gain/pan path. |
| New-source onset | An independent C voice multiplier fades each installed song/runtime source from silence over 5 ms of output time, including silent and zero-step sources. It does not change final targets or source stepping. |
| Stereo output | Sample pan initializes channel pan. G06 consumes the existing semantic pan segment in the final target; static conversions/profile laws remain G40. A neutral pan clock adds no changed target. |
| Output policy | Mixer profile scaling follows voice summation. Runtime fixed `-12 dB` headroom and product WAV auto-headroom to `-1 dB` remain separate downstream policies; runtime auto-headroom is disabled. |

G05B admits represented XM song sources to final-output management at birth,
including sources with zero initial gain. The initial actual mono/L/R target
is immediate (duration zero); G02 independently owns the incoming onset.
Previously plain sources add only birth and changed factor targets, using the
existing ordered writer snapshots and semantic history where present. For these
sources, neutral ticks/resets and pan changes at zero amplitude add no target
and do not restart an unfinished transition. Existing volume-envelope tick
publications retain their established C-side deduplication.
There is no new semantic tick history for plain plans, generic activation replay,
or second gain/pan stage. Empty/refused routes create no source; completed and
retiring generations cannot be revived by a publication. Generic C clients and
editor preview retain their existing policy.

G05 is **CLOSED, bounded final-output admission** after
[PR #512](https://github.com/syncomm/voodootrackerx/pull/512) merged with two
commits and [native arm64 CI run #1054](https://github.com/syncomm/voodootrackerx/actions/runs/40521590031)
passed after the second-commit strict Float32 managed-contribution rounding
repair. On October 27, 2026, Gregory reported no audible issues and that it
sounds great so far in an additional maintainer listening pass. This records
acceptance of the bounded G05 musical-listening gate. It does not establish
universal FT2 parity, a hardware measurement or a guarantee for every module.

Native event construction reserves the original G32 physical ID interval before
numbering additional output entries. One scalar observes preexisting semantic
publication slots during the existing generation fold, including slots pruned
from sparse output. It supplies identity provenance only: targets, source
ownership and DSP do not consume it. Output IDs remain monotone in source order;
G32 requests and introduced holds retain their shipped IDs without translation
or changes to the ordering comparators. This preservation is plan-local;
[G34's comparison boundary](xm-final-pitch-publication.md#enabled-physical-materialization)
allows genuine new T-driven metadata/publications to change construction counts
and cross-implementation absolute numbers. No-T IDs, frames and PCM are unchanged.

The target amplitude is `output/64 * global/64 * envelope * fadeout`; L/R
additionally multiply the existing pan-law factors. Mono retains
its established pan-independent amplitude. The pan-envelope factor changes only
the target pan; it adds no C envelope clock or interpolation state.

Managed C mixing rounds each voice's mono/L/R contribution to Float32 before
adding it to the channel sum. Contraction is disabled only in that managed
block, so an overlap of incoming and retiring sources sums the same two rounded
terms when runtime slot reuse reverses their physical order relative to offline
scheduling. Voice order, output interpolation and the generic gain/pan path
retain their existing behavior. The original exact test assertions were preserved;
arbitrary multi-voice Float32 sums remain non-associative.

At G05 qualification, separate open obligations included broader host/offline
mode/rate qualification, remaining G36–G41 boundaries, pan/envelope/volume-Lxx/
cold boundaries, the absent-keymap Policy B adapter gap, callback RT-safety
(`VTX-D1-001`), anonymized 021's approximately 1.9 s first-Play debt,
performance/memory attribution and the integrated Phase 2 freeze gate.

### G02 new-source onset

Every playable song/runtime source installation opts into the existing C mixer
with age zero. For output-frame age `k`, its independent multiplier is
`min(k / N, 1)`, where `N = max(1, floor(sampleRate * 0.005))`. At 48 kHz,
`N = 240`: gains at ages 0/120/239/240 are 0/0.5/239÷240/1. At 44.1 kHz,
`N = 220`: ages 0/110/219/220 yield 0/0.5/219÷220/1. The first frame reads
and advances the original source cursor despite its zero multiplier; this is
an attack, not a delayed note. Mono/L/R factors, profile scaling and headroom
keep their existing authority. Managed final targets receive no second gain ramp.

Fresh independent constant signed-16 PCM controls against the matrix's pinned
FT2 reference confirm zero first output and the 240/220-frame endpoints in
both frequency modes, with header volumes 16/64 and center/off-center pan.
Positive and negative full-scale constants give the same normalized line.
The largest observed normalized Float32 accumulation residual is below
`1.98e-6`; VTX evaluates the clean linear fraction rather than accumulating
reference rounding. This is a bounded onset observation, not a pan-law or
bit-perfect reference claim. No reference code or tables are incorporated.

Onset belongs to an installed source generation. Initial/ordinary notes,
note-only routing, actual EDx dispatch and E90 receive it. Current E9/Rxy PCM
restarts are also represented by new synthetic generations and C voices, so
they receive the same new-side attack. This adds no trigger, counter, routing
or retirement rule. Existing-source pitch/gain changes, Cxx recovery, ECx and
instrument-only resets never start another onset. Empty/refused routes create
no onset voice; represented zero-volume PCM advances silently.

Three UInt32 fields retain duration, current age and initial imported age.
The measured C voice stride is 512 bytes (formerly 504); existing padding
absorbs part of the state, so the fixed 256-slot pool grows by 2048 bytes.
Age advances once per rendered source frame, independently of
gain, pan, cursor step and callback chunk size. Offline continuation imports
elapsed output frames from the original event start, including during attack;
reset restores the installed initial age. Generic primitive C clients retain
their existing behavior unless they explicitly opt into source onset.

G03 supplies the old-source tail below; G21 separately closes its offline E9/Rxy
delivery. G04, G05 final-output admission, G40,
interpolation and callback safety remain separately owned. `NewSourceOnsetTests`
and runtime-core controls cover
native curve/cursor, silent/held/completed sources, replacement tails, exact
chunks, prepared/indexed/scan/window delivery and both rates. The original
`new-source-onset.xm` phrase provides two distinct sample attacks for external
before/after listening. G02 is **CLOSED, bounded 5 ms new-source onset**:
the qualified implementation passed CI, and Gregory independently listened to
and accepted it. This records maintainer acceptance, not listening by the agent
or broad FT2 PCM equality.

### G03 same-channel outgoing-source retirement

Status: **CLOSED, bounded 5 ms song-retirement contract** after
[PR #510](https://github.com/syncomm/voodootrackerx/pull/510) merged with green
macOS CI on October 26, 2026 and Gregory's before/after listening acceptance.
Ordinary song replacement snapshots the currently audible
old scalar or final mono/L/R value. At output age `k` its tail is `1 - k/N`
for `0 <= k < N`, with `N = max(1, floor(sampleRate * 0.005))`; it retires before
frame `N`. Thus the first frame retains the current value, midpoint is 0.5,
the last is `1/N`, and `N` and later are silent. G02's new generation still
advances its cursor at age zero and uses `min(k/N, 1)` independently.

Fresh project-generated signed-16 controls isolate original +16384 outgoing
and -8192 incoming sample identities, then sum them. Both frequency modes and
44.1/48 kHz confirm the pinned reference's 220/240-frame interval and `k/N`
old-side indexing, including noncenter pan and quiet headers. Instrumented and
uninstrumented reference exports agree byte for byte. The reference's accumulated
Float32 line differs from the ideal by at most `3.32e-6` normalized in these
controls; VTX deliberately evaluates the linear fraction directly. It does not
reproduce the small accumulation residual or claim reference mix/pan equality.
Observed reference current/delta values reconstruct every outgoing Float32
sample exactly for the full-level center-pan controls, establishing that
residual's accumulation mechanism independently of VTX.

The shared C duration policy and opt-in song transition serve runtime, whole
and prepared renders, indexed/scan windows and imported mid-tail state. Existing
retirement fields distinguish the song convention from the unchanged generic
32-frame `(k+1)/32` primitive. No C voice/event storage is added. Managed output
uses its final tuple once; its scalar timer only retires the voice. An interrupted
G02 attack holds its reached multiplier while the old tail fades. The old PCM
cursor, pre-displacement physical pitch and loop direction continue independently.

Each source generation retires once. Later replacements leave earlier fade
progress, target and deadline intact. Stale queued writes cannot reopen a tail;
empty/refused routes retain their existing cut/admission rules and ECx retains
its source. No extra note, canonical tick or semantic clock is created.
`SongSourceRetirementTests`, runtime rapid-replacement controls and the extended
R02 controls pin numerical endpoints, interruption, fixed-pool reuse, dispatch,
pitch/cursor and continuation/partition invariance.

The merged PR records qualified both-mode/rate runtime/offline/window and actual
CoreAudio controls, full suites, performance/memory gates and CLI provenance
reconciliation. That qualification predates this documentation reconciliation.

### G21 offline E9/R outgoing-source retirement

Status: **CLOSED, bounded post-merge offline delivery contract**. E9/Rxy semantic
counter, invocation, source-generation and carry contracts remain CLOSED and
unchanged. Offline delivery now retires each exact outgoing E9/Rxy generation
through the existing native G03 policy, rather than an immediate physical cut.
Native DSP, callback policy, semantic ticks and capacity limits are unchanged;
retirement uses the existing fade authority.

All eager, staged, indexed, scan and window paths preserve the old source's
continued cursor, held physical pitch and reached incoming-onset multiplier while
native retirement owns its final output. Each retiring generation keeps its own
original deadline through later retriggers. Boundary reconstruction restores the
native source/output/onset/retirement state and keeps boundary events at local
zero; a new generation retains its original birth frame and independent onset.
Physical hard stops remain immediate. Semantic generation closure still occurs
at the retrigger frame, so later gain/pan/pitch writes cannot revive the old voice.

Window import merges surviving generations and local births in original plan
source-array order, matching eager and source-checkpoint admission. This preserves
Float32 summation order through indexed, scan and arbitrary-frame continuation;
qualified whole/window PCM remains bit exact. Runtime physical-slot reuse and the
separate bounded numerical policy below are unchanged.

Focused whole/window/source-checkpoint controls and actual Release CoreAudio
comparisons qualify both frequency modes and 44.1/48 kHz, including interval-zero
R00 overlaps faster than the 5 ms tail. Matched profile, gain and unshifted PCM16
comparisons agree exactly for the bounded primary controls. Existing no-E9/R
controls remain unchanged. G35 ordinary EEx remains CLOSED.
G38A/G38B close bounded traversal policy. The separate bounded live-entry
contract under #516 is CLOSED through #552. Broader resource work remains open.

### Finite post-song envelope targets

Natural finite completion retains each source's actual key, envelope, fadeout,
cursor and pitch state. Full-plan preparation and a finite continuation's terminal
batch fold the existing envelope timeline through the configured tail using the
final tempo. Continuation uses its incoming checkpoint, rather than rebuilding
carried state cold. This adds envelope/fade targets, not song rows, effect dispatch,
source births or a fabricated key-off. Held notes retain sustain; already released
notes continue their authored envelope and integer fadeout. Disabled envelopes and
natural one-shot completion keep their existing laws.

The musical end remains the exclusive traversal boundary. Runtime clears voices
at `musicalEnd + ceil(sampleRate * tailSeconds)` and acknowledges finite completion
only after C reaches that frame; no new stop ramp is introduced. Zero-tail end-frame
writers precede clearing. Explicit Stop, authored cycles and explicit user Loop
retain their existing boundaries. Tail extent participates in full-plan cache
identity. No C DSP or callback scheduling change is involved.

The bounded semantic correction is CLOSED through merged
[#574](https://github.com/syncomm/voodootrackerx/pull/574), including its
ordinary/native qualification and Gregory's listening acceptance. Gregory
reported no truly detectable listening differences. The historical performance
exception below expired at merge.
Independent constant-PCM expectations, selected-origin
native boundary tests and the public release fixture cover 44.1/48 kHz and both
pitch modes. Actual CoreAudio PCM16 agrees exactly for that release fixture,
including its declared 100 ms tail; callback padding is accounted separately.
This is not a universal Float32 or cross-profile parity claim. The separately
bounded numerical difference below remains unchanged.

#### C14 integration-only performance exception

Gregory authorized one-PR integration of this exact finite-tail repair with
its registered performance result recorded as **FAIL / scoped integration
exception**. The historical measurements used the original protocol and
thresholds:

| Registered p50, ms | Main | Tail repair | Candidate limit | Result |
| --- | ---: | ---: | ---: | --- |
| Sentinel planning | 978.5225 | 1014.3810 | 972 | FAIL |
| Sentinel first Play | 976.8645 | 1013.6235 | 1000 | FAIL |
| Heavy planning | 1913.4620 | 1942.4905 | 2333 | PASS |

All 40 same-origin replay controls passed. Main also misses planning. The paired
planning delta has median +27.4225 ms and range -10.095 to +111.248 ms;
differences of medians do not establish causal attribution.

The exception expired at #574's merge. The failed measurements remain evidence
of that repair's performance. The later planning work in merged
[#575](https://github.com/syncomm/voodootrackerx/pull/575) restored all three
registered median gates. Final integrated qualification required whole-process
retained and peak resource evidence, audible/host delivery and the unchanged
registered gates. [Phase 2 exit gate](../roadmap.md#current-target--exit-gate)

### Bounded musical-study numerical difference

**Accepted C4 PCM16 policy.** The [coordinate tables](xm-musical-study-pcm16-coordinates.md)
pin all 449 frame/channel coordinates and the exact signed PCM16 words for the
native Intel and Apple silicon captures against the same registered optimized
Intel offline rendering. They include the original 102-coordinate Linear
48 kHz comparison with its existing regression witness.

Use these schema-2
[public synthesis recipes](../../tests/reference-xm/source/basic-instrument-sample.manifest.json)
and inputs.

| Fixture | SHA-256 |
| --- | --- |
| `instrument-autovibrato-musical-study-linear.xm` | `6e81bc010a986b9813e9d1e34b86fb7321a59db1cde1f83af79e9dc0c1956c95` |
| `instrument-autovibrato-musical-study-amiga.xm` | `24ff490dbac154def8c15597e50a1c2907e4b55100a21244bef2aee64a533e97` |

Regenerate each with `scripts/generate-synthetic-xm-fixtures.py` using
`--manifest tests/reference-xm/source/basic-instrument-sample.manifest.json`,
`--fixture` with the listed filename, an explicit temporary `--output-dir`,
and `--write-xm --verify`.

Start at order 0, row 0 with the stereo VTX profile, linear pan, unity gain,
output scale 1 and auto-headroom off. Compare the native Release CoreAudio
DefaultOutput PCM16 captures with the registered Intel VTX bounded-offline
PCM16 output at 44.1 and 48 kHz from the admitted product source
[`1b923ce`](https://github.com/syncomm/voodootrackerx/commit/1b923cedd2d10213e8b8e86349c2836177c6cd11).
The natural song ending plus the 100 ms tail gives 681,786 frames at 44.1 kHz
and 742,080 at 48 kHz. Use zero frame offset. Require the exact listed words
at each listed coordinate and exact agreement elsewhere, including digital
silence in callback padding. The signed values are host minus offline. The
existing frame timing, source and generation identity, cursor, pitch, key,
gain, envelope, Float32 and semantic requirements apply in full. Keep native
voice order and the existing compiler behavior. A different fixture, source,
rate, profile or comparator requires its own evidence.

For a comparison replay, use the existing native
[runtime capture controls](../playback-trace.md) with a 0.1 s tail and
the actual DefaultOutput route at the requested nominal rate. Generate
the Intel offline WAV with `vtx_render_bounded_xm`, using `--order 0`,
`--sample-rate` and `--max-frames` from the comparison, and
`--mix-profile vtx --gain 1 --wav-format pcm16`. Use the public fixture
as `--input` and an explicit local `--output` path.

The registered comparisons have 894 nonzero host-minus-offline observations
across the 449 coordinates. The three isolated-channel sums reconstruct the
offline Float32 accumulator and possible host PCM16 projection at 883
observations. Per-voice replay resolves the remaining 11. Equal source and
gain states at Amiga 44.1 kHz frames 465,912 R, 486,870 R and 613,999 R, and
48 kHz frame 322,635 L, give the recorded words when added in native and
offline slot order. The Intel and arm64 physical captures differ at four
Amiga coordinates. The preserved Intel render-core replay matches the Intel
capture over both extents. A diagnostic replay of the arm64 fused retirement
gain multiplication and addition matches the arm64 capture over the same
extents. The four witnesses use the existing ramp and cross a PCM16
quantization boundary. This software replay supplies the Float32 evidence.

The existing
[`testPublicThreeVoiceStudyHasOnlyOneLSBOfPCM16SummationOrderDifference`](../../app/VoodooTrackerX/VoodooTrackerXTests/RuntimeCMixerTests.swift)
renders all 742,080 Linear 48 kHz frames and asserts the 102-coordinate
count and its first difference. At frame 54,708 L, the identical voice contributions are added in
runtime lead/arp/bass and offline lead/bass/arp order. The Float32 words
`0x3e16752d` and `0x3e16752c` project to PCM16 4815 and 4814. The Linear
44.1 kHz witness starts at frame 42,469 R with host −2404 and offline −2403.
The four cross-architecture witnesses are Amiga 44.1 kHz frame 614,076 R
and Amiga 48 kHz frames 46,273 R, 299,726 L and 507,117 R. The coordinate
tables carry the full two-rate regression expectation for each host against
the common registered comparator. These are VTX runtime/offline comparisons.
The FT2 reference dispositions and the finite-tail and G21 contracts retain
their own evidence and criteria.

### G06 panning-envelope factor

`PlaybackXMEnvelopeTimeline` publishes its already-carried pan segment value
alongside the logical clock and the existing row's exact channel panning state.
The C semantic snapshot stores that value for parity/diagnostics only. The
planning layer composes it into `PlaybackXMAudibleUpdate.pan`; the existing C
final mono/L/R tuple owns interpolation, reset, deduplication and window carry.

Independent constant-source controls against the unchanged pinned reference
at 44.1/48 kHz establish the byte-domain rule. For static byte `P`, envelope
value `E` and `reach = min(P, 256 - P)`, the displacement is
`floor((E - 32) * reach / 32)`. Negative displacement rounds down, rather than
toward zero. The reference loader limits pan points to 63; the output factor
caps its existing semantic value at 63 without changing preserved metadata or
segment progression. Center 128 with envelope 16/32/48 yields 64/128/192;
static 64 yields 32/64/96. Static zero cannot move, and 255 with envelope zero
yields 254. These are project-authored stimuli, not copied reference vectors.

VTX retains the current static baseline: add the difference between the existing
sample-byte conversion at `P + displacement` and at `P` to the current static
pan, then clamp to `-1...1`. This isolates envelope displacement from the
retained header/8xx conversion and stereo profile-law differences (G40).
Zero displacement returns the original pan exactly. Pan-only sources now enter
the existing managed path at birth through G05B; their initial neutral factor
uses the original static pan. Later changed factors use the same final target.

`XMPanningEnvelopeTests` supplies public constant-loop model controls for
neutral/left/right, static edges, sustain/loop/release, silent and completed
routes, note-only carry, instrument-only reset, Lxx and both-rate window parity.
`RuntimeCMixerTests` applies the same loop/reset/static-write/tempo/release
control and the existing public envelope fixture through the runtime render core.
No reference audio or corpus-derived artifacts are committed.

This closes the audible-factor contract, not all pan-envelope parity. The bounded
normal-domain Q8 interpretation below supersedes the original Float segment
arithmetic without changing G06's output calculation. VTX retains its logical
release from pan sustain under the [intentional policy below](#intentional-logical-pan-sustain-release);
the pinned sustained control keeps its pan value held after release. G07 adds positioning to
this same pan segment; the bounded static pan law (G40) is closed. Preview
is isolated.

### Bounded normal-domain pan-envelope Q8

`VTX-PAN-Q8-1B-NOMINAL` uses independently observed signed Q8 pan arithmetic:
limit each playback endpoint to 63, then divide `256 * (y1-y0)` by the increasing
tick span, truncating toward zero. The value is `256*y0 + slopeQ8*(tick-x0)`;
exact point arrival assigns `256*y1`. Divide by 16384 for the existing semantic
factor. `(0,13),(6,14)` emits `3328,3370,3412,3454,3496,3538,3584`, including
centered final byte 53 at tick 3 where Float interpolation emitted 54.
Native parity covers increasing ticks in the reference coordinate range;
wider represented coordinates are not newly normalized by this contract.
Sub-Q8 positive/negative slopes hold until exact arrival. Pending segment carry,
reset, G07 gates/positioning and sustain/release clocks retain their ownership.
No second clock, state growth, C DSP or G31 volume-policy change is involved.
Raw point 64 remains stored as 64 through parser, editor, writer and reopen;
only playback interpretation limits that endpoint before calculating its slope.

G06 still caps the consumed factor at 63 and bounds final pan in both VTX and
FT2 profiles. The pinned reference's extreme wrap is an intentional, narrow
product difference, not normal-domain parity: with pan 128, old points
`(0,13),(7,61)`, new points `(0,13),(13,61)`, C-4/I01, I02-only, then C-4-only,
row 2/tick 2 reaches pan tick 8. At frames 12348/13440 (44.1/48 kHz), the native
stored Q8 accumulator is 17368; its emitted value is limited to 64. At center,
the displacement 128 narrows to signed byte -128, yielding final pan 0. For
right-of-center pan 192, displacement 64 instead makes the final unsigned sum
256 wrap to 0. VTX retains factor 1 and G06 bytes 252/254 respectively.
For the centered witness, reference L/R is `1/0`; VTX keeps the FT2-profile
coefficients `0.125/0.992156982421875`. Source I02/S01 and its advancing cursor are retained.
This known output difference remains open to any separately approved policy;
there is no new profile switch or claim of universal FT2 parity.

`XMPanningEnvelopeTests` and runtime/writer regressions cover both modes/rates,
native factors/final targets, 64-row continuation, bounded extremes and exact
raw metadata. Public [recipe v1](../../tests/reference-xm/source/pan-envelope-q8-v1.py)
and its reviewed hash manifest regenerate normal/carry/zero-volume controls and
a 1.92-second original musical example. Reference artifacts remain external.
This bounded contract is CLOSED through merged
[#562](https://github.com/syncomm/voodootrackerx/pull/562), with local
Debug/optimized Release, reference, public-output and actual-host qualification.

### Intentional logical pan sustain release

`VTX-PAN-SR-1B-POLICY-CODIFICATION` records the manager-approved composition-first
decision to preserve VTX: a held enabled pan sustain keeps its position/value on
the release tick and advances into the authored tail on the next canonical tick.
The narrow policy is CLOSED through merged
[#563](https://github.com/syncomm/voodootrackerx/pull/563). The
[closure matrix](../ft2-xm-closure-matrix.md#open-and-retained-difference-inventory)
tracks remaining pan/output compatibility differences.

Reference observation record **PAN-SR v1** uses the pinned ft2-clone
`87be42543dac82cf802b5bddad917bda62ace131` loader, tick dispatcher and mixer.
Public [recipe v1](../../tests/reference-xm/source/pan-envelope-sustain-release-v1.py)
and its [.sha256 manifest](../../tests/reference-xm/source/pan-envelope-sustain-release-v1.sha256)
identify original synthetic inputs, without reference code or media. For points
`(0,32),(4,16),(8,48),(12,32)`, sustain index 1, loop off and note97/K00 at row 1:

| Publication | VTX panTick / Q8 / byte | Reference panTick / Q8 / byte |
| --- | --- | --- |
| Release, frame 5292/5760 at 44.1/48 kHz | 4 / 4096 / 64 | 6 / 4096 / 64 |
| Following tick, frame 6174/6720 | 5 / 6144 / 96 | 7 / 4096 / 64 |

The reference counter advances while its pending point and zero-slope value stay
held; VTX intentionally does not emulate that stale hold or its unsigned-counter
wrap. A separate finite-song native Linear/48 kHz guard observed slope recovery
at ordinal 65540 and value movement at 65541 (~21m50.82s). This is manual/external
characterization, never an always-on CI audio render. Original DOS cause and
historical XM prevalence remain unproven. Existing XMs relying on the hold can
sound different: predictable composer release is the accepted tradeoff.

Before/at first sustain arrival, release proceeds normally. Last-point sustain
retains the terminal value despite clock movement. Existing loop-end wrap/tail
ordering, raw volume-sustain Lxx gate and release-before-position precedence,
note-only carry, instrument resets and exact silent routes remain protected.
Logical Q8, final L/R targets and PCM are distinct assertions; silent targets do
not establish audio. G06 non-wrapping output, nominal Q8/63 playback/raw-64
metadata, G31 and G40 are unchanged. Prior Intel characterization comprised 232
paired mode/rate observations, eight hosts and 178 focused tests, not full suites,
arm64 or listening acceptance. Note97+ED/EE collisions and broader tails remain separate.

### G07 Lxx panning-envelope positioning

`Lxx` retains its existing volume-position behavior and also positions an enabled
pan envelope when the sounding envelope instrument's raw volume type has the
sustain bit (`0x02`) set. Volume enable and loop bits do not participate in that
gate. An instrument-only selection does not replace the sounding instrument for
the gate. Silent declared routes carry the same semantics without creating a
voice. Existing resets and release happen before same-cell positioning; Lxx
does not revive key-on or reset fadeout.

The command selects the requested byte position and samples the existing
segment on that exact canonical tick frame. A position at or beyond the final
point holds its value while the clock advances. Selecting exactly a loop end
wraps immediately to its start, except for a released sustain point at that end.
A jump past the loop end traverses the tail instead of wrapping; instrument reset
restores normal loop progression. Gate-off leaves ordinary G06 pan progression
unchanged. The positioned value feeds the unchanged G06 combination rule and
existing final-L/R writer; no new clock or callback semantics are introduced.

Project-authored constant-loop controls pin all eight raw volume-flag combinations,
L00, interior/end/beyond positions, loops, sustain/release, trigger/reset ordering,
silent routes and exact instrument carry. Command-frame position/value matches
the unchanged pinned reference at 44.1/48 kHz. Whole/window/runtime-core tests
verify semantic state, final targets, PCM and zero planned/applied frame delta.

The bounded G07 Lxx panning-envelope positioning contract is `CLOSED` by
maintainer acceptance of the automated controls and external verification below.
G06 remains closed within its bounded output policy. Normal-domain pan Q8 is
separately scoped above; G40 is closed. The extreme reference output wrap and
pan-sustain/release difference remain explicit;
this is not overall panning-envelope parity.

The maintainer reported `** TEST SUCCEEDED **` for the full canonical repo-root
Debug Xcode test action with `-derivedDataPath build` and `CODE_SIGNING_ALLOWED=NO`.
This is external verification supplied by the maintainer, not reproduced by
Codex. Prior `com.apple.testmanagerd.control` and `_RegisterApplication` failures
are classified as execution-environment failures, not VTX/G07 failures.

The maintainer also reported correct listening for `xm-corpus-023` at zero-based
order 0, pattern 8, row 0, channel 1 (`L35`), and for regression sentinel
`xm-corpus-011`, with no unrelated level, pitch, timing, routing or stereo
regression observed. This records maintainer listening, not subjective listening
by Codex; no private filename or path is included.

## Shared audible target implementation

At each semantic publication, the adapter coalesces accepted factor writes into
one target candidate for that trigger generation. C compares the complete
mono/L/R tuple exactly; identical targets leave progress and duration unchanged.
For a changed ordinary target at frame `N`, the prior target renders at `N`,
linear interpolation uses `k / D`, the new target renders at `N + D`, and output
holds until another changed target. `D = max(1, floor(sampleRate * 2.5 / BPM))`
uses that publication's BPM. Speed changes ticks per row, not ramp duration.
The existing fractional Fxx publication frames remain authoritative.

The independent early-delivery evidence below is the explicit exception to
current-value rebasing: changed ordinary publications start at the **previous
target**, even if interrupted. Valid ordinary ticks finish the previous ramp.
Exact duplicate targets remain no-ops under VTX's explicit deduplication rule;
the artificial early-delivery unchanged-target reference quirk is not adopted.

Typed `Cxx`, volume-column set-volume, instrument-only default restoration
(including K00), and no-envelope key-off writes select
`max(1, floor(sampleRate * 0.005))` frames (240/220 at 48/44.1 kHz). A coincident
envelope/pan change shares that one final target. Other existing factor writes
on managed voices join the ordinary tick target; no effect handler, memory or
clamp policy changes. Same-channel `Gxx` is visible immediately; a later-channel
`Gxx` reaches an earlier channel's target on the next tick, matching the measured
channel-turn ordering. The adapter's global semantic state is unchanged.

G34 T publications change held output through this final mono/L/R authority
alone, leaving base volume independent. Held output zero does not imply zero
native scalar metadata. An instrument-only reset after T OFF restores the real
scalar metadata through the ordinary default writer.
If that metadata is zero, including a note-only source born while OFF, it
changes from zero to the cached header default. A changed final target uses one
quick transition over 220/240 frames at 44.1/48 kHz, preserving source/cursor;
the metadata write creates no second scalar gain ramp or output multiplier.

G08 ordinary `6x/7x` channel writes join the existing nonzero-tick target with
its tick duration. They add no gain factor, quick-volume reset or second ramp;
fine `8x/9x` keep their existing tick-zero publication.

G12's explicit Hxy channel-turn scalar snapshots use this same factor path.
Later H writers do not revise earlier targets; plain targets stay held until a
volume publication, while volume envelopes/release refresh every tick. The
planner captures each turn's one canonical global value without adding a gain
stage or changing either ramp policy. G13 seeded H00 reuses these targets after
resolving channel-local whole-byte memory; cold H00 generates no publication.
FT2's cold zero-memory refresh artifact is intentionally not emulated. See [volume ownership](xm-volume-ownership.md#hxy-channel-turn-gain-publication-g12).

Gxx uses the same scalar target projection. Fresh notes capture their own
channel-turn global value; a later same-tick writer does not revise that birth
target. Plain voices retain it until a real volume publication; managed volume
envelopes refresh on the next tick as above. Publication compares the requested
scalar to the generation's last held target, so repeated-value Cxx/Gxx and G00
repair are delivered even when canonical calculated gain was already equal.
Offline/window/runtime share this causal source identity/order; no ramp policy,
G31 arithmetic or source-onset behavior changes.

G14 cold A00 restores output from current base on nonzero ticks and joins this
same causal local-publication path without seeding slide memory. XM sources
recompute the existing envelope/fadeout target through G05B's birth admission.
Tremolo/E7 state, source identity, target deduplication,
speed-1 holds and window carry are preserved. Cold 600's established nonzero-tick
zero slide also declares local publication when base/output are unchanged;
the existing held-target comparison refreshes stale gain and deduplicates equal
targets without seeding memory or changing vibrato. Cold H00 remains a no-op;
G31 arithmetic and generic ramp parity are unchanged. G15 cold Linear 500
uses the same zero-slide local writer independently of tone target/speed gates:
63→32 restoration and stale held 1→.25 refresh occur at the first nonzero tick.
Equal targets deduplicate; absent memory, source identity and no-retrigger tone
semantics persist. It does not extend the partial Amiga path or close G28.

G09 `Dx/Ex` updates supply current stored pan on those same nonzero frames.
G06 composes its envelope displacement with that pan through the existing
final-L/R target; G07 positioning and envelope arithmetic are unchanged.
`D0` forces zero and `E0` leaves pan/conversion intact. No new output ramp or
callback decoding is added; G11/G33/G40 retain their separate boundaries.

G11 supplies `16 * nibble` for column Cx at tick zero, with C8 = 128 and
CF = 240. Existing factor/semantic publications consume that corrected base;
G06/G07 clocks and arithmetic, output ramps and G40 conversion/profile law are
unchanged. Sample/header and 8xx bytes keep their existing paths.

First publication initializes immediately, preserving VTX trigger onset and
source position. A later explicit non-retriggering reset changes semantic state
at frame `N` and publishes through the same C output state with
`D = max(1, floor(sampleRate * 0.005))`: 240 frames at 48 kHz, 220 at 44.1 kHz, and 160
at 32 kHz, independent of BPM/speed. Its start is the **current audible** mono/L/R
value before publication, including unfinished ordinary interpolation. Same-frame
accepted volume/pan/global writes contribute to its target with the ordering
above. Each side renders `start + (target - start) * k / D`, reaching the target
at `N + D`, then holding until the next changed publication. Exact duplicates
do not restart a ramp. The next ordinary target retains its established
previous-target rule and tick duration through this same authority; no reset
overlay or return to a second output path exists. Instrument-only dispatch
publishes this existing reset; ordinary note-only instead carries semantic state
and uses immediate source installation with the independent G02 onset.

Runtime applies targets after trigger/reset/`Lxx` and semantic state, at the
planned C mixer frame. Offline rendering splits at those same frames. Both use
the same C publication/value/advance operations. C state is fixed-size; these
operations allocate nothing and perform no locks, logging, I/O or UI access.
The existing callback-safety debt is outside this change.

Window reconstruction folds publications strictly before the boundary using
those same C operations. It carries start/target, duration/progress and retirement
state alongside independent semantic state and source position. The plan owns
publication frames and trigger generation; boundary publications remain queued
at local zero. Runtime checks generation/channel ownership and C rejects
completed or retiring voices. Imports never reactivate a completed source.

Song replacement uses the G03 `1 - k/N` convention above. Its scalar timer owns
retirement, while only final-output state supplies managed PCM, avoiding double
multiplication. Generic clients retain their separate `(k + 1) / 32` convention.
G02's independent new-side onset, G03 retirement and G21 offline E9/Rxy
retirement delivery are closed above.
ECx uses the retained-source contract below; internal
hard stop remains immediate and separate.

Constant-PCM tests pin rising/falling stereo interiors, unchanged-target holds,
quiet headers, global volume, same-frame volume/pan, replacement windows, and
both rates/profiles. The existing public semantic fixture supplies runtime
application and release/tempo regression coverage. Independent observations
across 68 public-generated controls measured 1,140 changed targets: all observed
ramp durations matched the pinned reference, maximum VTX linear-gain error was
`9.14e-8`, and constant-source window error was zero. Fractional envelope point
arithmetic and Precise-BPM-off absolute-frame differences remain the known
semantic/timing boundaries below, not reasons to rewrite this foundation.

### Reset verification

Independent public controls cover 28 reset transitions in 26 rate/case pairs at
48/44.1 kHz and BPM 125/250, including release, coincident volume/pan, quiet
headers and later tempo changes. All durations match the pinned reference.
Maximum constant-source linear PCM error is `6.24e-9` for VTX and `1.34e-7` for
the reference's Float32 accumulation. The measurement baseline retained
duplicate sample/header scaling; G01 corrects that factor separately.
Non-center pan endpoint differences remain outside this contract.

For the center-pan falling control at 48000/125, L and R PCM before downstream
headroom are identical: `N = 17280`, `D = 240`, start `0.013810679`, target
`0.055242717`. Quarter/half/three-quarter values are
`0.024168687 / 0.034526698 / 0.044884704`; completion is frame 17520. The target
holds through 18239 and starts the next ordinary ramp at 18240 unchanged.
The largest adjacent jump near reset falls from baseline `0.04143204` to
`0.000172634` (reference `0.000172633`); completion is `0.000172637` and ordinary
resume `0.000014387`, without the rejected rejoin jump. At 44.1 kHz, reset,
completion and resume are 15876/16096/16758, with a 220-frame transition.
Baseline/candidate peaks are unchanged across these controls.

Tests import the existing shared state before/on reset, inside the transition,
at completion, during hold and at ordinary resume; another case crosses a row
boundary mid-transition. Constant-source windows and runtime/offline PCM match
exactly, with zero planned/applied runtime frame delta. The public sine control's
maximum window error is `7.46e-9`, within the existing `1e-7` tolerance. Duplicate,
interrupted, stale/completed and ping-pong cursor cases preserve their contracts.

## Shared XM semantic tick contract

`PlaybackXMEnvelopeTimeline` consumes `PlaybackSongFxxTimingPlan`; it does not
compute a second tempo or elapsed-seconds clock. Each channel owns logical
volume/pan positions, key-on, a fadeout accumulator, and held envelope/fadeout
factors independently of source activity. Declared empty routes retain this
state with no C voice; only a valid source generation receives audible targets.
Runtime events and offline render splits import the
same snapshot through a small C state boundary. Generic synthetic frame
envelopes and their reset queue retain their separate established behavior.

Channel-local vibrato memory/control and phase also remain independent of
source existence. Empty-route `4xy`/`6xy` execute the existing nonzero-tick
handler without pitch targets or a fabricated voice. Explicit instrument
selection still uses the prior E4 reset policy; note-only carries phase.
`vibrato-empty-route-state.xm` pins the later playable consumer in Linear/Amiga
at both sample rates without changing the reset/output ramp contract.

G10 volume-column Ax/Bx use this same channel-owned vibrato clock and prior-E4
instrument-reset policy. Ax only writes speed; Bx executes before a same-tick
4xy/6xy execution, including without a source. Leaving pure Bx holds output.
No source/reset authority, C-mixer state or onset/output ramp policy changes;
the public `volume-column-vibrato.xm` fixture pins this bounded shared-state path.

The unchanged pinned reference below was observed across 24 independently
generated cases at 48000/125, 48000/250 and 44100/125, including later `FFA`
and `F03`. Measurements establish these rules:

| Field | Semantic rule |
| --- | --- |
| Initial state | Publish envelope position 0 on the trigger tick, key-on true, fadeout 32768 (unity). |
| Advancement | Advance one logical position at each subsequent canonical XM tick; hold the factor between ticks. Volume uses bounded G31 Q8; pan uses the independently qualified normal-domain Q8/endpoint-63 interpretation above. |
| Sustain/release | Hold the sustain point while key-on. The release tick retains a held sustain value; the next tick advances. |
| Loop | Wrap on the end tick to the start point (exclusive end). Looping continues after release, except that a released sustain point at the loop end lets progression escape the loop. |
| `Lxx` | Preserve volume positioning; additionally position the enabled pan envelope under the sounding instrument's raw volume-sustain flag. Use the same canonical tick frame and existing interpolator. See the G07 contract above for loop/end boundaries. |
| Fadeout | On the release tick and each subsequent tick, `accumulator = max(0, accumulator - instrumentFadeout)`; factor is `accumulator / 32768`. Zero fadeout holds unity; an oversized value clamps immediately. |
| No-envelope key-off | Note 97 and `Kxx` zero base/output volume at their scheduled tick. Fadeout still progresses and source cursor/lifetime continue. Later `C40` restores channel volume, exposing the remaining fadeout; zero fadeout factor stays silent. |
| Pan clock | Uses the same tick frames, logical sustain/loop bookkeeping and reset presence flags. G06 consumes its held segment value; G07 positions that same segment under the raw volume-sustain flag. The existing pan-sustain release quirk difference is retained. |

At 48 kHz a voice started at BPM 125 publishes positions 5, 6, 7, 8, 9 at
frames `4800, 5760, 6240, 6720, 7200` when row 1 changes to BPM 250.
The command's own row immediately uses 480-frame ticks. At 44.1 kHz the
corresponding boundary is `4410, 5292, 5733, 6174`. A later `F03` changes row
length to three ticks without changing the BPM-derived tick interval. These
are consumers of the accepted Fxx timeline, whose fractional-frame policy is
unchanged. Bounded tails use that plan's existing final-tempo extrapolation.

The public `envelope-release-fadeout-timing.xm` combines sustain/release, a
no-envelope release followed by `C40`, a looping envelope, `FFA`, and `F03`.
Tests pin target source coordinates, generation, frame, tempo, speed, logical
positions, key state, and exact accumulator. Runtime planned/applied frame
delta is zero. Window imports retain the prior snapshot, including a still
running source whose fadeout is zero, without reviving completed or stale
voices. Source cursor reconstruction and replacement ownership are unchanged.

### G31 bounded volume-envelope Q8 arithmetic

Direct volume evaluation and the carried volume segment share one
project-authored integer policy. Between increasing points `(x0,y0),(x1,y1)`,
`slopeQ8 = (256 * (y1-y0)) / (x1-x0)`, with signed division toward zero;
`valueQ8 = 256*y0 + slopeQ8*(tick-x0)`. Exact point arrival reassigns
`256*y1`, and the factor is `Float(valueQ8)/16384`. Volume value 64 is valid;
half-Q8 slopes truncate to zero until point arrival. For `(0,64),(3,32)`,
the observed integers are `16384,13654,10924,8192`, rather than ideal Float
interpolation. This is the pinned clone's Q8 convention, not a claim of
bit-identical original DOS FT2 output.

Normalized Q8 values/slopes are exactly representable in the existing Float
segment slots, including bounded carry and its existing `0...1` clamp. Note-only
carry onto a new instrument curve retains the old slope until its pending point is met.
No clock, state width, planning pass, source eligibility or C DSP changes.
Represented coordinates and parser/writer admission remain unchanged.
The separate pan contract above limits playback endpoints to 63; volume 64
remains valid here. Pan sustain/release remains separately owned.
Existing final gain multiplication order is retained; the odd-fade control
differs from the reference by at most one Float32 ULP (`2.98e-8`).

`XMVolumeEnvelopeQ8Tests`, `volume-envelope-q8.xm` and shared runtime tests pin
direct/carried/final stereo factors, silent/completed routes, resets, release,
normal loops, Fxx and both-rate whole/window/core delivery. Actual canonical-host
captures also match the offline controls.
Matched nongrid audio improves; existing onset/retirement, ramp accumulation
and G40 pan-law residuals remain separately owned.

The separately implemented volume-Lxx contract below supersedes G31's retained
positioning difference: L0A previously emitted tick 10/value 17 instead of
tick 3/value 53, and L0C previously wrapped its next tick to 3 instead of 13.
G31 arithmetic is unchanged. The bounded cold initialization contract below
corrects ticks 0...2 before `(3,48),(10,16)`. Protected logical sustain clocks
remain unchanged where reference raw counters advance while their emitted
factor holds.

### Volume Lxx loop/end positioning

Enabled volume Lxx uses the existing segment-positioning state on its actual
command tick. Selecting exactly a valid loop end immediately selects its start,
except when key-off already applies and that end is the sustain point. A request
strictly beyond the loop end traverses the tail; after the final point its factor
holds while the logical clock keeps advancing. An explicit envelope reset clears
this escape state; another Lxx establishes a new position. Interior, loop-disabled,
volume-disabled, note-only carry, release/fadeout and source ownership retain
their existing rules. G07 pan gating/positioning and G31 Q8 remain unchanged.

`XMVolumeLxxLoopEndTests` and the public `volume-lxx-loop-end.xm` control pin
command/following ticks, factors, final targets, silent/empty/completed sources,
reset/re-position, both modes/rates and exact whole/window/stream/partition PCM.
Runtime tests pin C target application frames and integer/fractional source
cursors. The legacy frame-clamped Lxx diagnostic is not the semantic clock.
This bounded contract is **CLOSED** by Gregory's merge of PR #538, including its
expressly approved performance exception. That exception applies only to this
contract; cold initialization and broader XM/backend closure remain separate.

### Cold volume before the first point

The bounded contract accepted in PR #539 keeps the zero volume-segment seed at the first
enabled-volume reset until its first point arrives. For `(3,48),(10,16)`, owned
ticks 0...2 emit zero; tick 3 assigns `12288/16384`, then the existing signed Q8
slope applies. ED1 births the source on tick 1 and reaches that point on song
tick 4. Silent PCM sources advance normally; an exact empty route stays empty.
An uninitialized channel gains no source or envelope clock.

The existing envelope timeline owns one local enabled-volume-history flag per
channel. Prior pan-only or disabled-volume processing does not initialize volume;
prior enabled-volume processing remains warm across disabled instruments. Normal
note-only carry retains its pending point. No direct curve evaluator, pan policy,
clock owner, source route, C state or mixer DSP changes.

`XMColdVolumeEnvelopeTests` and the original public ED1 fixture pin both modes
and rates, immediate/ED0/ED1 controls, zero-time and single/segmented points,
disabled/pan history, source/empty ownership and window/partition delivery.
This bounded cold contract is **CLOSED** through PR #539; its scoped performance
exception transfers to no other change. Integrated resource/release qualification
remains OPEN. Warm resets and explicit before-first Lxx follow their separate
intentional policies below; unusual release precedence is unchanged.

### Intentional warm volume reset

**PRESERVE VTX / INTENTIONALLY NOT EMULATED.** An explicit warm enabled-volume
reset adopts the new curve's first represented value before point arrival,
clearing the old slope. Cold initialization above still holds zero; ordinary
note-only entry carries its segment and pending point. Enabled-volume history
survives disabled instruments, while pan-only/disabled-volume history does not
make a channel warm. No universal first-value or zero initialization is implied.

The bounded policy is **CLOSED** through merged
[PR #564](https://github.com/syncomm/voodootrackerx/pull/564).
Production playback is unchanged. Before-first Lxx has its independent policy below;
this policy grants no performance, host callback-safety or release exception.

Measured reference differences are limited to ft2-clone
`87be42543dac82cf802b5bddad917bda62ace131`, not every original DOS FT2 build or
universal tracker intent. In both frequency modes at 44.1/48 kHz, old curve
`(0,20),(12,56),(24,8)` reaches Q8 `8960`, slope `+768`. Note+I02 selects
`(3,48),(10,16)` at row 1 tick 0, frame `5292/5760`: the clone emits Q8 `9728`
with the stale slope; VTX emits `12288`, slope zero, factor `0.75`. Both reach
`12288` at new tick 3 and `11118` at tick 4. Prior negative slope `-1024`
instead gives clone reset `10240`; VTX still gives `12288`. Flat warm control
`(3,37),(10,37)` agrees at `9472` throughout the before-first interval.

In the separate instrument-only retained-source witness, reset targets are
clone `8778/16384` and VTX `12288/16384` at frame `5760`, over the existing
240-frame reset ramp. Neither player physically retriggers the sample or resets
its cursor. Gregory's acceptance of that one A listening pair preferred VTX's
smoother result; the perceived reference attack comes from envelope targets/ramps.
This is pair-specific owner listening acceptance, not general acoustic or
compatibility qualification.

`XMWarmVolumeEnvelopeTests` pins signed Q8 accumulator/slope/pending transitions,
positive/negative history, the flat control, cold-zero contrast, note-only carry,
exact source identity and exact whole/window/stream PCM. Existing cold-envelope,
G31, empty-slot and absent-keymap tests own silent/empty/unavailable route guards.
The runtime-core regression verifies both modes/rates, mono/stereo and both mix
profiles, semantic/final targets, zero planned/applied frame delta and retained
sample identity/cursor/step with the unchanged 5 ms reset. Existing #538/#539,
G31, pan Q8/release, source-completion and headroom guards remain authoritative.

Previously measured actual-host captures matched offline PCM. Four warm-case
captures nevertheless recorded raw
`unexpectedSilentOutputCount=underrunCount=4` during authored cold zero-envelope
silence; the other five captures recorded zero for those counters. These are
historical observations, not fresh host qualification or a resolution of #554
or callback real-time safety. Ordinary/quick ramps, release/fadeout, G06/G07,
G40, exact keymaps, parser/writer and editable-document/Undo authority are unchanged.

### Intentional before-first volume Lxx

**PRESERVE VTX / INTENTIONALLY NOT EMULATED.** An explicit volume `Lxx` seek
before a nonzero first point, including `L00`/`L01`/`L02`, holds its first value. The
first authored point still arrives, and its subsequent signed Q8 slope executes.
This accepted musical policy is independent of warm reset A: cold initialization
without an explicit seek still holds zero under #539; note-only carry is unchanged.

For falling `(3,48),(10,16)`, those seeks emit Q8 `12288` (factor `0.75`),
reach point 0 at tick 3, then emit `11118` at tick 4. `L03`/`L04` are green
controls at `12288`/`11118`. For rising `(3,12),(10,57)`, `L01` holds Q8
`3072` through tick 3, then emits `4717` at tick 4 with slope `+1645`,
reaching the exact second point `14592` at tick 10.

Independent observations in both frequency modes at 44.1/48 kHz are limited to
ft2-clone `87be42543dac82cf802b5bddad917bda62ace131`. Its falling early seeks
backward-extrapolate Q8 `15798`, `14628`, `13458`; rising `L01` leaves a negative
accumulator, clips output to silence, skips point 0 and stays silent until tick 10
(about 180 ms). VTX has active audible PCM from frame 1 under the existing onset
ramp. This intentionally retains a legacy compatibility cost for songs relying
on those clone artifacts. It makes no original DOS FT2 or blanket FT2 equality claim.

Gregory heard no distinguishable difference in the short B listening comparison;
this records indifference, not a preference for either version. Structural
correctness and independent reference evidence justify the accepted policy.
The self-contained synthetic regression
`XMColdVolumeEnvelopeTests.testBeforeFirstLxxHoldsFirstValueAndReachesAuthoredPointWithoutRetrigger`
pins cold birth and warm seek-only command/following frames, Q8 values, audible
targets and exact mapped source identity without fabricated triggers in both
modes/rates. No local reference media or optional handoff is a test dependency.

The bounded codification is **CLOSED** through merged
[#565](https://github.com/syncomm/voodootrackerx/pull/565). Production
playback, #538 loop/end positioning, #539 cold zero, #564 warm reset, G31,
pan Q8/release and G06/G07/G40, Fxx timing, source/keymap/PCM identity, ramps,
runtime/offline/window parity, parser/writer metadata, loaded read-only ownership,
ADR 014 and edit/Undo authority retain their contracts. The
[roadmap](../roadmap.md#physical-idle-and-cold-start-qualification) owns the
separate physical host disposition and integrated v0.5 gates.

## Independently measured reference

Reference: [ft2-clone revision
87be42543dac82cf802b5bddad917bda62ace131](https://github.com/8bitbubsy/ft2-clone/tree/87be42543dac82cf802b5bddad917bda62ace131).
An external observer executes its unchanged loader, replayer, mixer, and WAV
tick path. The source matches a freshly downloaded pinned archive. Only
observed states and PCM inform this contract; no reference implementation,
comments, tables, sample assets, or test vectors are incorporated into VTX.

Independent XM probes use a generated constant sample (`8192 / 32768`), a
256-frame forward loop, Linear frequency mode/interpolation, speed 6, volume
ramping on, amplification 10, master volume 256, and Precise BPM off. BPM 125
and 250 have integral tick lengths at both tested rates. An ordinary native
instrument-only cell at row 3 supplies the non-retriggering reference reset.
The initial VTX probes injected the reset primitive into a prepared plan,
before the adapter gained instrument-only dispatch.

Cases cover descending and ascending envelopes, a released/faded voice,
unchanged base volume, same-cell `C20`, sample default 24, global volume 32,
static pan bytes 32/128/224, and same-cell `8E0`. No audible panning envelope is
needed to distinguish the domains.

| Property | Observation |
| --- | --- |
| Start/order | At frame `N`, the clocks/key/fadeout already have their reset values, with no sample trigger. Same-cell volume/pan writes are included in the target. |
| Domain | Final left/right multipliers, including output volume, envelope, fadeout, global volume, and static pan. A simultaneous pan change distinguishes this from scalar-volume interpolation followed by pan interpolation. |
| Duration | 240 frames at 48 kHz; 220 at 44.1 kHz, at both BPM values. This is consistent with a 5 ms duration truncated to whole frames, not a tick or a fixed frame count. |
| Interpolation | For each side, `current(N + k) = start + (target - start) * k / D`, within Float32 accumulation error. The first sample uses `start`; the endpoint is reached at `N + D`. |
| After completion | The target is held through the rest of that tick. Subsequent envelope targets ramp over a tick (960 or 882 frames at BPM 125). |
| Unchanged target | A flat-envelope reset with unchanged volume/pan needs no output ramp. |

Sample defaults enter FT2's channel-volume state; they are not an additional
independent multiplier there. G01 now uses that same song ownership in VTX,
without changing any reset duration or interpolation rule. The observed stereo
endpoint law also differs from VTX's non-center comparison-profile pan law.
Reset timing and the stereo endpoint law retain their separate boundaries.

## Why the isolated reset overlay was rejected

Consider envelope points `(0,64), (3,16), (20,16)` with a reset at row 3,
BPM 125. The old envelope is 0.25; the semantic initial value is 1. At 48 kHz,
the reset is frame 17280 and its reference ramp ends at frame 17520.

Before the tick-domain correction, VTX's continuously evaluated envelope had
already decreased to 0.9375 after those 240 frames.
A ramp that reached the initial target and then returned to that per-frame
path had to jump from 1 to approximately 0.9375. Ramping to the advancing target
instead changed the measured FT2 endpoint and interpolation law. This was
evidence that semantic progression and audible target cadence needed separate
ownership.

The independently generated constant-PCM probe makes this measurable without
sample-phase differences. Values below are left-channel PCM with matching
center pan and comparison scale, before downstream headroom:

| 48 kHz probe | Maximum adjacent jump |
| --- | ---: |
| VTX before tick-domain correction, at reset | 0.04143204 |
| FT2 reset ramp | 0.00017264 |
| Rejected isolated ramp, returning to VTX one frame after its endpoint | 0.00346706 |

At 44.1 kHz the corresponding rejected return jump is 0.00346050. This is an
external falsification experiment, not a shipped candidate or listening
acceptance. FT2 holds its initial target until the next tick, then ramps toward
0.75. The old VTX path immediately followed its continuously advancing
envelope. Extending that isolated ramp only moved the return boundary.

That rejection required one carried final-output authority alongside the semantic
clock. The shared implementation above now carries both ordinary and reset
transitions without returning to a second envelope-output mode.

## Ordinary target cadence: measured contract

Independent constant-PCM probes through the same unchanged pinned reference
cover rising, falling and flat segments, held sustain, release from sustain,
fadeout with and without an envelope, reset followed by advancement/release,
quiet sample/channel/global volume, static center/non-center pan, and coincident
volume/pan/global writes. Each render reloads its generated XM. The reference
profile remains stereo Float32, Linear frequency mode/interpolation,
amplification 10, master 256, ramping on, Precise BPM off. Only external
observation/stimulus code changes; no reference implementation text, tables or
assets enter VTX. Source provenance is checked against the pinned archive.

| Rate / BPM | Ordinary target interval and ramp duration | Reset duration |
| --- | ---: | ---: |
| 48000 / 125 | 960 frames | 240 frames |
| 44100 / 125 | 882 frames | 220 frames |
| 48000 / 250 | 480 frames | 240 frames |
| 44100 / 137 | 804 frames | 220 frames |

For these probes the ordinary interval/duration is
`floor(sampleRate * 2.5 / BPM)`. A BPM command changes that interval on its own
row; changing speed changes ticks per row, not the tick interval. This measures
the reference's **Precise BPM off** profile, not permission to replace VTX's
accepted fractional frame timeline or change Fxx behavior.

At tick frame `N`, semantic processing precedes target publication. Changed
envelope/fadeout targets interpolate final L/R over that tick, using the
previous target at `N` and reaching the new target at `N + D`, within Float32
accumulation error. Identical targets produce no new ramp; flat/sustain output
holds. On leaving sustain without fadeout, the release tick retains the sustain
value; the following tick publishes the next segment value. Fadeout can change
the release tick's target even when the envelope value is unchanged.

For a rising `(0,16), (4,64)` envelope at 48000/125, envelope target factors
at frames `0, 960, 1920, 2880, 3840` are
`0.25, 0.4375, 0.625, 0.8125, 1`. The ramp published at 960 starts at 0.25;
its quarter, half and three-quarter factors are `0.296875, 0.34375, 0.390625`,
and it completes at 1920. The falling control reverses those factors. These
are target-domain values, before channel/global volume and pan.

The prior reset probe now has a pinned handoff: publish 1 at 17280, ramp from
0.25 for 240 frames, hold through 18239, then publish 0.75 at 18240 and ramp
for 960 frames. There is no return to a continuously evaluated audible
envelope at 17520. Semantic advancement must remain independent of this hold.

### Target composition and coincident writers

Measured reference targets combine the channel's current output volume,
envelope, released fadeout, the global volume visible while processing that
channel, and static pan. FT2 does not multiply sample/header volume a second
time. G01 uses the same volume ownership in VTX:

```text
plannedGain = outputChannelVolume/64 * globalVolume/64
targetL/R = plannedGain * semanticEnvelope * semanticFadeout * existingPanLawL/R
```

Retain current clamps, cached sample-header defaults and profile pan laws.
XM pan-envelope displacement joins the target pan as described under G06.
Downstream headroom is absent from the voice target.

Coincident `C20` uses the new volume and envelope value in **one quick target**
(240/220 frames); an ordinary `8xx` or same-channel `Gxx` uses the tick-length
target. A reset plus volume-column volume and `8xx` includes both new values
in its quick target. Therefore neither an unconditional tick ramp nor applying
the old scalar/pan micro-ramps beneath a final-output ramp matches these cases.

Cross-channel `Gxx` is order-sensitive in the reference: a reset on channel 0
sees the old global value when channel 1 changes it later that tick; reversing
the channels includes the new global value immediately. At 48000/125 with
channel volume 32, pan byte 224 and `G20`, the former reset targets L/R
`0.17677307 / 0.46770477`; the latter targets
`0.08838654 / 0.23385239`. Both see the new global value on the following tick.
This is separate ordering evidence, not authorization to redesign VTX global
volume or channel traversal.

An instrument-only cell with `K00` does not exercise an envelope reset in the
reference: the envelope retains its position and release/fadeout runs. Do not
use that cell to infer ordering for an explicitly injected reset plus release,
or infer note-only behavior from this characterization.

G24 extends this release contract to note97+instrument and raw K00 ordinary-note
suppression. Owner selection → one release → admitted cached restore → writers
uses the existing output transition; channel finalization runs once. Source-less
release state is folded into the first route alongside existing immediate/G23
reset facts. No additional ramp, source, or envelope/fadeout clock is created.
See the volume-ownership note for exact masked-tick and cold-state rules.

### Interruption is not an assumed continuity rule

At the tested valid tempos, ordinary ramps finish by the next tick and quick
ramps finish earlier. To observe overlap independently, an external driver
also delivers the next ordinary tick after rendering only part of the previous
tick. This is a controlled early-delivery experiment, not a reachable XM tempo
claim. The unchanged reference rebases from the **previous target**, not its
currently interpolated gain, even when the next target is unchanged.

For the reset above, delivering the next tick after 120 frames starts the new
L ramp at `0.70710754` toward `0.53033066`; the last rendered L multiplier was
`0.43973341`. Interrupting an ordinary falling ramp halfway likewise starts
at its previous target `0.57452488`, not the last rendered `0.64095573`.
Do not substitute a smoother rebase rule and call it measured reference parity.

## Semantic prerequisites and remaining output boundary

The original output-only characterization stopped at three independent
semantic defects. This table preserves the measured pre-correction baseline;
the shared tick contract above replaces those semantic approximations.

| Control | Reference observation | Pre-correction VTX authority |
| --- | --- | --- |
| Flat envelope, fadeout 1024, release at 11520 (48000/125) | Fadeout target is `31/32` on release, then `30/32`, `29/32`, etc.; each change ramps for 960 frames. | Release begins at 1; C subtracts per frame using `1024 / 65536 / 960`. One tick later the carried value is about `0.98437876`, rather than the reference's next target `0.9375`. |
| Same fadeout with envelope disabled | Key-off also sets base/output volume to zero; output reaches zero in 240 frames. Fadeout continues semantically. A later `C40` exposes its reduced value again. | Key-off retains channel volume and audibly fades with the same continuous approximation as the enabled-envelope case. |
| Carried envelope across `FFA` (125 to 250 BPM) | Envelope advances one tick every 480 frames after the command. | Points were converted to frames at trigger; the C clock still advances through those original frame distances. Sampling it at new tick boundaries advances only half a former tick. |

These are not errors that an output ramp can repair without changing semantic
targets or introducing a second envelope/fadeout authority. Non-integral
segments also show reference tick-value quantization: `(0,64), (3,32)` yields
Q8 values `16384, 13654, 10924, 8192`, distinct from VTX's continuous linear
evaluation. Derive any eventual arithmetic independently from observations;
do not import reference tables or implementation structure.

The semantic prerequisites retain the existing frame plan and point arithmetic.
The shared audible implementation above consumes those values unchanged. It
recovers transition intent from typed accepted writes before C gain events erase
command identity. It never multiplies an interpolated scalar ramp by a second
interpolated envelope ramp. Carried state and exact-frame runtime/offline tests
cover that boundary; maintainer listening remains required before merge.

## Cuts and retained boundaries

The reference `EC0` control sets semantic volume to zero immediately but ramps
audible output over the same 240/220-frame quick interval. Thus `EC0` is not
evidence that every semantic cut must be an instantaneous PCM stop. VTX's
existing immediate cut remains a separate compatibility boundary; this finding
does not authorize changing it or applying reset smoothing to transport stops.
The reference's explicit `stopVoice` control produces zero PCM from its exact
application frame, confirming that an immediate-stop path is distinct from
the `EC0` volume command.

Generic 32-frame gain/pan ramps, replacement timing, onset behavior, generic
frame envelopes, headroom policies, and explicit-trigger default-volume behavior
retain their contracts. Managed XM factor updates use the single final-output
state described above for ordinary and reset transitions, including instrument-only
restoration and note-only carry. G06 uses the same output state. Bounded G07,
G40, normal-domain pan Q8 and logical sustain/release have their respective
accepted contracts. Broader pan/output and FT2 mixer qualification remains open.


## G04 ECx retained source and quick output

At the actual in-row ECx tick, the existing channel-volume pass assigns base
and output volume zero. EC0 runs after row-entry writers; nonzero ECx runs
following that tick's volume-column slide. Row snapshots therefore never expose
EC3's future zero at tick zero. Effective same-row Fxx speed owns admission:
x at or beyond speed does nothing. A valid source-less cut may zero channel
controls, but its command diagnostic retains `noActiveVoice` and creates no PCM.

The typed `ecxNoteCut` volume diagnostic joins the existing final-output timeline.
For an existing source, it publishes one quick zero target over
`max(1, floor(sampleRate * 0.005))` frames: 220 at 44.1 kHz, 240 at 48 kHz. Quick volume
keeps the established previous-target interpolation; reset alone rebases from
current audible output. G05B admits represented sources at birth, so ECx no
longer reconstructs a prior generic audible seed. A same-frame newborn EC0
publishes its actual zero target immediately, starts silent and never
seeds a fabricated fade from header gain. Identical targets retain C deduplication.
Scalar metadata creates no additional generic 32-frame audible ramp.

ECx neither releases the key nor retires a generation. Envelope clocks, pitch
eligibility, source reconstruction and indexed/scan window continuations keep
the exact sample identity, cursor/direction and step history. Later Cxx can
reveal progressed PCM without another trigger or header multiplier. Natural
sample completion, exact empty-route source stops, retrigger retirement,
ordinary replacement and internal hard stop retain their existing boundaries.
The runtime `note_cut` category remains a dispatch/association observation;
`xm_audible_output_target` owns its C output publication. The indexed `noteCut`
entry likewise remains diagnostic and performs no separate gain write.

Original synthetic tests cover both frequency modes and rates, fade interiors
and endpoints, blank-row/Cxx recovery, source/cursor/key continuity, ping-pong
motion, effective speeds/channel order, column slides and later pitch writes,
newborn cuts, natural completion, replacement, and cold/empty/unavailable routes.
Whole, indexed, scan and explicit frame-split PCM agree exactly on these controls.
Runtime tests also preserve explicit hard stop and exact application frames.

External replay of the same original XMs through pinned ft2-clone
`87be42543dac82cf802b5bddad917bda62ace131` confirms ordinary EC0/EC3 timing,
5 ms shape, retained source/recovery and cold/newborn EC0 silence in both modes
at both rates. The matching CoreAudio 48 kHz PCM16 capture agrees exactly with
offline. These are bounded controls, not general reference-audio bit parity:
reference Float32 accumulation/interpolation residuals remain, and exhaustive
envelope/global/pan/other-writer combinations are not source-confirmed here.
G02 onset, G03 retirement, G05 final-output admission, G21 offline E9/Rxy
retirement and G32 autovibrato are closed under their separate bounded contracts.
G40 pan law and the
[C4 musical-study host/offline comparisons](#bounded-musical-study-numerical-difference)
have their own accepted scopes. The [closure matrix](../ft2-xm-closure-matrix.md)
tracks broader interactions and the applicable delivery bounds.
