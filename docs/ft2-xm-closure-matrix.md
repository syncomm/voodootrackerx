# FT2/XM closure matrix

## Supported target and authority

The milestone asks: **what would still make a supported XM sound or behave
observably differently in FT2?** The milestone is **open**. This evidence-only
matrix changes no playback behavior, admission rule, file format, or ADR.
Current statuses incorporate merged main through [PR #583](https://github.com/syncomm/voodootrackerx/pull/583)
and the [bounded independent C1 audit](reports/v0.5.0-alpha.1-cross-family-audit.md).
The original 2026-10-01 audit at `7ec40947af0e15a22a8ec7227ac88c535714bef6`
remains historical prevalence/evidence. Integrated C3/C4 qualification is still open.

The target is loaded original FT2/XM with exact instrument/keymap/sample identity,
including declared empty routes, Linear mode and the loaded Amiga paths below.
Editable documents retain their existing Linear subset. Original FT2 commands
listed as gaps require implementation or an accepted, scoped deferral before
closure; today's `Deferred` support label alone is insufficient. MOD reading,
read-only loaded-source ownership, and [ADR 014](decisions/014-loaded-xm-editable-copy-planning.md)
remain protected. OpenMPT extensions, native editable Amiga creation and callback
RT-safety work are separate contracts.

Production code and tests define current behavior; [effect support](xm-effect-support.md)
defines command-family support and [the roadmap](roadmap.md) defines sequencing.
ADR 014 owns editable-copy admission. Reference
observations use pinned ft2-clone
[`87be42543dac82cf802b5bddad917bda62ace131` replayer](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c)
and [audio host/mixer integration](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_audio.c).
An external observer executes its unchanged loader, tick dispatch and mixer,
with stereo Float32, Linear interpolation, volume ramping on, amplification 10,
master volume 256 and Precise BPM off. VTX comparisons use the matching FT2
profile, gain 1 and integral 125-BPM tick lengths at 48/44.1 kHz. This is a pinned
reference experiment, not a claim about every clone configuration.

Each status cell uses exactly one canonical label. Support, parameter memory,
pitch mode, scope and acceptance evidence are separate dimensions; a Closed
slice never closes a wider parent or the Release gates. Known-difference notes
state whether behavior is intentionally retained or remains unresolved.

| Status | Meaning |
| --- | --- |
| Closed | The specified, tested bounded contract is complete. |
| Partial | A substantial foundation exists; a named portion remains open. |
| Open | Required behavior has a confirmed missing/incorrect path. |
| Known difference | A demonstrated difference, with intentional or unresolved disposition in notes. |
| Needs characterization | Evidence does not yet classify or decide the behavior. |
| Outside v1 | An explicitly excluded extension or non-target behavior. |

## Closed foundations

The [bounded #516 live-entry/user-Loop contract](design/user-pattern-loop-continuation.md)
is CLOSED through merged [PR #552](https://github.com/syncomm/voodootrackerx/pull/552)
and the [closed issue](https://github.com/syncomm/voodootrackerx/issues/516).
Cold selected-origin preparation, executed state/source continuation and precise
C-head transport are qualified within that contract. The related
[ordinary continuation contract](design/ordinary-cold-start-continuation.md)
covers finite playback and the bounded authored-cycle follow-up in
[#556](https://github.com/syncomm/voodootrackerx/pull/556).
The mixed resource profile retains its original scope. Integrated resource and
release gates remain OPEN, and ADR 015 stays PROPOSED with the physical 8 GiB
study deferred. Historical proof rows retain the evidence and dependencies at
their original verification boundary. The current classifications below govern
the integrated qualification obligations.

Each row closes only its stated scope. Detailed numerical/source proof remains linked below.

| Bounded behavior | Status | Verified in plain English | Technical verification |
| --- | --- | --- | --- |
| G39A Bx-fed ramp-tremolo phase consumption | Closed | Ramp tremolo consumes the correct modulation phase, including shared volume-column writes; both modes and rates are verified. | [Ramp-tremolo phase tests](../tests/vtx_render_bounded_xm/BxTremoloPhaseTests.swift); [Detailed G39A verification](#proof-g39a-bx-fed-ramp-tremolo-phase-consumption) |
| G39B Linear vibrato native-word output | Closed | Linear vibrato projects native-word output without changing stored pitch, source identity or Amiga behavior. | [Linear vibrato output tests](../tests/vtx_render_bounded_xm/LinearVibratoNativeWordTests.swift); [Detailed G39B verification](#proof-g39b-linear-vibrato-native-word-output) |
| G01 sample-header/channel-volume ownership | Closed | Header volume supplies a channel default once; silent PCM keeps advancing and can become audible later. | [Header/channel volume tests](../tests/vtx_render_bounded_xm/XMVolumeOwnershipTests.swift); [Detailed G01 verification](#proof-g01-sample-header-channel-volume-ownership) |
| G02 new-source onset | Closed | New notes fade in without delaying their source birth or moving sample cursor. | [New-note onset tests](../tests/vtx_render_bounded_xm/NewSourceOnsetTests.swift); [Detailed G02 verification](#proof-g02-new-source-onset) |
| G03 displaced-song-source retirement | Closed | Replaced notes retire smoothly while their own pitch, cursor and deadline remain independent. | [Source-retirement tests](../tests/vtx_render_bounded_xm/SongSourceRetirementTests.swift); [Detailed G03 verification](#proof-g03-displaced-song-source-retirement) |
| G04 ECx retained-source note cut | Closed | A note cut silences output while retaining the sample cursor for later volume recovery. | [Retained-source cut tests](../tests/vtx_render_bounded_xm/ECxRetainedSourceTests.swift); [Detailed G04 verification](#proof-g04-ecx-retained-source-note-cut) |
| G05 represented-XM final-output admission | Closed | All represented XM sources use one final output-gain path, including sources born silent. | [Accepted output-gain contract (PR #512)](https://github.com/syncomm/voodootrackerx/pull/512); [Final-output qualification](#proof-g05-represented-xm-final-output-admission) |
| G32 instrument autovibrato | Closed | Instrument vibrato composes independently with effect vibrato under the accepted VTX arithmetic policy. | [Accepted policy (PR #507)](https://github.com/syncomm/voodootrackerx/pull/507); [Arithmetic and reference differences](design/xm-final-pitch-publication.md#compatibility-disposition-separate-from-architecture-approval); [Autovibrato qualification](#proof-g32-instrument-autovibrato) |
| G33 Pxy panning slide | Closed | Panning slides move stored pan at the correct ticks and remember their own parameter; pan-envelope differences remain separate. | [Panning-slide tests](../tests/vtx_render_bounded_xm/PanningSlideTests.swift); [Detailed G33 verification](#proof-g33-pxy-panning-slide) |
| G34 Txy tremor | Closed | Tremor alternates audible and muted output with remembered timing, without changing base volume or restarting the sample. | [Tremor tests](../tests/vtx_render_bounded_xm/TremorTests.swift); [Detailed G34 verification](#proof-g34-txy-tremor) |
| G36 E3x glissando | Closed | Glissando quantizes audible tone slides while preserving continuous pitch state. The bounded live selected-origin contract is closed separately through #552. | [Glissando tests](../tests/vtx_render_bounded_xm/GlissandoTests.swift); [Detailed G36 verification](#proof-g36-e3x-glissando) |
| G37A initial/default-origin E6x slice | Closed | Initial/default-origin and direct cold-range loops work. The live selected-order consumer has separate bounded acceptance through #552. | [Initial loop-state tests](../tests/vtx_render_bounded_xm/ImplicitPatternLoopTests.swift); [Detailed G37A verification](#proof-g37a-initial-default-origin-e6x-slice) |
| G37 cold live entry and explicit user Loop | Closed | Cold selected-origin preparation, executed state/source continuation and C-head transport are accepted through merged #552. Integrated resource and release obligations remain open. | [Bounded #516 contract](design/user-pattern-loop-continuation.md); [ordinary continuation](design/ordinary-cold-start-continuation.md); [traversal policy](xm-effect-support.md#bounded-g38b-pattern-local-loop-and-traversal-policy) |
| G35 ordinary EEx | Closed | Ordinary pattern delay extends real tick dispatch without re-entering the row; unusual release combinations remain separate. | [Pattern-delay tests](../tests/vtx_render_bounded_xm/PatternDelayTests.swift); [Detailed G35 verification](#proof-g35-ordinary-eex) |
| G38A local pending-position precedence | Closed | Combined jump, break, loop and delay commands preserve channel-ordered traversal and source frames. | [Traversal-precedence tests](../tests/vtx_render_bounded_xm/TraversalPrecedenceTests.swift); [Detailed G38A verification](#proof-g38a-local-pending-position-precedence) |
| G38B pattern-local composition and safe traversal | Closed | Pattern-local loop counters and safe traversal bounds are verified; intentional reference inheritance differences are documented. | [Pattern-local loop tests](../tests/vtx_render_bounded_xm/ImplicitPatternLoopTests.swift); [Detailed G38B verification](#proof-g38b-pattern-local-composition-and-safe-traversal) |
| G35B-Q2 offline source admission | Closed | Bounded offline rendering admits sequential generations without exceeding simultaneous-source capacity; process RSS remains unresolved. | [Offline source-admission tests](../tests/vtx_render_bounded_xm/OfflineSourceAdmissionTests.swift); [Detailed G35B-Q2 verification](#proof-g35b-q2-offline-source-admission) |
| G06 audible pan-envelope factor | Closed | Pan envelopes affect final left/right gain; fractional arithmetic and sustain-release clocks remain separate. | [Pan-envelope tests](../tests/vtx_render_bounded_xm/XMPanningEnvelopeTests.swift); [Detailed G06 verification](#proof-g06-audible-pan-envelope-factor) |
| Normal-domain pan-envelope Q8 / point 64 | Closed | Signed Q8, playback-only endpoint 63, exact arrival/carry and both-mode/rate delivery are locally qualified. G06 remains bounded in both profiles; extreme output and pan clocks remain separate. | [Bounded pan policy and public recipe](design/xm-reset-output-ramp.md#bounded-normal-domain-pan-envelope-q8); [Pan tests](../tests/vtx_render_bounded_xm/XMPanningEnvelopeTests.swift) |
| G07 Lxx panning-envelope positioning | Closed | Lxx positions the pan envelope using the sounding instrument’s volume-sustain flag; other pan-envelope differences remain separate. | [Pan-position tests](../tests/vtx_render_bounded_xm/XMPanningEnvelopeTests.swift); [Detailed G07 verification](#proof-g07-lxx-panning-envelope-positioning) |
| Nonzero Fxx speed/BPM from command-row tick 0, including channel precedence | Closed | Nonzero speed and tempo changes take effect on their command row; F00 follows its separate intentional safe policy. | [Speed/tempo timing verification](#proof-nonzero-fxx-speed-bpm-from-command-row-tick-0-including-channel-precedence) |
| F00 safe zero-speed policy | Closed | F00 preserves positive timing, nonzero channel writers, bounded traversal and source/output identity against blank controls. The bounded codification is accepted through merged #572. | [PR #572](https://github.com/syncomm/voodootrackerx/pull/572); [Policy and reference limits](xm-effect-support.md#intentional-f00-safe-zero-speed-policy); [F00 tests](../tests/vtx_render_bounded_xm/F00SafeTimingPolicyTests.swift) |
| Linear regular/fine/tone units, extra-fine units and volume-column Fx/F0 | Closed | Linear pitch-slide units and volume-column tone-slide units are verified; memory and interaction scope are separate. | [Portamento Scaling tests](../tests/vtx_render_bounded_xm/PortamentoScalingTests.swift); [Detailed linear regular/fine/tone units, extra-fine units and volume-column fx/f0 verification](#proof-linear-regular-fine-tone-units-extra-fine-units-and-volume-column-fx-f0) |
| Amiga note lookup/finetune, 2xx and effect-column 3xx/300 scaling | Closed | Amiga note/tuning lookup and ordinary downward/tone-slide scaling match the bounded reference controls. | [Amiga lookup and slide verification](#proof-amiga-note-lookup-finetune-2xx-and-effect-column-3xx-300-scaling) |
| Regular 1xx/2xx directional memory admission | Closed | Up/down pitch-slide memory changes only when a slide executes; speed-one rows do not seed or replace it. | [Regular Portamento Memory Admission tests](../tests/vtx_render_bounded_xm/RegularPortamentoMemoryAdmissionTests.swift); [Detailed regular 1xx/2xx directional memory admission verification](#proof-regular-1xx-2xx-directional-memory-admission) |
| Integer 4xy/E4x and 7xy/E7x modulation, nibble memory and controls; 6xy/600 shared nonzero-tick slide | Closed | Integer vibrato/tremolo, shared volume-column modulation and volume-slide composition have bounded in-song proofs. | [Vibrato Foundation tests](../tests/vtx_render_bounded_xm/VibratoFoundationTests.swift); [Detailed integer 4xy/e4x and 7xy/e7x modulation, nibble memory and controls verification](#proof-integer-4xy-e4x-and-7xy-e7x-modulation-nibble-memory-and-controls-6xy-600-shared-nonzero-tick-slide) |
| Channel-owned envelope/release clocks, integer fadeout, silent declared routes and non-retrigger reset | Closed | Channel envelopes, release and integer fadeout retain silent routes and reset ownership; warm reset and before-first Lxx follow independent intentional policies. Pan differences remain separate. | [XMEnvelope Semantic tests](../tests/vtx_render_bounded_xm/XMEnvelopeSemanticTests.swift); [Detailed channel-owned envelope/release clocks, integer fadeout, silent declared routes and non-retrigger reset verification](#proof-channel-owned-envelope-release-clocks-integer-fadeout-silent-declared-routes-and-non-retrigger-reset) |
| One final-L/R authority for managed voices: ordinary tick targets, quick volume/reset targets, deduplication and window carry | Closed | Managed voices share one final stereo target and continuation history across output windows. | [XMAudible Output tests](../tests/vtx_render_bounded_xm/XMAudibleOutputTests.swift); [Detailed one final-l/r authority for managed voices: ordinary tick targets, quick volume/reset targets, deduplication and window carry verification](#proof-one-final-l-r-authority-for-managed-voices-ordinary-tick-targets-quick-volume-reset-targets-deduplication-and-window-carry) |
| Explicit mapped triggers/default caches, instrument-only reset, ordinary note-only routing and carried state | Closed | Explicit mapped triggers, instrument-only resets and note-only carry preserve exact sample identity. | [Note Only Routing tests](../tests/vtx_render_bounded_xm/NoteOnlyRoutingTests.swift); [Detailed explicit mapped triggers/default caches, instrument-only reset, ordinary note-only routing and carried state verification](#proof-explicit-mapped-triggers-default-caches-instrument-only-reset-ordinary-note-only-routing-and-carried-state) |
| Loaded absent-keymap ordinary routing | Closed | Merged #559 requires exact routing for ordinary notes and tone targets, including loaded short/partial XM headers. Nil-map PCM admits no new source, mapped-empty cut or fallback. Policy B grants no read-only exception. | [PR #559](https://github.com/syncomm/voodootrackerx/pull/559); [Policy B and legacy resolver boundary](xm-effect-support.md#absent-keymap-compatibility-gap); [Strict routing tests](../tests/vtx_render_bounded_xm/OrdinaryAbsentKeymapTests.swift) |
| Loaded Clear Song Data bridge and editable XM writer admission | Closed | Merged #560 refuses a retained nil-map/PCM palette at availability, confirmation and factory admission. Merged #561 independently refuses represented PCM with nil routing before export. Neutral sampleless instruments and exact dense/sparse maps retain their supported scope. | [PR #560](https://github.com/syncomm/voodootrackerx/pull/560); [PR #561](https://github.com/syncomm/voodootrackerx/pull/561); [Writer contract](design/editable-document-save-export-model.md#export-xm) |
| Seeded A00/500 memory and nonzero Axy/5xy slide scheduling; fine volume-column 8x/9x tick 0 | Closed | Volume slides replay their shared parameter and restore held output at the correct ticks. | [Volume-slide memory and scheduling verification](#proof-seeded-a00-500-memory-and-nonzero-axy-5xy-slide-scheduling-fine-volume-column-8x-9x-tick-0) |
| G08 ordinary volume-column 6x/7x timing | Closed | Volume-column slides run on nonzero ticks; tick zero and speed-one rows preserve volume. | [Volume Column Slide Timing tests](../tests/vtx_render_bounded_xm/VolumeColumnSlideTimingTests.swift); [Detailed G08 verification](#proof-g08-ordinary-volume-column-6x-7x-timing) |
| G09 volume-column Dx/Ex timing and D0/E0 | Closed | Volume-column panning slides preserve the distinct left/right zero-amount behavior. | [Volume Column Pan Slide Timing tests](../tests/vtx_render_bounded_xm/VolumeColumnPanSlideTimingTests.swift); [Detailed G09 verification](#proof-g09-volume-column-dx-ex-timing-and-d0-e0) |
| G11 volume-column Cx stored-pan mapping | Closed | Volume-column panning sets the documented stored-pan positions with the correct writer order. | [Volume Column Panning Mapping tests](../tests/vtx_render_bounded_xm/VolumeColumnPanningMappingTests.swift); [Detailed G11 verification](#proof-g11-volume-column-cx-stored-pan-mapping) |
| G10 volume-column Ax/Bx shared vibrato | Closed | Volume-column vibrato speed/depth share effect-vibrato memory and dispatch in the verified order. | [Volume Column Vibrato tests](../tests/vtx_render_bounded_xm/VolumeColumnVibratoTests.swift); [Detailed G10 verification](#proof-g10-volume-column-ax-bx-shared-vibrato) |
| G12 nonzero Hxy timing and channel-turn publication | Closed | Global-volume slides update channel output in execution order without rewriting earlier targets. | [Global Volume Slide Timing tests](../tests/vtx_render_bounded_xm/GlobalVolumeSlideTimingTests.swift); [Detailed G12 verification](#proof-g12-nonzero-hxy-timing-and-channel-turn-publication) |
| G13 H00 effect-memory replay | Closed | Seeded H00 replays global-slide memory; its unseeded reference-only refresh is retained separately. | [Global Volume Slide Memory tests](../tests/vtx_render_bounded_xm/GlobalVolumeSlideMemoryTests.swift); [Detailed G13 verification](#proof-g13-h00-effect-memory-replay) |
| G14 cold A00 base-to-output restoration | Closed | Cold A00 restores base volume to held output without inventing parameter history. | [Cold A00 tests](../tests/vtx_render_bounded_xm/ColdA00Tests.swift); [Detailed G14 verification](#proof-g14-cold-a00-base-to-output-restoration) |
| Cold 600 local-publication intent | Closed | Cold 600 preserves the causal output refresh even when the local value is unchanged. | [Cold600 tests](../tests/vtx_render_bounded_xm/Cold600Tests.swift); [Detailed cold 600 local-publication intent verification](#proof-cold-600-local-publication-intent) |
| G15 cold Linear 500 independent halves and local publication | Closed | Cold Linear 500 handles pitch and volume independently; it does not fabricate memory. | [Cold500 tests](../tests/vtx_render_bounded_xm/Cold500Tests.swift); [Detailed G15 verification](#proof-g15-cold-linear-500-independent-halves-and-local-publication) |
| G16 EA0/EB0 directional fine-volume memory and cold publication | Closed | Fine volume slides remember upward/downward amounts independently and restore cold output correctly. | [Fine Volume Memory tests](../tests/vtx_render_bounded_xm/FineVolumeMemoryTests.swift); [Detailed G16 verification](#proof-g16-ea0-eb0-directional-fine-volume-memory-and-cold-publication) |
| G17 Linear E10/E20 directional fine-pitch memory and cold restoration | Closed | Linear fine pitch slides preserve directional memory and meaningful cold restoration; dummy source-less clamps are excluded. | [Fine Pitch Memory tests](../tests/vtx_render_bounded_xm/FinePitchMemoryTests.swift); [Detailed G17 verification](#proof-g17-linear-e10-e20-directional-fine-pitch-memory-and-cold-restoration) |
| G18 Linear X10/X20 directional extra-fine memory and cold restoration | Closed | Linear extra-fine slides preserve independent directional memory and meaningful cold restoration; dummy source-less clamps are excluded. | [Extra Fine Pitch Memory tests](../tests/vtx_render_bounded_xm/ExtraFinePitchMemoryTests.swift); [Detailed G18 verification](#proof-g18-linear-x10-x20-directional-extra-fine-memory-and-cold-restoration) |
| Gxx channel-turn fresh-trigger and held-target publication | Closed | Global-volume writes reach new and held sources in channel order; later writers do not backfill earlier targets. | [Global Volume Publication tests](../tests/vtx_render_bounded_xm/GlobalVolumePublicationTests.swift); [Detailed gxx channel-turn fresh-trigger and held-target publication verification](#proof-gxx-channel-turn-fresh-trigger-and-held-target-publication) |
| G19 E90 row-entry trigger | Closed | E90 restarts on row entry using the exact retained route and the documented note/instrument carry rules. | [Note Only Routing tests](../tests/vtx_render_bounded_xm/NoteOnlyRoutingTests.swift); [Detailed G19 verification](#proof-g19-e90-row-entry-trigger) |
| G20 Rxy independent nibble memory resolution | Closed | Rxy remembers repeat interval and volume-change mode independently, with source/empty/released routing controls. | [Repeat-memory tests](../tests/vtx_render_bounded_xm/RxyNibbleMemoryTests.swift); [Detailed G20 verification](#proof-g20-rxy-independent-nibble-memory-resolution) |
| G21 Rxy persistent counter, invocation timing and semantic carry | Closed | Rxy repeat timing and channel-state carry are verified; never-initialized silent bookkeeping is an explicit exclusion. | [Repeat timing/carry tests](../tests/vtx_render_bounded_xm/RxyNibbleMemoryTests.swift); [Detailed G21 verification](#proof-g21-rxy-persistent-counter-invocation-timing-and-semantic-carry) |
| G21 offline E9/Rxy outgoing-source retirement | Closed | Offline retriggers retire the exact outgoing source while preserving its cursor and the new source’s independent onset. | [Retrigger retirement contract](design/xm-reset-output-ramp.md#g21-offline-e9r-outgoing-source-retirement); [Retrigger retirement qualification](#proof-g21-offline-e9-rxy-outgoing-source-retirement) |
| G22 Rxy exact integer volume modes | Closed | All Rxy volume-change modes use verified integer arithmetic over the allowed volume range. | [Repeat-volume arithmetic tests](../tests/vtx_render_bounded_xm/RxyVolumeArithmeticTests.swift); [Detailed G22 verification](#proof-g22-rxy-exact-integer-volume-modes) |
| G23 instrument-only ED1...EDF retained-note dispatch | Closed | Delayed instrument-only notes select and reset the retained route at actual dispatch, not at row entry. | [Delayed instrument-only tests](../tests/vtx_render_bounded_xm/DelayedInstrumentOnlyTests.swift); [Detailed G23 verification](#proof-g23-instrument-only-ed1-edf-retained-note-dispatch) |
| G24 note97 / Kxx / instrument / volume-pan precedence | Closed | Key-off, instrument defaults and volume/pan writes follow the verified bounded precedence; unusual delayed cases remain. | [Key-off precedence tests](../tests/vtx_render_bounded_xm/NoteOffPrecedenceTests.swift); [Detailed G24 verification](#proof-g24-note97-kxx-instrument-volume-pan-precedence) |
| G25 Linear 0xy in-range tick ordering | Closed | Linear arpeggio selects the correct note on each tick while retaining the source and effective row speed. | [Linear Arpeggio Ordering tests](../tests/vtx_render_bounded_xm/LinearArpeggioOrderingTests.swift); [Detailed G25 verification](#proof-g25-linear-0xy-in-range-tick-ordering) |
| G26 Amiga 0xy quantized in-range pitches | Closed | Amiga arpeggio combines the same tick phase with its own tuned note lookup and octave crossings. | [Amiga Arpeggio tests](../tests/vtx_render_bounded_xm/AmigaArpeggioTests.swift); [Detailed G26 verification](#proof-g26-amiga-0xy-quantized-in-range-pitches) |
| G32A-0R retained-source arpeggio row handoff | Closed | Arpeggio row handoff restores the correct retained pitch before later writers without restarting the source. | [Arpeggio Row Handoff tests](../tests/vtx_render_bounded_xm/ArpeggioRowHandoffTests.swift); [Detailed G32A-0R verification](#proof-g32a-0r-retained-source-arpeggio-row-handoff) |
| G27 Amiga 1xx in-range upward slides | Closed | Amiga upward slides use the verified scale and execution-based memory; extreme arithmetic is covered separately. | [Amiga Portamento Up tests](../tests/vtx_render_bounded_xm/AmigaPortamentoUpTests.swift); [Detailed G27 verification](#proof-g27-amiga-1xx-in-range-upward-slides) |
| G28 Amiga 5xy and volume-column Fx consumers | Closed | Amiga combined tone/volume slides and volume-column tone slides share the established tone and volume authorities. | [Amiga Tone Portamento Consumer tests](../tests/vtx_render_bounded_xm/AmigaTonePortamentoConsumerTests.swift); [Detailed G28 verification](#proof-g28-amiga-5xy-and-volume-column-fx-consumers) |
| Ordinary-trigger tone-target lifetime | Closed | Ordinary sample replacement preserves the latent tone-slide target until an explicit tone command replaces it. | [Ordinary Trigger Tone Target Lifetime tests](../tests/vtx_render_bounded_xm/OrdinaryTriggerToneTargetLifetimeTests.swift); [Detailed ordinary-trigger tone-target lifetime verification](#proof-ordinary-trigger-tone-target-lifetime) |
| Tone-portamento direction latch | Closed | Tone slides retain their historical direction latch independently of target, speed and ordinary pitch writers. | [Tone Portamento Direction Latch tests](../tests/vtx_render_bounded_xm/TonePortamentoDirectionLatchTests.swift); [Detailed tone-portamento direction latch verification](#proof-tone-portamento-direction-latch) |
| G29 Amiga E1x/E2x, X1x/X2x and same-cell E5x | Closed | Amiga fine/extra-fine slides and same-note finetune changes preserve distinct memory and trigger ownership. | [Amiga Fine Extra Fine Finetune tests](../tests/vtx_render_bounded_xm/AmigaFineExtraFineFinetuneTests.swift); [Detailed G29 verification](#proof-g29-amiga-e1x-e2x-x1x-x2x-and-same-cell-e5x) |
| G30A valid-domain Linear quantization and shared period-to-step conversion | Closed | Linear pitch quantization and shared period-to-step conversion are verified across the bounded tuning domain. | [Bounded Pitch Conversion tests](../tests/vtx_render_bounded_xm/BoundedPitchConversionTests.swift); [Detailed G30A verification](#proof-g30a-valid-domain-linear-quantization-and-shared-period-to-step-conversion) |
| G30B extreme pitch admission, native-word effects and independent reset | Closed | Extreme pitch admission, native-word slide arithmetic and independent instrument resets have bounded source/state proofs. | [Extreme Pitch State tests](../tests/vtx_render_bounded_xm/ExtremePitchStateTests.swift); [Detailed G30B verification](#proof-g30b-extreme-pitch-admission-native-word-effects-and-independent-reset) |
| Final combined G30 verification | Closed | The combined pitch-conversion and extreme-state controls agree across source, frame and delivered pitch. | [Combined pitch qualification](#proof-final-combined-g30-verification) |
| G31 fractional volume-envelope arithmetic | Closed | Volume envelopes use verified Q8 slopes and exact point assignment; pan arithmetic and warm reset/seek remain separate. | [XMVolume Envelope Q8 tests](../tests/vtx_render_bounded_xm/XMVolumeEnvelopeQ8Tests.swift); [Detailed G31 verification](#proof-g31-fractional-volume-envelope-arithmetic) |
| Valid same-cell ED0/nonzero EDx note dispatch; nonzero E9x interval triggers; ordinary Kxx release | Closed | Ordinary delayed notes retain exact routes and header gain; unusual ED/EE/key-off combinations remain unqualified. | [Ordinary Mapped Empty Dispatch tests](../tests/vtx_render_bounded_xm/OrdinaryMappedEmptyDispatchTests.swift); [Detailed valid same-cell ed0/nonzero edx note dispatch verification](#proof-valid-same-cell-ed0-nonzero-edx-note-dispatch-nonzero-e9x-interval-triggers-ordinary-kxx-release) |
| Shared runtime/offline event frames and window progress in tested profiles/rates | Closed | Tested runtime/offline profiles share event frames and window progress. Bounded finite-tail delivery is accepted separately through #574. | [Runtime/offline delivery comparisons](#proof-shared-runtime-offline-event-frames-and-window-progress-in-tested-profiles-rates) |
| Finite post-song envelope/fadeout targets | Closed | Full plans and terminal continuation batches retain actual source/key/envelope state across the configured tail. Both modes/rates have bounded numeric, native and actual-host controls with maintainer listening acceptance. | [PR #574](https://github.com/syncomm/voodootrackerx/pull/574); [Tail contract](design/xm-reset-output-ramp.md#finite-post-song-envelope-targets) |
| Volume-Lxx loop/end positioning | Closed | Exact loop ends wrap immediately; beyond-end requests traverse the tail. Warm seek/reset and pan remain separate. | [PR #538](https://github.com/syncomm/voodootrackerx/pull/538); [XMVolume Lxx Loop End tests](../tests/vtx_render_bounded_xm/XMVolumeLxxLoopEndTests.swift); [Detailed volume-lxx loop/end positioning verification](#proof-volume-lxx-loop-end-positioning) |
| G39 bounded in-song 4xy/6xy/7xy/Bx interactions | Closed | The accepted six-family in-song interaction contract is complete; selected-order history, tails and Release gates remain separate. | [PR #532](https://github.com/syncomm/voodootrackerx/pull/532); [Six-family G39 interaction verification](#g39-phase-consumption-and-remaining-range) |
| G40 static 8xx / header pan law | Closed | The opt-in FT2 pan law is verified; VTX defaults and unresolved pan-envelope behavior are unchanged. | [PR #533](https://github.com/syncomm/voodootrackerx/pull/533); [FT2 pan-law comparison and scope](#g40-bounded-opt-in-ft2-static-pan-law) |
| Cold volume before a nonzero first point | Closed | A fresh enabled volume envelope stays silent until its first point; source birth and cursor advance remain independent. Warm reset and explicit before-first Lxx have separate intentional policies. | [PR #539](https://github.com/syncomm/voodootrackerx/pull/539); [XMCold Volume Envelope tests](../tests/vtx_render_bounded_xm/XMColdVolumeEnvelopeTests.swift); [Detailed cold volume before a nonzero first point verification](#proof-cold-volume-before-a-nonzero-first-point) |
| Warm enabled-volume reset | Closed | Explicit warm resets adopt the first represented value, clearing stale slope. Cold-zero and note-only carry stay distinct; accepted through merged #564. | [Warm policy and bounded evidence](design/xm-reset-output-ramp.md#intentional-warm-volume-reset); [Warm volume tests](../tests/vtx_render_bounded_xm/XMWarmVolumeEnvelopeTests.swift) |
| Before-first volume Lxx | Closed | Accepted first-value hold reaches the authored first point and subsequent slope. Bounded codification is accepted through merged #565. | [PR #565](https://github.com/syncomm/voodootrackerx/pull/565); [Independent B policy and witnesses](design/xm-reset-output-ramp.md#intentional-before-first-volume-lxx); [Synthetic cold/warm seek regression](../tests/vtx_render_bounded_xm/XMColdVolumeEnvelopeTests.swift) |
| G41B sample-offset admission, memory and retirement | Closed | Offset admission, remembered offsets and refused-source retirement retain their accepted laws within bounded G41 integration. | [PR #534](https://github.com/syncomm/voodootrackerx/pull/534); [Offset admission/memory tests](../tests/vtx_render_bounded_xm/SampleOffsetAdmissionTests.swift) |
| G41C ping-pong traversal and continuation | Closed | Shared loop-end geometry and window continuation are verified, including one-frame loops; unavailable historical inputs remain unqualified. | [PR #535](https://github.com/syncomm/voodootrackerx/pull/535); [Ping-pong endpoint/continuation tests](../tests/vtx_render_bounded_xm/PingPongEndpointTests.swift) |
| G41 integrated sample lifecycle | Closed | Bounded in-song offset, loop/end, natural completion and retrigger composition conform without a production change. Post-song tails and final cross-family release qualification remain separate. | [Integrated contract and evidence limits](#g41-integrated-sample-lifecycle) |
| E0x/E8x/EFx inert FT2 XM dispatch | Closed | These FT2 XM commands intentionally do nothing; audible filter/pan/funk extensions are outside this target. | [FT2-inert dispatch rationale](#technical-inventory-evidence) |

## Open and retained-difference inventory

Only outstanding or retained contracts belong here. Intentional artifacts are visibly distinguished from unresolved differences; no aggregate audio score closes a named obligation.

| ID / behavior | Status | Gap / remaining behavior | Evidence / owner |
| --- | --- | --- | --- |
| G13 cold zero-memory H00 artifact | Known difference | Known difference — intentionally not emulated: unseeded H00 leaves held output alone instead of performing the reference-only volume refresh. | [Global-slide evidence](xm-effect-support.md#zero-forms-and-reference-boundaries) |
| G17/G18 source-less cold-E10/cold-X10 clamp / redundant refresh flags | Known difference | Known difference — intentionally not emulated: a zero fine-up slide does not invent a dummy pitch on an uninitialized silent channel. | [Pitch-memory evidence](xm-effect-support.md#zero-forms-and-reference-boundaries) |
| G21 fully uninitialized Rxy volume bookkeeping | Known difference | Known difference — intentionally not emulated: Rxy omits volume bookkeeping only before a channel has ever selected an instrument/note. | [Rxy evidence](#decision-inputs-and-current-status) |
| G32 accepted autovibrato differences | Known difference | Known difference — intentionally not emulated: reference rounding bias, sweep overshoot, release-amplitude collapse and rate-zero-square detuning. The accepted VTX policy is a Closed bounded contract. | [Approved policy](design/xm-final-pitch-publication.md#compatibility-disposition-separate-from-architecture-approval); [merged PR #507](https://github.com/syncomm/voodootrackerx/pull/507) |
| Public Linear musical study, 48 kHz VTX runtime/offline sum | Known difference | The exact public 102-coordinate comparison retains its bounded one-PCM16-LSB policy. All other mode/rate/output obligations and exact frame/source/state requirements remain. | [Numerical policy](design/xm-reset-output-ramp.md#bounded-musical-study-numerical-difference) |
| F00 zero speed | Known difference | Intentionally retained safe timing no-op. Bounded policy CLOSED through merged #572. The modern clone writes zero and remains on its row within a capped tick-dispatch observation; no exact Stop/hang or DOS-original claim. | [Accepted F00 policy and evidence limits](xm-effect-support.md#intentional-f00-safe-zero-speed-policy) |
| Pan-envelope extreme final-pan byte wrap | Known difference | Intentionally retained: G06 stays bounded in both profiles beyond its nominal 0...63 domain. The carried-slope witness emits reference byte 0 versus VTX 252; this does not close the extreme-output difference. | [Exact witness and approved policy](design/xm-reset-output-ramp.md#bounded-normal-domain-pan-envelope-q8) |
| Pan-envelope sustain/release clock | Known difference | Intentionally retained logical hold on the release tick, followed by the authored tail. FT2 advances its raw counter with a stale held value. Bounded policy accepted through merged #563. | [PR #563](https://github.com/syncomm/voodootrackerx/pull/563); [Versioned observation and policy](design/xm-reset-output-ramp.md#intentional-logical-pan-sustain-release); [regressions](../tests/vtx_render_bounded_xm/XMPanningEnvelopeTests.swift) |
| Warm enabled-volume reset (A) | Known difference | Intentionally retained: new first value replaces stale accumulator/slope; bounded policy accepted through merged #564. Cold #539 remains separate. | [Accepted warm policy](design/xm-reset-output-ramp.md#intentional-warm-volume-reset) |
| Before-first volume Lxx seek (B) | Known difference | Intentionally retained first-value hold reaches point 0 and its slope. The reference may backward-extrapolate or skip the point in silence. Gregory heard no distinguishable difference in short B clips. Structural evidence qualifies the policy accepted through merged #565. | [Accepted independent B policy, compatibility cost and reference limits](design/xm-reset-output-ramp.md#intentional-before-first-volume-lxx) |
| Unusual ED/EE/key-off precedence | Partial | Accepted pure note97+EDx is CLOSED: eligible actual/local ticks release without reset/re-key or new PCM; out-of-speed delays never dispatch. Ordinary note97 retained scalar publication is CLOSED and accepted through merged #568 using the existing G24 writer/output path. Decorated ED composition is CLOSED and accepted through merged #570: release → sounding cached defaults → dispatch-owned setters, fine-volume suppression and preserved legal slide/memory chronology, without reset/re-key. Masked-zero Kxx Policy A codification is CLOSED and accepted through merged #571: all seven nonliteral aliases stay inert at fresh/held phases, and literal K00 keeps its admitted single fresh release without held repetition. This intentional modern-clone difference preserves later slide recovery. F00 safe timing is a separate CLOSED bounded contract accepted through merged #572. The parent stays PARTIAL: historical EE2 input identity remains unavailable and integrated cross-family qualification remains, owned by Gregory with Codex execution under C4. | [Pure release tests](../tests/vtx_render_bounded_xm/PureDelayedKeyOffTests.swift); [scalar publication tests](../tests/vtx_render_bounded_xm/OrdinaryKeyOffScalarTests.swift); [decorated release tests](../tests/vtx_render_bounded_xm/DecoratedDelayedKeyOffTests.swift); [masked-zero policy tests](../tests/vtx_render_bounded_xm/MaskedZeroKxxPolicyTests.swift); [release ownership](design/xm-volume-ownership.md#ordinary-key-off-retained-scalar-publication) |
| Whole-runtime host/offline and PCM tails | Partial | Bounded finite-tail implementation is CLOSED through merged #574 with numeric/native/CoreAudio controls at both rates/modes and Gregory's listening acceptance. The one-PR performance exception expired at merge. Later #575 engineering restored the registered median gates. All three gates and the broader whole-runtime mode/rate/output and resource evidence remain mandatory in C4 on the integrated release candidate. The separate exact-scope one-LSB residual retains its existing limits and owner. | [Tail scope and historical integration exception](design/xm-reset-output-ramp.md#finite-post-song-envelope-targets); [PR #575](https://github.com/syncomm/voodootrackerx/pull/575); [G39 delivery limits](#g39-phase-consumption-and-remaining-range) |

## Outside v1 boundaries

These are explicit target exclusions, not a way to defer required FT2 behavior.

| Boundary | Status | Reason / scope |
| --- | --- | --- |
| Adding E0 filter, E8 panning alias or EF funk/macro in XM | Outside v1 | Audible hardware-filter/destructive MOD funk semantics and OpenMPT E8/EF behavior are outside chosen FT2 XM. Keep 8xx support and inert no-op guards. High wrong-target risk; do not import these behaviors as closure fixes. |
| OpenMPT/ModPlug X5/X6/X9/XA and Y/Z extensions | Outside v1 | Outside original FT2 target; zero stored cases in this population. Classification grants no playback support. Adding them requires a separate compatibility decision. |
| Vxx/Wxx diagnostic unknowns | Outside v1 | Classification-only, unused/dummy in pinned FT2. Zero stored cases in this audit population; historical diagnostics do not establish an FT2 effect or prove these bytes are extensions. |

## Technical evidence and compatibility boundaries

The sections below retain detailed proof and historical measurement scope. Primary tables above own current classification; old measurements do not qualify a later Release. S/O/N/P/M/F/T dependency shorthand in this technical record means channel semantics, final output, source lifetime, pan factor, memory, frequency math and traversal.

### Detailed foundation evidence

| Technical contract | Retained evidence and boundaries |
| --- | --- |
| <a id="proof-g39a-bx-fed-ramp-tremolo-phase-consumption"></a>G39A Bx-fed ramp-tremolo phase consumption | Recorded scope: bounded post-merge contract. [BxTremoloPhaseTests](../tests/vtx_render_bounded_xm/BxTremoloPhaseTests.swift) and pinned native invocation traces qualify canonical phase consumption after Ax/Bx/4xy/6xy, including both ordered G10 executions and same-row Bx/7xy crossings. Both modes/rates, resets/delay/silent routes, Fxx/EEx, cuts/retriggers, exact source/pitch chronology, whole/window/split/stream, actual CoreAudio PCM16 and unchanged Release ceilings pass. Legacy diagnostic snapshots and all 96 G38B WAV/complete-JSON pairs stay exact. Gregory accepted all seven listening files. G39B closes Linear output below; the bounded parent G39 in-song contract is closed below. |
| <a id="proof-g39b-linear-vibrato-native-word-output"></a>G39B Linear vibrato native-word output | Recorded scope: bounded output contract. [LinearVibratoNativeWordTests](../tests/vtx_render_bounded_xm/LinearVibratoNativeWordTests.swift) pins only temporary 4xy/6xy/Bx output projection, exact low/upper periods and Q16 steps, fractional storage, word boundaries, shared memory/order, source/cursor and partitioned delivery. Pinned native semantics, both-mode/rate optimized actual CoreAudio, full suites and paired Release guardrails qualify the slice. All 600 unaffected inherited WAV/full-JSON pairs remain exact; eight specifically named Linear target artifacts have reference-qualified output changes. Base/portamento state, G30/G32, Amiga and mixer/host contracts remain unchanged. |
| <a id="proof-g01-sample-header-channel-volume-ownership"></a>G01 sample-header/channel-volume ownership | [XMVolumeOwnershipTests](../tests/vtx_render_bounded_xm/XMVolumeOwnershipTests.swift), note-only and runtime cursor controls: header 0/16/64 initializes/restores defaults; song output consumes them once. Exact mapped zero-header PCM stays active while silent and later Cxx reveals its continuing cursor; empty/unrepresented routes stay source-less and preview policy is unchanged. Both-rate constant-source controls match settled FT2 levels within `6e-8`, with exact VTX runtime/whole/window agreement. |
| <a id="proof-g02-new-source-onset"></a>G02 new-source onset | Recorded scope: bounded 5 ms contract. [Onset contract](design/xm-reset-output-ramp.md#g02-new-source-onset), `NewSourceOnsetTests`, original `new-source-onset.xm` and accepted [PR #509](https://github.com/syncomm/voodootrackerx/pull/509): independent incoming `k/N` output preserves scheduled birth and continuous cursor, with zero first output, midpoint 0.5 and unity at age 240/220 at 48/44.1 kHz. Qualified tests/CI and Gregory's independent listening acceptance close this contract. G03 outgoing retirement and G21 offline E9/Rxy retirement have separate bounded closures; no universal FT2 PCM-equality claim. |
| <a id="proof-g03-displaced-song-source-retirement"></a>G03 displaced-song-source retirement | Recorded scope: bounded 5 ms contract. [Retirement contract](design/xm-reset-output-ramp.md#g03-same-channel-outgoing-source-retirement), `SongSourceRetirementTests`, extended R02/runtime controls and accepted [PR #510](https://github.com/syncomm/voodootrackerx/pull/510): current-value `1-k/N` output has one immutable deadline per outgoing generation, preserving physical pitch/cursor and G02's independent incoming attack. Both rates/modes, distinct signed sources, rapid generations, exact continuation, bounded pooling and pinned first/interior/endpoint convention are covered. Green CI and Gregory's October 26, 2026 listening acceptance close this contract. G21 closes offline E9/Rxy retirement separately below. The qualified 48 kHz VTX musical-study numerical difference is classified separately below; broader host/offline qualification remains OPEN and #512's fixed strict Float32 failure stays distinct. G05 is closed separately; generic non-XM 32-frame ramps are unchanged. |
| <a id="proof-g04-ecx-retained-source-note-cut"></a>G04 ECx retained-source note cut | Recorded scope: bounded retained-source contract. [ECx contract](design/xm-reset-output-ramp.md#g04-ecx-retained-source-and-quick-output), [ECxRetainedSourceTests](../tests/vtx_render_bounded_xm/ECxRetainedSourceTests.swift) and runtime tests: ECx zeros canonical base/output at its actual tick through one shared 5 ms target while preserving the source, pitch, key and moving cursor for later Cxx recovery. Linear/Amiga at 44.1/48 kHz, EC0/EC3, Fxx/speed boundaries, silent routes, completion/replacement and exact whole/window/core PCM are covered. Pinned reference confirms ordinary EC0/EC3 shape and newborn EC0 silence; canonical CoreAudio PCM16 matches offline. Internal hard stop stays immediate; G02/G03/G05/G40 and unmeasured reference interactions remain separate. |
| <a id="proof-g05-represented-xm-final-output-admission"></a>G05 represented-XM final-output admission | Recorded scope: bounded final-output admission. [Output contract](design/xm-reset-output-ramp.md) and accepted [PR #512](https://github.com/syncomm/voodootrackerx/pull/512): valid represented XM generations enter the single C-owned final mono/L/R authority at birth, including zero gain; previously plain sources receive sparse changed targets under existing ordinary tick-length/quick 5 ms policies. Green [native arm64 CI run #1054](https://github.com/syncomm/voodootrackerx/actions/runs/40521590031) follows the strict Float32 managed-contribution rounding repair, preserving exact assertions. Gregory's October 27, 2026 musical-listening acceptance closes this bounded contract; no universal FT2 parity or hardware measurement is claimed. G02/G03/G04, G32 physical IDs/order, exact source/keymap identity and generic non-XM/preview ramps remain protected; The bounded G40 law is now Closed; pan-envelope differences remain open. |
| <a id="proof-g32-instrument-autovibrato"></a>G32 instrument autovibrato | Recorded scope: bounded VTX composition policy. Accepted [PR #507](https://github.com/syncomm/voodootrackerx/pull/507), public numeric/publication/runtime controls in both modes/rates and [approved arithmetic/reference-difference policy](design/xm-final-pitch-publication.md): independent phase/sweep composes after ordered native pitch intents, including folded births and blank-tick physical delivery; issue #488 is closed. Intentional reference differences remain explicit. G39 interactions are closed under the bounded contract below; G02/G03, editor controls and backend freeze retain separate boundaries. |
| <a id="proof-g33-pxy-panning-slide"></a>G33 Pxy panning slide | Recorded scope: bounded stored-pan contract. Accepted [PR #514](https://github.com/syncomm/voodootrackerx/pull/514), [PanningSlideTests](../tests/vtx_render_bounded_xm/PanningSlideTests.swift), runtime controls and original public fixtures pin nonzero-tick stored-pan movement, own whole-byte P00 memory, priority/mixed nibbles, speed-1 admission, ordered column/P clamps, silent carry, G06/G07 projection and held-global non-refresh in both modes/rates. G33A pinned-reference characterization, qualified delivery/PCM and Gregory's October 27, 2026 listening acceptance close this bounded contract. G40/cold/pan-clock boundaries and legacy-engine cleanup remain separate. |
| <a id="proof-g34-txy-tremor"></a>G34 Txy tremor | Recorded scope: bounded memory/output contract. Accepted [PR #515](https://github.com/syncomm/voodootrackerx/pull/515), [TremorTests](../tests/vtx_render_bounded_xm/TremorTests.swift), runtime controls and [offline admission tests](../tests/vtx_render_bounded_xm/OfflineControlAdmissionTests.swift) pin whole-byte T00 replay, signed durations, Fxx, reset/source carry and writer/envelope precedence in both modes/rates. Alternating held output uses the shared quick final mono/L/R target without changing base volume or source cursor. Gregory's accepted render/direct-XM listening, independent review and merged CI close this bounded contract. G05/G32 remain protected; broader host/offline qualification, pan-envelope differences and planning/RSS debt remain OPEN. |
| <a id="proof-g36-e3x-glissando"></a>G36 E3x glissando | Recorded scope: bounded post-merge tone-output contract. Accepted merged [PR #521](https://github.com/syncomm/voodootrackerx/pull/521) includes Gregory's qualified eight-WAV listening acceptance. [GlissandoTests](../tests/vtx_render_bounded_xm/GlissandoTests.swift), the original public fixture and [tone-output contract](design/xm-final-pitch-publication.md#g36-e3x-tone-output-glissando) pin E30/off and every nonzero/on alias, channel-local persistence, Linear/Amiga grid ties and crossings, tuning/E5, 3xx/300/5xy/Fx, Fxx/EEx, target clamps and source lifetime at both rates. Continuous base/target/direction/speed remain independent of projected audible intent; the existing G32 publisher composes from that intent. Matched reference and actual-host/offline controls qualify default-origin playback; direct selected-range adapter/prepared-runtime plans start cold. No-E3x identities, G21 retirement and native capacity remain protected. The historical eager order-0 prewarm could leak E3 into a product cold nonzero-order live start. Bounded live entry was subsequently closed through #552. Broader integrated qualification stays OPEN. |
| <a id="proof-g37a-initial-default-origin-e6x-slice"></a>G37A initial/default-origin E6x slice | Recorded scope: bounded initial-state contract. Accepted [PR #517](https://github.com/syncomm/voodootrackerx/pull/517), [ImplicitPatternLoopTests](../tests/vtx_render_bounded_xm/ImplicitPatternLoopTests.swift) and actual-host controls close initial/default-origin runtime plus direct selected-range adapter/offline semantics. G38B supersedes the earlier song-wide E60 provenance rule with pattern-local fallback. At G37A acceptance, cold live selected-order planning was still blocked by [#516](https://github.com/syncomm/voodootrackerx/issues/516). Merged #552 subsequently closes the bounded live-entry contract, with G38B's pattern-local/safety policy intact. |
| <a id="proof-g35-ordinary-eex"></a>G35 ordinary EEx | Recorded scope: bounded timing/dispatch. [PatternDelayTests](../tests/vtx_render_bounded_xm/PatternDelayTests.swift) and app PatternDelayRuntimeTests pin last-channel (x+1)*S actual ticks, one fresh entry, nonzero held-zero dispatch and both-mode/rate Fxx/source/clock/delivery controls. G38A/G38B close bounded combined traversal. Bounded live entry is covered by merged #552, with integrated audio residuals separately owned. |
| <a id="proof-g38a-local-pending-position-precedence"></a>G38A local pending-position precedence | Recorded scope: bounded channel-ordered contract. [TraversalPrecedenceTests](../tests/vtx_render_bounded_xm/TraversalPrecedenceTests.swift) and app TraversalPrecedenceRuntimeTests pin ordered B/D/E6 writes, channel counters/rearming, EE-held skips and short D00...D63 fallback in both modes/rates. Source/frame, optimized host, whole/window/stream, protected JSON/PCM and paired Release controls preserve the accepted slice. |
| <a id="proof-g38b-pattern-local-composition-and-safe-traversal"></a>G38B pattern-local composition and safe traversal | Recorded scope: bounded post-merge G38 contract. [Policy](xm-effect-support.md#bounded-g38b-pattern-local-loop-and-traversal-policy), [ImplicitPatternLoopTests](../tests/vtx_render_bounded_xm/ImplicitPatternLoopTests.swift), traversal and runtime controls: each pattern uses its executed channel E60 or implicit row 0, independent repeat counters and natural row-0 entry. Pinned FT2 numeric-anchor/counter inheritance and stale entry are intentional differences. G38A ordered B/D/E6/EE and source/frame/delivery controls remain protected. BCD D00...D63 is reference-qualified; diagnosed non-BCD, retained D64...D99 long-target/short-clamp, visible invalid-B/cycle stops and one-pass bounded restart behavior have explicit safe scope. No long-pattern, parser, capacity or host change in G38B. The live-entry and G41 bounded closures and broader integrated obligations are recorded above. |
| <a id="proof-g35b-q2-offline-source-admission"></a>G35B-Q2 offline source admission | Recorded scope: bounded offline delivery contract. [OfflineSourceAdmissionTests](../tests/vtx_render_bounded_xm/OfflineSourceAdmissionTests.swift) and [control admission tests](../tests/vtx_render_bounded_xm/OfflineControlAdmissionTests.swift) pin 497/745 sequential births, exact source-array summation/continuation, reset and whole/split/stream/window delivery. At frame 300, 32 physical stops vacate capacity for an atomic 256-source group; a true 257 group fails visibly. One native mixer retains the 256/4096 limits and 8 MiB selector budget. Exact copied-payload peaks are 54.50/55.75 MiB for the public pressure controls. High variable process RSS remains unresolved despite reusable VM pages, owned by the post-G41 planning/memory audit. G35 ordinary EEx uses this delivery foundation under its bounded closed contract; bounded local combined traversal is implemented by G38A; bounded G38 policy is CLOSED under G38B. Q2 did not repair [#516](https://github.com/syncomm/voodootrackerx/issues/516), whose live-entry contract later closed through #552. |
| <a id="proof-g06-audible-pan-envelope-factor"></a>G06 audible pan-envelope factor | [XMPanningEnvelopeTests](../tests/vtx_render_bounded_xm/XMPanningEnvelopeTests.swift), shared runtime controls: observed byte-domain displacement joins the existing final-L/R target at 44.1/48 kHz. Neutral audio, static baseline, silent routes, sustain/loop/logical release, resets and carry are covered. This closes the output factor only; the normal-domain Q8 follow-up is separately scoped, while pan sustain/release and the intentional extreme byte-wrap difference remain open. Bounded G40 is Closed. See [the owned contract](design/xm-reset-output-ramp.md#g06-panning-envelope-factor). |
| <a id="proof-g07-lxx-panning-envelope-positioning"></a>G07 Lxx panning-envelope positioning | [XMPanningEnvelopeTests](../tests/vtx_render_bounded_xm/XMPanningEnvelopeTests.swift), shared runtime-core controls: the sounding instrument's raw volume-sustain bit gates positioning, independent of volume enable/loop flags. Public gate/position/end/loop/release/reset/silent-route controls match pinned command-frame state at 44.1/48 kHz; whole/window/runtime-core tests preserve volume Lxx, G06 and exact routes. Maintainer-reported external full canonical Xcode testing and listening passed. This closes positioning only; normal-domain Q8 is separately qualified, while the extreme byte-wrap and pan-sustain/release differences remain open. G40 closes the bounded opt-in static law. See [the owned contract and external verification](design/xm-reset-output-ramp.md#g07-lxx-panning-envelope-positioning). |
| <a id="proof-nonzero-fxx-speed-bpm-from-command-row-tick-0-including-channel-precedence"></a>Nonzero Fxx speed/BPM from command-row tick 0, including channel precedence | `fxx-timing.xm`, timing tests and shared frame plan; F00 has a separate intentional safe-policy closure. Do not reopen the completed nonzero timing correction. |
| <a id="proof-linear-regular-fine-tone-units-extra-fine-units-and-volume-column-fx-f0"></a>Linear regular/fine/tone units, extra-fine units and volume-column Fx/F0 | [PortamentoScalingTests](../tests/vtx_render_bounded_xm/PortamentoScalingTests.swift), both scaling fixtures: regular/fine/tone use `4 * parameter`, extra-fine uses `parameter`, Fx uses `64 * nibble`. This does not close missing fine-slide memory. |
| <a id="proof-amiga-note-lookup-finetune-2xx-and-effect-column-3xx-300-scaling"></a>Amiga note lookup/finetune, 2xx and effect-column 3xx/300 scaling | Quantized lookup and VTX's 4x FT2-period representation; fresh reference control matches all 9 tone and 10 down-slide updates after conversion. Do not reduce correct `16 * parameter` deltas or promote neighboring families. |
| <a id="proof-regular-1xx-2xx-directional-memory-admission"></a>Regular 1xx/2xx directional memory admission | Recorded scope: supported-path prerequisite. [RegularPortamentoMemoryAdmissionTests](../tests/vtx_render_bounded_xm/RegularPortamentoMemoryAdmissionTests.swift) and public `regular-portamento-memory-admission.xm` pin first nonzero-tick admission, speed-1 seed/replacement refusal, cold history, independent directions, Fxx channel order and lifetime at both rates. Linear and Amiga 1xx/2xx share the rule; G27 adds upward Amiga execution without changing admission or lifetime. |
| <a id="proof-integer-4xy-e4x-and-7xy-e7x-modulation-nibble-memory-and-controls-6xy-600-shared-nonzero-tick-slide"></a>Integer 4xy/E4x and 7xy/E7x modulation, nibble memory and controls; 6xy/600 shared nonzero-tick slide | [VibratoFoundationTests](../tests/vtx_render_bounded_xm/VibratoFoundationTests.swift), [AmigaVibratoTests](../tests/vtx_render_bounded_xm/AmigaVibratoTests.swift), [XMVolumeOwnershipTests](../tests/vtx_render_bounded_xm/XMVolumeOwnershipTests.swift); 185 observed tremolo output updates match FT2. Amiga unsigned wrap and zero-step hold/resume are covered. Bounded in-song audible interactions are closed under G39 below; retained reference and full-tail boundaries remain separate. |
| <a id="proof-channel-owned-envelope-release-clocks-integer-fadeout-silent-declared-routes-and-non-retrigger-reset"></a>Channel-owned envelope/release clocks, integer fadeout, silent declared routes and non-retrigger reset | [XMEnvelopeSemanticTests](../tests/vtx_render_bounded_xm/XMEnvelopeSemanticTests.swift), [XMResetOutputTests](../tests/vtx_render_bounded_xm/XMResetOutputTests.swift); volume sustain/loop/release, Kxx and interior volume Lxx are bounded contracts. Bounded volume-Lxx loop/end positioning is closed separately below; warm reset and before-first Lxx follow independent intentional policies. Pan arithmetic/clock quirks and unusual precedence remain open. |
| <a id="proof-one-final-l-r-authority-for-managed-voices-ordinary-tick-targets-quick-volume-reset-targets-deduplication-and-window-carry"></a>One final-L/R authority for managed voices: ordinary tick targets, quick volume/reset targets, deduplication and window carry | [XMAudibleOutputTests](../tests/vtx_render_bounded_xm/XMAudibleOutputTests.swift), reset tests; ordinary targets rebase from prior target, quick resets from current audible output. Managed voices avoid a second generic ramp. New-source onset remains separate; G04 below extends the same authority to ECx. |
| <a id="proof-explicit-mapped-triggers-default-caches-instrument-only-reset-ordinary-note-only-routing-and-carried-state"></a>Explicit mapped triggers/default caches, instrument-only reset, ordinary note-only routing and carried state | [NoteOnlyRoutingTests](../tests/vtx_render_bounded_xm/NoteOnlyRoutingTests.swift), volume-ownership/default-volume tests and public empty-slot/routing fixtures; no first-playable fallback, fabricated voice or source ownership. G01 concerns audible gain construction, not default-cache removal. |
| <a id="proof-seeded-a00-500-memory-and-nonzero-axy-5xy-slide-scheduling-fine-volume-column-8x-9x-tick-0"></a>Seeded A00/500 memory and nonzero Axy/5xy slide scheduling; fine volume-column 8x/9x tick 0 | Existing adapter tests and fresh volume-column control. Zero fine-slide amount still restores output from base. Cold A00/G14 and Linear cold 500/G15 are closed below; 6xy timing is already corrected. |
| <a id="proof-g08-ordinary-volume-column-6x-7x-timing"></a>G08 ordinary volume-column 6x/7x timing | [VolumeColumnSlideTimingTests](../tests/vtx_render_bounded_xm/VolumeColumnSlideTimingTests.swift), public `volume-column-slide-timing.xm` and runtime tests: speeds 1/3/6, clamps, zero amounts, same-row Fxx/Cxx, trigger/continuation, silent/completed carry and envelope output. All 1,604 observed tick outputs match pinned FT2 at 44.1/48 kHz; whole/window/runtime plans agree with zero applied-frame delta. Canonical full Xcode testing and maintainer listening passed. Fine 8x/9x and A/5/6 memory remain independent; Pan-envelope differences stay open and bounded G31 volume arithmetic is closed separately below. |
| <a id="proof-g09-volume-column-dx-ex-timing-and-d0-e0"></a>G09 volume-column Dx/Ex timing and D0/E0 | [VolumeColumnPanSlideTimingTests](../tests/vtx_render_bounded_xm/VolumeColumnPanSlideTimingTests.swift), public `volume-column-pan-slide-timing.xm` and runtime controls: nonzero ticks at speeds 1/3/6, clamps, D0 forcing zero/E0 preserving pan, Fxx, header/Cx/8xx precedence, silent/completed carry and G06/G07. At both rates, 2,608 initialized-state reference ticks match exactly; Cx was retained at G09 closure and is corrected separately by G11 below; the cold 127.5-versus-128 baseline remains. Whole/window/runtime-core targets agree; canonical host applies all 135 events per rate with zero delta and PCM within PCM16 tolerance. Full Xcode passes; G08 PCM and static header/Cx/8xx baseline WAVs were identical for the G09 change. Broader pan-envelope/output interactions stay open; G05 admission is closed separately. |
| <a id="proof-g11-volume-column-cx-stored-pan-mapping"></a>G11 volume-column Cx stored-pan mapping | [VolumeColumnPanningMappingTests](../tests/vtx_render_bounded_xm/VolumeColumnPanningMappingTests.swift) and shared runtime controls: all 16 column bytes match pinned FT2 at 44.1/48 kHz, from C0 = 0 through CF = 240 with C8 = 128; 750 observed stored-pan ticks agree per rate. Header/Cx/8xx precedence, silent/completed note-only carry, G09 and G06/G07 are covered. Whole/window/runtime targets use the corrected base under the unchanged G40 conversion/profile law. Canonical host applies all 261 events per rate with zero delta and PCM within PCM16 tolerance; full Xcode passes. Preview and exact header/8xx bytes remain unchanged. G40, envelope arithmetic and cold initialization remain separate. |
| <a id="proof-g10-volume-column-ax-bx-shared-vibrato"></a>G10 volume-column Ax/Bx shared vibrato | [VolumeColumnVibratoTests](../tests/vtx_render_bounded_xm/VolumeColumnVibratoTests.swift), public `volume-column-vibrato.xm` and runtime controls: Ax tick-zero speed, Bx nonzero-tick depth/execution, zero nibbles, speeds 1/3/6, shared 4xy/6xy memory, ordered mixed executions, E4 controls and exact empty routes. Retained FT2 controls match in Linear/Amiga at both rates; whole/window/runtime-core state, pitch and frames agree. Canonical-host delivery and full verification cover the bounded contract. Bounded G39 interactions are closed below; remaining Amiga families, onset, autovibrato and final pan law retain their own boundaries. |
| <a id="proof-g12-nonzero-hxy-timing-and-channel-turn-publication"></a>G12 nonzero Hxy timing and channel-turn publication | [GlobalVolumeSlideTimingTests](../tests/vtx_render_bounded_xm/GlobalVolumeSlideTimingTests.swift), public `global-volume-slide-timing.xm` and runtime controls: speeds 1/3/6, H12, clamps, Fxx, early/middle/late and opposed/same-direction/three writers. One canonical global state mutates in channel order; target snapshots can differ and plain targets persist until a volume publication. Volume envelopes/release refresh each tick and later notes inherit final canonical state. Whole/window/runtime-core and canonical-host checks cover both rates. G13 adds H00 memory below; generic ramps, onset, envelope arithmetic and static pan law remain separate. |
| <a id="proof-g13-h00-effect-memory-replay"></a>G13 H00 effect-memory replay | [GlobalVolumeSlideMemoryTests](../tests/vtx_render_bounded_xm/GlobalVolumeSlideMemoryTests.swift), public `global-volume-slide-memory.xm` and runtime controls: independent full-byte H01/H10/H12/H21 memory, speed-one execution gate, lifetime across note/instrument/release/blank/order and source-less/completed/empty routes, clamps, Gxx, windows and both rates. Seeded replay uses G12 unchanged. Fresh plans clear memory. Cold H00 is a true no-op under the explicit artifact exclusion below. |
| <a id="proof-g14-cold-a00-base-to-output-restoration"></a>G14 cold A00 base-to-output restoration | Recorded scope: B compatibility convention. [ColdA00Tests](../tests/vtx_render_bounded_xm/ColdA00Tests.swift), public `cold-a00-output-restoration.xm` and both-rate runtime controls: valid zero-slide execution on nonzero ticks restores current base to output through causal local publication without inventing A/5/6 provenance. Speed/Fxx, base writers, envelopes, note/reset and silent/completed inheritance, retained tremolo/E7 state, real seeds and window/source-generation carry are covered. Manuals leave this cold boundary unspecified. Cold H00 remains excluded; Linear cold 500 is G15 below and generic ramp parity stays separate; cold 600 completion is below. |
| <a id="proof-cold-600-local-publication-intent"></a>Cold 600 local-publication intent | [Cold600Tests](../tests/vtx_render_bounded_xm/Cold600Tests.swift) and public `cold-600-local-publication.xm`: the established nonzero-tick zero slide declares local publication, refreshing held gain 1 to .25 with unchanged base/output 64 and canonical global 16. Numeric 63→32 restoration, deduplication, speed/Fxx, real A/5/6 seeds, Linear/Amiga vibrato, silent/completed routes, envelope/fadeout and whole/window/runtime delivery remain pinned at both rates. No memory provenance is invented; G14 and cold-H00 exclusion remain intact; Linear cold 500 is G15 below. |
| <a id="proof-g15-cold-linear-500-independent-halves-and-local-publication"></a>G15 cold Linear 500 independent halves and local publication | Recorded scope: A composition / B compatibility convention. [Cold500Tests](../tests/vtx_render_bounded_xm/Cold500Tests.swift), public `cold-500-local-publication.xm` and both-rate runtime controls: nonzero-tick zero-slide restoration/publication in all four target/speed states, honest absent memory, stale held gain refresh and deduplication. Seeded arithmetic/origins, no-retrigger targets, reached targets, speed/Fxx, tremolo/E7 continuation, silent/completed routes, envelope/fadeout and whole/window/runtime delivery are pinned. Redundant period-refresh flags are unnecessary (C); G28 reuses this writer for Amiga below. |
| <a id="proof-g16-ea0-eb0-directional-fine-volume-memory-and-cold-publication"></a>G16 EA0/EB0 directional fine-volume memory and cold publication | Recorded scope: A seeded memory / B cold compatibility. [FineVolumeMemoryTests](../tests/vtx_render_bounded_xm/FineVolumeMemoryTests.swift), public `fine-volume-directional-memory.xm` and both-rate runtime controls pin independent up/down/channel memories, tick-zero replay, cold base-to-output restoration with no provenance, held-target repair/deduplication, clamps, speed/Fxx, trigger/order/silent carry, tremolo continuation and envelope/fadeout composition. Cold H00 remains intentionally inert; A00/500/600 and G17/G18 stay separate. Existing ramps and G31 arithmetic are unchanged. |
| <a id="proof-g17-linear-e10-e20-directional-fine-pitch-memory-and-cold-restoration"></a>G17 Linear E10/E20 directional fine-pitch memory and cold restoration | Recorded scope: A seeded memory / B cold restoration. [FinePitchMemoryTests](../tests/vtx_render_bounded_xm/FinePitchMemoryTests.swift), public `fine-pitch-directional-memory.xm` and both-rate runtime controls pin independent directional/channel memories, tick-zero speed/Fxx, current canonical-to-held restoration without provenance, converged deduplication, vibrato continuation, same-cell folding, order/lifetime carry, retained/completed/empty routes and parent clamps. Uninitialized pitch and completed C generations receive no publication. Source-less 0→1 and redundant flags are excluded below; G18 is closed separately below; G29 Amiga closure is separate below. |
| <a id="proof-g18-linear-x10-x20-directional-extra-fine-memory-and-cold-restoration"></a>G18 Linear X10/X20 directional extra-fine memory and cold restoration | Recorded scope: A seeded memory / B cold restoration. [ExtraFinePitchMemoryTests](../tests/vtx_render_bounded_xm/ExtraFinePitchMemoryTests.swift), public `extra-fine-pitch-directional-memory.xm` and both-rate runtime controls pin independent direction/channel/family amounts and origins, tick-zero speed/Fxx, cold canonical-to-held restoration without provenance, converged deduplication, vibrato/column continuation, same-cell folding, order carry, canonical-empty/completed/uninitialized eligibility and protected parent range. Source-less cold-X10 0→1 and redundant refreshes are excluded; inactive C generations receive no step write or new voice. Linear contract; G29 Amiga closure is separate below. |
| <a id="proof-gxx-channel-turn-fresh-trigger-and-held-target-publication"></a>Gxx channel-turn fresh-trigger and held-target publication | Recorded scope: B compatibility convention. [GlobalVolumePublicationTests](../tests/vtx_render_bounded_xm/GlobalVolumePublicationTests.swift), public `global-volume-publication.xm` and runtime controls: before/after/same-cell and two-writer births, blank holds, Cxx/repeated C40/Gxx/volume-column refresh, G00 repair, envelope ticks, silent/completed/empty routes and replacement generation rejection at both rates. Canonical state, birth snapshot and held gain stay distinct; whole/window/runtime consume causal events without pre-trigger gain fanout. G12/G13, cold-H00 exclusion, G31 arithmetic, onset and generic ramp/pan parity remain separate. |
| <a id="proof-g19-e90-row-entry-trigger"></a>G19 E90 row-entry trigger | Recorded scope: A intended FT2/XM behavior. Public `e90-row-entry-retrigger.xm`, NoteOnlyRoutingTests and both-rate offline/window/runtime controls pin one tick-zero generation at cursor zero, exact carried/explicit note+instrument routing, instrumentless volume/pan/envelope/release carry, explicit instrument reset before overrides, NOTE_OFF suppression, cold/completed/unavailable routes, offset and E9/Rxy independence. Finalized release annotations are inherited without releasing the new trigger again. Nonzero E9 behavior and mixer ramps remain unchanged. |
| <a id="proof-g20-rxy-independent-nibble-memory-resolution"></a>G20 Rxy independent nibble memory resolution | Recorded scope: A intended behavior. [RxyNibbleMemoryTests](../tests/vtx_render_bounded_xm/RxyNibbleMemoryTests.swift) and both-rate runtime controls pin zero-initialized channel-local speed/mode bytes, cold mixed sequences, provenance, lifetime, same-cell/gated resolution and E9/E90 independence. Positive-interval replay matches explicit-equivalent events and whole/window/runtime PCM in each path. G21 separately closes offline delivery of the existing native 5 ms outgoing-source retirement. G21 execution/counter/carry and G22 arithmetic are closed below; stride remains 1152. |
| <a id="proof-g21-rxy-persistent-counter-invocation-timing-and-semantic-carry"></a>G21 Rxy persistent counter, invocation timing and semantic carry | Recorded scope: A intended behavior; narrow C exclusion below. Public `rxy-counter-timing-carry.xm`, RxyNibbleMemoryTests and both-rate whole/window/runtime controls pin speeds 1/2/3/6, Fxx, volume-column gates, interval-zero execution, counter/reset versus nibble-memory lifetime, same-cell coalescing, exact cursor-zero routing, completed/released restarts and envelope/fadeout carry. Initialized source-less volume changes survive later note-only triggers. Offline E9/Rxy outgoing-source retirement is closed under the separate bounded delivery contract below. G22 arithmetic is closed below; the counter fits existing ChannelState padding. |
| <a id="proof-g21-offline-e9-rxy-outgoing-source-retirement"></a>G21 offline E9/Rxy outgoing-source retirement | Recorded scope: bounded post-merge delivery contract. [G21 retirement contract](design/xm-reset-output-ramp.md#g21-offline-e9r-outgoing-source-retirement), focused offline/runtime controls and actual CoreAudio comparisons in both modes/rates pin the shared native 240/220-frame retirement of each exact outgoing generation. Continued cursor, held pitch, reached onset, immutable overlapping deadlines and source/window checkpoints agree without shifting new births. No-E9/R controls remain unchanged; G20–G22 semantics, C DSP and existing capacity limits are unchanged. The qualified 48 kHz VTX musical-study numerical difference has its separate narrow policy below; broader host/offline qualification remains OPEN. No universal PCM equality is claimed. |
| <a id="proof-g22-rxy-exact-integer-volume-modes"></a>G22 Rxy exact integer volume modes | Recorded scope: A intended FT2 arithmetic. [RxyVolumeArithmeticTests](../tests/vtx_render_bounded_xm/RxyVolumeArithmeticTests.swift) pins all 1,040 mode/input pairs and repeated 6/7/E/F sequences from independent synthetic oracle observations. Mode 6 sums separately truncated `v/2 + v/8 + v/16`, including 32→22; every mode clamps to 0...64. The existing Rxy fixture distinguishes 1/6/7/9/E/F. Active, released, completed and initialized source-less integrations preserve G20 memory, G21 counter/timing/source carry, exact generations and both-rate whole/window/runtime delivery. G21 offline retirement closes separately; its narrow semantic C exclusion remains unchanged. |
| <a id="proof-g23-instrument-only-ed1-edf-retained-note-dispatch"></a>G23 instrument-only ED1...EDF retained-note dispatch | Recorded scope: A intended dispatch / bounded B column convention. Public `delayed-instrument-only-edx.xm`, DelayedInstrumentOnlyTests and both-rate runtime controls pin row-entry owner selection, delayed exact keymap/source generation/default/reset, cursor zero independent of 9xx memory, speed/Fxx, ED0, out-of-row, cold/released/completed/empty routes and later note-only. Explicit column setters follow reset, ordinary slides retain nonzero ticks, fine/Ax tick-zero writes are skipped. Whole/window/runtime and canonical-host delivery agree; existing onset/retirement/pan/envelope differences and invalid-instrument admission remain separate. |
| <a id="proof-g24-note97-kxx-instrument-volume-pan-precedence"></a>G24 note97 / Kxx / instrument / volume-pan precedence | Recorded scope: bounded contract. Public `noteoff-kxx-precedence.xm`, NoteOffPrecedenceTests and retained public controls pin raw K00 suppression/single release, cached restoration, column/Cxx/8xx ordering, masked ticks/speeds/Fxx, source/cache ownership and cold/empty/completed consumers. Both-rate core/engine and canonical-host application order/frame checks agree with offline; matched host PCM16 samples are identical. Existing release/reset/writer authorities finalize once. Startup attribution passes; the overall product ≤1 s target remains outstanding. G31, G40, onset/retirement policies and note97 continuation effects remain separate. |
| <a id="proof-g25-linear-0xy-in-range-tick-ordering"></a>G25 Linear 0xy in-range tick ordering | Recorded scope: bounded phase-selection contract. [LinearArpeggioOrderingTests](../tests/vtx_render_bounded_xm/LinearArpeggioOrderingTests.swift), public `linear-arpeggio-ordering.xm` and both-rate core/host controls pin speeds 1–8, 037/073/single nibbles, same-row Fxx, ordinary tick-zero base, 000 inertness/no memory, retained/released sources, generation/cursor and exact update frames. Later ticks select `[base,x,y][(effectiveSpeed - tick) % 3]`. G30A closes bounded Linear conversion separately; G30B closes the bounded B-7 projection below. Amiga is closed separately under G26; no universal Linear arpeggio parity claim. |
| <a id="proof-g26-amiga-0xy-quantized-in-range-pitches"></a>G26 Amiga 0xy quantized in-range pitches | Recorded scope: bounded note/tuning contract. [AmigaArpeggioTests](../tests/vtx_render_bounded_xm/AmigaArpeggioTests.swift), public `amiga-arpeggio-ordering.xm` and both-rate core/host controls pin speeds 1–8, 037/073/single nibbles, all seven tuning controls, relative ±12 and B→C crossings, same-row Fxx, 000 inertness, retained/released sources, generation/cursor and exact frames. G25 selects the phase; the existing Amiga lookup resolves note/finetune and sample step. Paired Release planning/cache checks and startup attribution pass; the overall ≤1 s startup target remains outstanding. G30B closes bounded high/low projection and base-range state below. G30A closes bounded step conversion separately. Bounded G39 interactions are closed below; universal Amiga parity is not claimed. |
| <a id="proof-g32a-0r-retained-source-arpeggio-row-handoff"></a>G32A-0R retained-source arpeggio row handoff | Recorded scope: Bounded correction; ordered physical publication preserved. [ArpeggioRowHandoffTests](../tests/vtx_render_bounded_xm/ArpeggioRowHandoffTests.swift) pins canonical restoration, incoming Bx tick-zero hold and prior-restoration/current-writer precedence in both modes/rates. Repeated/reversed arpeggio, blank/000, fine crossings and whole/window/history/core delivery retain source/cursor identity; raw subsumed exits remain observable. G25/G26 phases, G30 conversion and G31 arithmetic are unchanged. |
| <a id="proof-g27-amiga-1xx-in-range-upward-slides"></a>G27 Amiga 1xx in-range upward slides | Recorded scope: bounded contract. [AmigaPortamentoUpTests](../tests/vtx_render_bounded_xm/AmigaPortamentoUpTests.swift), corrected generic memory tests and public `amiga-portamento-up.xm` pin `-16 * resolved parameter` per nonzero tick, speed-1 no-seed/no-replacement, independent 100 replay, Fxx channel order, tuning, retained/completed sources and both-rate whole/window/runtime delivery. G30B separately closes the native-word minimum and signed-threshold arithmetic below. |
| <a id="proof-g28-amiga-5xy-and-volume-column-fx-consumers"></a>G28 Amiga 5xy and volume-column Fx consumers | Recorded scope: bounded composition. [AmigaTonePortamentoConsumerTests](../tests/vtx_render_bounded_xm/AmigaTonePortamentoConsumerTests.swift), extended retained/cold ownership tests and public `amiga-tone-portamento-consumers.xm` pin existing 3xx target/speed/progression plus the shared A/5/6 writer. Both ownership paths, 500/F0 replay, executed-tick memory, Fxx/speed-1, tuning/reach, exact later routes and source/cursor continuity are covered at both rates. Whole/window/runtime-core and canonical-host delivery agree with zero applied-frame delta; paired Release gates pass. Automated reference audio is PASS-WITH-KNOWN-RESIDUAL: primary cold pairs are exact silence and audible controls match established parents within each renderer; G02 onset and interpolation remain; G30A closes bounded conversion separately. Ordinary-trigger target lifetime is covered separately below; this consumer closure does not claim universal pitch parity. |
| <a id="proof-ordinary-trigger-tone-target-lifetime"></a>Ordinary-trigger tone-target lifetime | Recorded scope: bounded channel-state lifetime. [OrdinaryTriggerToneTargetLifetimeTests](../tests/vtx_render_bounded_xm/OrdinaryTriggerToneTargetLifetimeTests.swift) and public `ordinary-trigger-tone-target-lifetime.xm` pin retained targets/speed across ordinary mapped replacement, exact routes, note-only/instrument-only/release/empty/completed/cold boundaries, and explicit 3xx/5xy/Fx replacement in both modes/rates. Source generation/defaults/cursor stay independent. Direction lifetime is closed separately below; G29 execution remains separate. |
| <a id="proof-tone-portamento-direction-latch"></a>Tone-portamento direction latch | Recorded scope: bounded A stateful semantics. [TonePortamentoDirectionLatchTests](../tests/vtx_render_bounded_xm/TonePortamentoDirectionLatchTests.swift) and public `tone-portamento-direction-latch.xm` pin both-mode/rate target admission, equal none, historical direction, ordinary/regular/Linear-fine/finetune crossings, 300/500/F0, post-clamp higher-period latch, cold zero-speed clamp, ownership and replacement. Source generation/cursor and speed provenance remain independent; window/runtime delivery shares the same plan. G29 execution and G30A conversion are closed separately; G30B closes bounded extreme comparison below. |
| <a id="proof-g29-amiga-e1x-e2x-x1x-x2x-and-same-cell-e5x"></a>G29 Amiga E1x/E2x, X1x/X2x and same-cell E5x | Recorded scope: bounded in-range contract. [AmigaFineExtraFineFinetuneTests](../tests/vtx_render_bounded_xm/AmigaFineExtraFineFinetuneTests.swift) and public `amiga-fine-extra-fine-finetune.xm` pin tick-zero ±16/±4 nibble deltas, shared independent directional memories/replay, 4:1 granularity, ordinary exact-map E5 finetune overrides and inert no-note E5. Actual five-family target crossings preserve latent target/direction/speed and later 300 agrees at both rates. Whole/window/runtime-core and canonical-host delivery agree with zero frame delta; reference audio retains known onset/retirement and interpolation residuals. G30A closes bounded conversion separately; G30B closes bounded range/minimum/state below. |
| <a id="proof-g30a-valid-domain-linear-quantization-and-shared-period-to-step-conversion"></a>G30A valid-domain Linear quantization and shared period-to-step conversion | Recorded scope: bounded numerical contract. [BoundedPitchConversionTests](../tests/vtx_render_bounded_xm/BoundedPitchConversionTests.swift), the public bounded-pitch fixture pair and both-rate runtime tests pin all 256 finetunes across valid notes, signed floor, E5/relative-note consumers, 262144 reference step fingerprints, three source rates and exact sustained cursor checkpoints. Whole/window/core/host steps and frames agree; reference audio retains only known onset/interpolation rounding. No source admission, clamp, effect arithmetic, direction, ChannelState or C DSP changes. G30B's complementary state contract is verified together under combined G30 below. |
| <a id="proof-g30b-extreme-pitch-admission-native-word-effects-and-independent-reset"></a>G30B extreme pitch admission, native-word effects and independent reset | Recorded scope: bounded source/state contract. [ExtremePitchStateTests](../tests/vtx_render_bounded_xm/ExtremePitchStateTests.swift), public `extreme-pitch-state-linear.xm` / `extreme-pitch-state-amiga.xm`, exhaustive reference fingerprints and both-rate whole/window/core/host controls pin ordinary UInt8 admission, retained-pitch starts, refused-source generation/cursor retention, independent instrument reset and cache/writer order. Amiga lookup spans VTX 88...116096; distinct signed up/down and direction-specific tone policies reproduce 2FF→301 and zero-speed clamps. Bounded inverse arpeggio projection preserves G25/G26 phases; Amiga vibrato wrap/zero hold remains independent. G30A conversion is unchanged. Reference audio retains established onset/retirement, interpolation, generic gain-ramp and pan-law differences; G32 autovibrato follows its separate VTX composition policy. Cold owned E10/X10/100 clamps preserve absent memory provenance. |
| <a id="proof-final-combined-g30-verification"></a>Final combined G30 verification | Recorded scope: bounded pitch contract. Fresh pinned-reference numerical/admission/reset/slide/tone/arpeggio proofs and both-rate controls verify G30A and G30B together, including zero-amount upward clamps. Whole/window/runtime-core/canonical-host periods, steps, source generations/cursors and applied frames agree. Matched sustained controls and a synthetic musical piece retain only separately owned audio residuals; full Debug/Release suites and paired Release guardrails pass. G37/#516, broader pan/G41 integration and callback real-time safety were separate obligations at this verification. Current bounded closures and integrated limits are recorded above and in the roadmap. |
| <a id="proof-g31-fractional-volume-envelope-arithmetic"></a>G31 fractional volume-envelope arithmetic | Recorded scope: bounded pinned-clone Q8 contract. [XMVolumeEnvelopeQ8Tests](../tests/vtx_render_bounded_xm/XMVolumeEnvelopeQ8Tests.swift), public `volume-envelope-q8.xm` and runtime controls pin signed slope truncation, exact endpoints, direct/carried factors and final stereo targets. Both-rate source/clock/pan controls, whole/window/core/actual-host delivery, automated reference audio and paired Release guardrails pass; the small heavy-plan arithmetic cost is independently attributed. Bounded volume-Lxx loop/end positioning is closed separately below; integrated cold resource qualification and pan arithmetic/clock quirks remain open; warm reset and before-first Lxx follow independent intentional policies. G40 retains its separate authority. See [the volume-only policy](design/xm-reset-output-ramp.md#g31-bounded-volume-envelope-q8-arithmetic). |
| <a id="proof-valid-same-cell-ed0-nonzero-edx-note-dispatch-nonzero-e9x-interval-triggers-ordinary-kxx-release"></a>Valid same-cell ED0/nonzero EDx note dispatch; nonzero E9x interval triggers; ordinary Kxx release | Recorded scope: bounded dispatch. Existing delay/retrigger/semantic tests plus `OrdinaryMappedEmptyDispatchTests` pin explicit exact-map declared-empty ED0/in-row EDx generation cuts, header/default/reset timing, Fxx and source/window/runtime delivery. `OrdinaryEDGainTests` and runtime controls pin represented note+instrument header-volume restoration at dispatch, including zero headers and later Cxx, without a second header multiplier. Broader host/performance qualification remains separate. G23 instrument-only and G24 precedence remain separate. Absent-map ordinary fallback policy is OPEN. An internal hard stop remains immediate and is not ECx. |
| <a id="proof-shared-runtime-offline-event-frames-and-window-progress-in-tested-profiles-rates"></a>Shared runtime/offline event frames and window progress in tested profiles/rates | Fresh canonical-host checks for tremolo and Amiga 3xx: 509 and 24 C event applications respectively have zero scheduled/applied-frame delta. Matched VTX-profile captures agree within PCM16 quantization; six whole/window comparisons at 44.1/48 kHz have maximum error below `1.5e-8`. This is bounded delivery evidence, not universal audio or RT-safety closure. |
| <a id="proof-volume-lxx-loop-end-positioning"></a>Volume-Lxx loop/end positioning | Exact ends wrap on the command tick; past-end requests retain tail traversal and advancing clocks. Released sustain-at-end is preserved.; [Bounded contract](design/xm-reset-output-ramp.md#volume-lxx-loopend-positioning), `XMVolumeLxxLoopEndTests`, public fixture and runtime-core controls; G31 arithmetic remains separate.; Accepted by Gregory's merge with a contract-specific performance exception; no exception transfers |
| <a id="proof-g39-bounded-in-song-4xy-6xy-7xy-bx-interactions"></a>G39 bounded in-song 4xy/6xy/7xy/Bx interactions | The six-family ledger below binds semantic/native/source/delivery assertions to accepted merged bytes, actual canonical Debug smoke, native arm64 CI and protected outputs.; V/6/TR; integer engines, G10 ordering, G32 policy and original performance gates remain protected.; Tail parity, broader pan/G41 integration, #516 and pre-freeze audits were outside this evidence slice. Current bounded closures are recorded above. |
| <a id="proof-g40-static-8xx-header-pan-law"></a>G40 static 8xx / header pan law | Merged [PR #533](https://github.com/syncomm/voodootrackerx/pull/533) closes the bounded opt-in Q16 law; VTX linear/unity sound remains intentional.; [Scope and gates](#g40-bounded-opt-in-ft2-static-pan-law); 360 exact VTX pairs and 248 accounted FT2 changes.; O; G06/G07 arithmetic/clock exclusions and host tails remain separate |
| <a id="proof-cold-volume-before-a-nonzero-first-point"></a>Cold volume before a nonzero first point | First enabled-volume reset retains zero until the first point; source birth/cursor and ED1 timing stay independent. Prior pan/disabled-volume history alone does not warm the volume segment.; [Cold contract](design/xm-reset-output-ramp.md#cold-volume-before-the-first-point), public `cold-volume-envelope-start.xm` and `XMColdVolumeEnvelopeTests`; ticks 0...2 precede point `(3,48)`. Warm reset and before-first Lxx follow independent intentional policies below.; S; Gregory owns integrated resource/release qualification |

### Technical inventory evidence

| Technical boundary | Retained evidence and disposition |
| --- | --- |
| G13 cold zero-memory H00 artifact | FT2 can refresh a held 28/64 target to 27/64 without changing canonical 27. VTX retains 28/64, emits no publication and matches the blank-command PCM.; Explicit compatibility decision: whole-byte replay is A (intended); unseeded zero-amount refresh is C (implementation artifact). Public both-rate controls cover the difference; no bit-perfect cold-H00 claim.; Excluded artifact; seeded memory CLOSED above; G12 unchanged |
| G17/G18 source-less cold-E10/cold-X10 clamp / redundant refresh flags | Pinned FT2 cold E10/X10 can mutate uninitialized period 0→1 and request silent/redundant updates. VTX leaves uninitialized pitch absent, creates no source/memory, and deduplicates converged held steps.; Explicit C artifact exclusion; meaningful canonical-to-held cold restoration is B and closed above. Completed retained routes may restore semantic pitch without C publication.; Excluded artifact; Linear seeded memory CLOSED above; Amiga seeded execution CLOSED under G29 |
| G21 fully uninitialized Rxy volume bookkeeping | Only a channel with no selected/carried instrument or note omits the bookkeeping mutation. Its first note+instrument resets volume before audible output and matches blank-control PCM.; Explicit C classification; initialized source-less, exact empty, completed and released channels remain eligible for semantic mutation. Counter and nibble memory still execute.; Excluded artifact; meaningful G21 behavior CLOSED above |
| Public Linear musical study, 48 kHz VTX runtime/offline sum | The original `instrument-autovibrato-musical-study-linear.xm` at stereo 48 kHz, VTX linear-pan/scale-1 profile, unity gain, no auto-headroom and tested bounds has 102 PCM16 coordinates differing by at most one LSB. Identical native voice contributions added in runtime reused-slot order versus offline source order reconstruct both Float32 outputs bit for bit at the first differing frame; all modeled-core PCM16 matches actual Release CoreAudio capture.; [Bounded policy](design/xm-reset-output-ramp.md#bounded-musical-study-numerical-difference): at most one PCM16 LSB only for this exact comparison. No Float32, frame or source-state tolerance; no byte-reproduction claim for unavailable historical files.; Broader whole-runtime and mode/rate qualification OPEN; G21 semantic and retirement closures unchanged |
| G37 E6x implicit initial loop start | Initial/default-origin runtime and direct cold selected-range adapter/offline behavior are qualified. [ImplicitPatternLoopTests](../tests/vtx_render_bounded_xm/ImplicitPatternLoopTests.swift) and runtime controls preserve G37A chronology/source/finite guards. G38B closes pattern-local anchor/counter and natural-entry policy above. Direct cold results preceded the live-consumer repair. Merged [#552](https://github.com/syncomm/voodootrackerx/pull/552) subsequently closes bounded start-aware live entry under #516. Integrated verification remains open. T |
| G41 9xx/900 and sample loop/end boundaries | Bounded integrated in-song lifecycle is CLOSED without a production change.; [Integrated proof and limitations](#g41-integrated-sample-lifecycle); accepted G41B/C laws and 56 historical-only controls retain their scope.; Bounded finite-tail repair is accepted through #574. Gregory owns final cross-family release acceptance under the [roadmap](roadmap.md). |
| E0x/E8x/EFx inert FT2 XM dispatch | Tick-zero and nonzero-tick reference dispatch are dummy/no-op; E8F control agrees. VTX produces no audible effect, matching this bounded target despite legacy deferred diagnostics. Z prevalence; source confidence for E0/EF, no audible foundation gap. |
| Adding E0 filter, E8 panning alias or EF funk/macro in XM | Audible hardware-filter/destructive MOD funk semantics and OpenMPT E8/EF behavior are outside chosen FT2 XM. Keep 8xx support and inert no-op guards. High wrong-target risk; do not import these behaviors as closure fixes. |
| F00 zero speed | Accepted intentional safe musical difference: preserve positive speed/BPM and all nonzero writers, continue finite/bounded traversal and retain raw F00. Both-mode/rate blank controls pin exact ticks, frames, sources and shared-C output. Pinned modern tick dispatch writes zero then wraps to 65535; external caps establish bounded nonprogress, not exact Stop or indefinite hang. [Bounded policy](xm-effect-support.md#intentional-f00-safe-zero-speed-policy) CLOSED through merged #572. |
| OpenMPT/ModPlug X5/X6/X9/XA and Y/Z extensions | Outside original FT2 target; zero stored cases in this population. Classification grants no playback support. Adding them requires a separate compatibility decision. |
| Vxx/Wxx diagnostic unknowns | Classification-only, unused/dummy in pinned FT2. Zero stored cases in this audit population; historical diagnostics do not establish an FT2 effect or prove these bytes are extensions. |

### Volume-envelope closure and Release boundary

Merged [PR #538](https://github.com/syncomm/voodootrackerx/pull/538) closes bounded volume-Lxx loop/end positioning. Merged [PR #539](https://github.com/syncomm/voodootrackerx/pull/539) closes fresh enabled-volume initialization before a nonzero first point; source birth/cursor remain independent. The [warm-reset policy](design/xm-reset-output-ramp.md#intentional-warm-volume-reset) is CLOSED through merged [PR #564](https://github.com/syncomm/voodootrackerx/pull/564). The independently accepted [before-first Lxx policy](design/xm-reset-output-ramp.md#intentional-before-first-volume-lxx) intentionally holds the first value and reaches its authored point/slope. Its bounded codification is CLOSED through merged [PR #565](https://github.com/syncomm/voodootrackerx/pull/565). `XMWarmVolumeEnvelopeTests`, `XMColdVolumeEnvelopeTests`, `XMVolumeLxxLoopEndTests` and runtime-core guards retain both-mode/rate exact-state/window controls. Pan and integrated release obligations remain separate.

Gregory accepted #539's exact-patch, time-limited performance exception. The disclosed public-heavy planning mean is +27.230 ms (95% CI [+2.921,+55.486]); the proposed +25 ms equivalence bound was not established. The RSS margin is also a proposal, not a standing standard. Original absolute startup/planning gates, RSS characterization and optimized native arm64 runtime execution remain for integrated Release qualification. That historical exception expired at the integrated planning/performance/RSS overhaul or earlier producer change and transferred to no other patch. Native arm64 Debug CI and optimized arm64 execution are separate evidence. The bounded #516 contract is closed through #552. Integrated resource and backend-freeze gates remain open.

### G41 bounded offset admission and shared ping-pong geometry

Merged [G41B](https://github.com/syncomm/voodootrackerx/pull/534) preserves 256-decoded-frame
offset units, channel memory, exact routing and G02/G03 ownership; enabled-loop-end
offsets refuse a birth, refused replacements retire and canonical-empty notes
commit eligible memory. G41C's bounded contract is **CLOSED**.
One allocation-free C law projects traversal and Swift's executed pitch history:
`[a,b)` turns at `a/b`, period `2(b-a)`, with reads capped at `b-1`.
Valid `L=1` loops hold their sole sample; exact-turn continuation imports seed
represented PCM before restoring the true cursor. [Endpoint tests](../tests/vtx_render_bounded_xm/PingPongEndpointTests.swift)
cover both signed formats, modes, rates/profiles, changing pitch and ordinary indexed/fallback windows.

Fresh qualification accounts for 552 protected WAV/full-JSON pairs: 548 exact and
four individually explained traversal changes. The other 56 are **HISTORICAL-ONLY / NOT RERUN**:
exact inputs are unavailable, with retained raw-header evidence proving forward-loop scope.
This is not a fresh 608-case pass or final release qualification. All 448 synthetic
variants have classified outputs; 1,344 required plus 448 fallback Float32-byte
continuity comparisons pass. Full Xcode Debug, SwiftPM Debug/Release, C ASan,
both app builds and 16 actual CoreAudio in-song PCM16 comparisons pass. Retained
pinned-native extraction proves structural geometry, not universal FT2 waveform parity.

One matched 40-process Release run passes the original planning/first-Play/heavy
p50 gates at 971.1305/971.718/2146.3395 ms. The planning margin is 0.8695 ms;
heavy median planning rises 24.555 ms (`n=4`), and retained-RSS medians rise
4.1484/5.9922 MiB. Paired intervals span zero, establishing neither equivalence nor
causal regression. No G41B performance exception is inherited. Merged [PR #535](https://github.com/syncomm/voodootrackerx/pull/535) closes this bounded traversal/continuation slice. The integrated lifecycle below closes G41's in-song composition; #516/full G37, separately owned envelope/pan differences, post-song tails and callback RT safety retain their boundaries.

#### G41 integrated sample lifecycle

**CLOSED for bounded in-song offset, loop/end, natural completion and retrigger
composition** through merged [#573](https://github.com/syncomm/voodootrackerx/pull/573).
Existing production behavior conforms. The closure used the verified Markdown-only
scope with ordinary submitted-head CI including ROWSTACK1.

Fresh execution passes 89 existing methods across
[offset admission](../tests/vtx_render_bounded_xm/SampleOffsetAdmissionTests.swift),
[endpoint geometry](../tests/vtx_render_bounded_xm/PingPongEndpointTests.swift),
note-only/E90, Bx/E9, Rxy memory/arithmetic, retirement, pitch-source history,
ECx and pattern-delay coverage. Focused local probes add 12 legal mixed-row
witnesses, 72 natural-completion/action boundaries and two hand-authored PCM
vectors. Both pitch modes and 44.1/48 kHz pass 1,008 exact Float32 delivery
comparisons across full, split, indexed/scan windows, streams and shared-C finite
continuation with row caps 1/3 and irregular partitions. Existing signed 8/16-bit
input controls execute; the additional probes use in-memory public values.

The contract preserves whole-byte per-channel 9xx memory in 256 decoded-frame
units, exclusive physical/loop admission ends and exact routed identity.
Canonical-empty admission, unavailable routes, represented zero-volume PCM and
refused replacement remain distinct. Tone targets retain sounding ownership.
E90, Rxy and delayed births start at zero; nonzero E9 retains its source's offset.
Held local zero remains eligible nonzero dispatch: speed-3 E92 with EE1 fires at
elapsed ticks 2, 3 and 5. Natural completion before/at/after scheduled writers
cannot resurrect the old source; deliberate later births retain distinct
identities. Semantic clocks, gain/pan, release and immutable retiring-generation
deadlines keep their existing owners. At 48 kHz, a refused replacement at frame
2,880 ends its 240-frame retirement at 3,120, without extension by later attempts.
The independent fractional ping-pong vector for `[1,4)` holds sample 3 through
coordinate 4 and returns to cursor 3/direction +1 after 12 half-frame steps.

These probes consume the actual shared C core, not device capture or a new FT2
reference extraction. G41C's historical host/reference evidence above is credited
only within its original scope. The 56 unavailable historical controls remain
NOT RERUN; no fresh 608-case pass is claimed. Post-song transport tails, the
separate one-LSB sum-order residual, performance/RT hardening and final
cross-family release acceptance retain their own gates. The
[roadmap](roadmap.md#physical-idle-and-cold-start-qualification) records the
separate physical host disposition.
No new listening requirement, performance exception, backend freeze or release
claim follows from this unchanged-product closure.

### G40 bounded opt-in FT2 static pan law

The bounded implementation is **CLOSED** through merged [PR #533](https://github.com/syncomm/voodootrackerx/pull/533). The
independently derived native contract is `T(i) = round(65536 * sqrt(i / 256)) / 65536`,
`L = T(256 - b)`, `R = T(b)`. A C-owned immutable table evaluates final byte
indices without callback allocation or table initialization. Existing stored pan,
header/effect conversion, writer precedence and G06/G07 clocks are unchanged;
nearest-byte addressing is confined to the FT2 coefficient evaluator.
All 256 header/8xx bytes, 16 Cx positions, center ties and byte 255 are exact.
The UInt32LE L/R Q16 digest is
`350aa9724b32ab0a3a48071414775821c92f6a3155dbe83c1ed385f416144b50`,
measured independently from pinned ft2-clone `87be42543dac82cf802b5bddad917bda62ace131`.
Byte 255 retains left `0.0625`, right `0.998046875`. FT2 scale stays `0.3125`;
product VTX retains its linear law, unity scale, preview and WAV/M4A defaults.

Full Xcode Debug (1,770), SwiftPM Debug (883) and optimized SwiftPM Release (869)
suites pass with zero failures/skips; ordinary optimized Release app compilation
and matched 40-process original 972/1,000/2,333-ms median gates pass. Paired
planning deltas show no measured increase. These remain bounded median gates,
not tail guarantees. DEBUG-only lock/callback injection executes unchanged;
ordinary Xcode Release tests are not applicable to that current harness and
remain a separate future optimized-test-instrumentation policy question.
No production hook, scheme, CI or Release DEBUG-flag change is included.

The accepted protected gate is **360/360 exact VTX WAV/full-JSON pairs plus
248/248 accounted FT2 audio/center-coefficient diagnostic changes**, with every
other serialized semantic field exact and frozen expected files untouched.
Four legacy G34 synthetic controls retain limited inherited generator provenance;
no unavailable original-generator proof is claimed. Both Linear/Amiga modes at
44.1/48 kHz, whole/window PCM, source/cursor invariants, focused C ASan and four
canonical Debug CoreAudio in-song PCM16 captures qualify the bounded contract.
The native reference is numerical extraction, not universal FT2 GUI waveform
parity or musician listening. Neutral G06 and the characterized final bytes 96
and 224 are covered. Fractional/Q8/point-64 and logical sustain/release were
separate from G40's evidence. Their bounded closures, #516, G41 and finite-tail
acceptance are recorded above. Broader envelope and integrated output
qualification remains OPEN.

### G39 phase consumption and remaining range

**The bounded parent G39 in-song 4xy/6xy/7xy/Bx interaction contract is CLOSED.**
Merged-source acceptance covers the six families below in Linear and Amiga at
44.1/48 kHz. All compiled source, tests and project bytes match the qualified
producer accepted in [PR #531](https://github.com/syncomm/voodootrackerx/pull/531);
the canonical CI path correction changes no musical behavior.
[Native arm64 CI #1093](https://github.com/syncomm/voodootrackerx/actions/runs/41709276271/job/126172773350)
uses the canonical Debug app and passes the actual worker-prewarm XCTest.

| Family | Exact bounded contract | Mode/rate cases | Required semantic/native/host observations | Merged-byte evidence | Exclusions | Result |
| --- | --- | --- | --- | --- | --- | --- |
| R1: tone bridge | Bx/non-Bx with 3xx/300/5xy, E30/E31 and later automatic-only ticks. | Linear/Amiga × 44.1/48 kHz. | Bx precedes actual nonzero-tick tone; separate causal requests retain source/cursor; tone owns the later G32 physical ordinary-intent latch while semantic final pitch remains independent. | [BxToneOrderTests](../tests/vtx_render_bounded_xm/BxToneOrderTests.swift); fresh Bx+303 host/adapter smoke and identical-producer native/reference, callback and partition bridges. | Live cold selected starts under #516; unchanged targets may deduplicate physical C delivery. | PASS |
| R2: E9 bridge | Bx with E90/E91/E92/E93/E97, E4 suppression, memory and silent/release routes. | Linear/Amiga × both rates. | Bx precedes each real nonzero E9 reset; generation-stable raw birth supersession remains observable; newborn owns later pitch, with no phantom outgoing write. | [BxE9OrderTests](../tests/vtx_render_bounded_xm/BxE9OrderTests.swift); fresh E93 hosts and identical-producer native/reference/source and delivery controls. | E90 retains its distinct row-entry contract; post-song tails remain separate. | PASS |
| M: modulation/volume | 4xy/6xy/Bx/7xy, volume-column Ax speed, Axy/5xy/6xy slides and global/volume/envelope composition. | Linear/Amiga × both rates. | Each executed call consumes canonical phase; each admitted final target applies each factor once. Seeded slide replay preserves nonzero-tick admission and speed-1 exclusion. Same-row Bx+ramp starts at volume 32, not the former erroneous 63; the distinct prior-row phase-160 witness still correctly reaches 63. | [BxTremoloPhaseTests](../tests/vtx_render_bounded_xm/BxTremoloPhaseTests.swift), [KeyOffVibratoTests](../tests/vtx_render_bounded_xm/KeyOffVibratoTests.swift), [VolumeSlideMemoryTests](../tests/vtx_render_bounded_xm/VolumeSlideMemoryTests.swift) and [GlobalVolumeSlideTimingTests](../tests/vtx_render_bounded_xm/GlobalVolumeSlideTimingTests.swift); fresh phase assertions plus identical-producer mixed native/reference/host, slide and partition evidence. | Independent intentional warm-reset/before-first seek policies and pan-clock/reference residuals; static pan law remains owned by G40. | PASS |
| L: source lifecycle | EDx/ECx/Kxx/E9x/Rxy with note-only, instrument-only, declared-empty, completed and audible released routes. | Linear/Amiga × both rates. | Exact playable births, resets, generation/cursor and release ownership; released key-off+B8 row 1/tick 2 Q16 is 11933/10963 Linear and 12109/11125 Amiga at 44.1/48 kHz; no invented empty source. | [KeyOffVibratoTests](../tests/vtx_render_bounded_xm/KeyOffVibratoTests.swift), [DelayedInstrumentOnlyTests](../tests/vtx_render_bounded_xm/DelayedInstrumentOnlyTests.swift); fresh release hosts/focused cursor assertions and identical-producer lifecycle native/host bridges. | FT2 empty-route generation numbering is explicitly normalized to playable births; note97+ED1 release precedence stays with the post-G41 trigger/release audit. | PASS |
| A: G32 composition | Independent automatic reset/phase/sweep and final held pitch after ordered ordinary output. | Linear/Amiga × both rates. | Semantic held pitch, raw native intent and physically deduplicated publication retain separate authorities; meaningful targets preserve generation/cursor. | [InstrumentAutovibratoPublicationTests](../tests/vtx_render_bounded_xm/InstrumentAutovibratoPublicationTests.swift) and [composition tests](../tests/vtx_render_bounded_xm/InstrumentAutovibratoCompositionTests.swift); identical-producer automatic native/actual-host and partition bridges. | [Approved G32 reference differences](design/xm-final-pitch-publication.md#compatibility-disposition-separate-from-architecture-approval); no universal raw FT2 parity. | PASS |
| T: traversal | EEx and channel-ordered Bxx/Dxx/E6x, actual zero/nonzero ticks, held traversal and clock/source continuity. | Linear/Amiga × both rates. | One fresh entry, nonzero held-zero dispatch, pattern-local E60/implicit-row-0 counters and natural row-0 entry; exact applied frames and finite guards. | [PatternDelayTests](../tests/vtx_render_bounded_xm/PatternDelayTests.swift), [TraversalPrecedenceTests](../tests/vtx_render_bounded_xm/TraversalPrecedenceTests.swift), [ImplicitPatternLoopTests](../tests/vtx_render_bounded_xm/ImplicitPatternLoopTests.swift); fresh held-traversal hosts and identical-producer native/partition controls. | G38B intentional reference policies remain. Live cold nonzero-order/row start was outside this verification and later closed under #516/#552. | PASS |

Fresh merged-source checks comprise the canonical Debug build/prewarm regression,
31 focused tests including the 24 original Fxx digest assertions, and 16 actual
Debug host captures for Bx+303, E93, released B8 and held traversal. All 16 match
exact in-song PCM16 and accepted applied-event/source/frame observations; 12 pass
full strict comparison and four retain their known release-row tails. Actual-host
traces do not serialize source cursors; native/reference proofs and focused
before/after voice assertions own that evidence. No fresh listening is claimed.

Identical-byte carried qualification includes 128 native bridges, 68 reference
controls, 96 native callback trials, 144 offline partition/replay checks and the
broader Debug/optimized inspection Release actual-host matrices. Rehashed
protected inputs and complete outputs retain all 608 accepted pairs. SwiftPM
Debug/ordinary Release 881/867, Xcode Debug/inspection Release 1770/1770, ASan 57,
Python 336 and 56 public fixtures are carried, not rerun; 1769 is the older Xcode
count before the canonical prewarm test was added. Ordinary Release performance
is separately bound to its original matched run below.

G39A consumes canonical vibrato phase at each ramp-tremolo invocation. With
speed 6/BPM 125, C-4/instrument 1 with column A8, then B8, E71 and 748 reaches
row 3/tick 1 at frame 16758/18240 at 44.1/48 kHz: phase 160 gives output 63
from base 32 in both FT2 and VTX. Mixed Bx+400/600 preserves both ordered
executions and reaches phase 224; concurrent Bx+748 reads phase 128 at tick 4
and outputs 51. The projection removes only later Bx invocations from the
canonical row-end phase, using actual elapsed ticks through EEx. It leaves the
pitch engine and its two ordered requests unchanged. Legacy observer fields
remain frozen diagnostic evidence with no audible authority.

Pinned native observations and original regressions qualify 904 tremolo
invocations in 96 mode/rate controls. Source/pitch chronology, existing ordinary
and quick output ramps, retained/retiring generations and complete protected
JSON/PCM remain exact. Whole/window/split/stream, actual optimized CoreAudio,
full suites and paired Release ceilings qualify this bounded phase contract.

**G39B is CLOSED for bounded Linear vibrato output projection.** Temporary
4xy/6xy/Bx output uses native UInt16 storage after truncating the base and adding
the existing signed integer modulation. The canonical base, portamento state,
phase/memory and ordered writers remain independent; nonfinite output is refused.
Raw note 1/finetune -128 produces 7744 + 119 = 7863 at row 1/tick 1,
frame 6174/6720 at 44.1/48 kHz. Raw note 96/relative +23/finetune +127 produces
68 - 119 = native word 65485 at row 1/tick 4, frame 8820/9600, with Q16 steps
832863/765192. The unchanged exit path restores canonical base when necessary;
this adds the previously redundant low-witness restoration at row 3/tick 0.
G30 conversion, zero-step hold, G32 publication, Amiga arithmetic, source ownership
and the C mixer/host remain unchanged.

Scoped inherited protection is exact: P0's 96 G38B and P1's 504 unaffected pairs
retain whole WAV and complete JSON bytes. P2 consists only of
`linear-low-note-square` and `linear-upper-note-square` in Linear mode at
44.1/48 kHz, each in Float32 and PCM16: eight reference-qualified historical-byte
changes, never an assertion of 608 unchanged pairs. Native period/step and exact
frame/source/cursor chronology, unchanged prefixes and necessary exit restoration
justify every changed artifact. No other identity, frozen hash or tolerance changes.
Actual optimized and ordinary Release CoreAudio PCM16, 511/512/513-frame native
callback partition proofs, full suites, sanitizers and paired Release ceilings
qualify the bounded contract. Matched reference audio retains separately measured
interpolation arithmetic residuals; no universal PCM parity is claimed.

**G39D is CLOSED for bounded Bx + effect-column 3xx/5xy dispatch and delivery.**
Each real nonzero tick executes Bx against the continuous pre-tone base before
movement/E3 projection. Both causal requests survive through runtime, scan,
indexed/staged, window and continuation consumers. G32's physical ordinary-intent
latch retains the last actual tone output for later automatic-only ticks; its
semantic publisher, oscillator/composition policy and unrelated ordering remain
unchanged. [BxToneOrderTests](../tests/vtx_render_bounded_xm/BxToneOrderTests.swift)
and both-rate/mode native, optimized actual-host and partition controls qualify
phase/memory, source/cursor, exact steps, output and carry. All 608 inherited
WAV/full-JSON pairs reproduce accepted post-G39B bytes, preserving original P2
history. The bounded parent G39 in-song acceptance ledger above is CLOSED.

#### G39E: Bx/E9 and scoped planning exception

**Merged G39E preserves bounded Bx/E9 ordering.** Bx executes before each actual
nonzero-E9 reset; later children follow the newborn generation. Immutable native
writer spans retain the superseded raw birth child and its distinct E9 cause,
while physical C delivery suppresses that child. Frozen vibrato diagnostic bytes,
held output volume, E4 suppression, memory variants, G32 ownership and 5-ms
retirement retain their qualified contracts.
[BxE9OrderTests](../tests/vtx_render_bounded_xm/BxE9OrderTests.swift) and the
qualified native, protected-output, delivery, host and full-suite evidence cover
this bounded repair. Merged G39F preserves Bx on audible released sources and
per-tick ramp-tremolo projection. The bounded parent G39 in-song contract is
CLOSED under the accepted ledger above.

The accepted performance exception is **planning p50 ≤1,000 ms for this G39E
repair only**, identified by the six-file implementation patch SHA-256
`bd278af0c3f6fa91102186c5d767af11ad18694402abed732ca439cf1a446106`.
The original **972-ms planning-p50 gate remains FAIL**: historical repair
979.4455 ms (+7.4455 ms) and fresh matched repair 983.004 ms (+11.004 ms).

| Measure (ms) | Historical base / repair | Fresh matched base / repair |
|---|---|---|
| Planning p50 | 953.2995 / 979.4455 | 980.720 / 983.004 |
| Planning p90 | 972.353 / 989.415 | 1023.339 / 1013.756 |
| First Play p50 | 952.842 / 978.517 | 979.395 / 982.984 |
| Heavy planning p50 | 2136.256 / 2135.6095 | 2169.832 / 2160.308 |

First Play p50 ≤1,000 ms and heavy planning p50 ≤2,333 ms are unchanged and pass.
Some actual runs exceed one second: matched repair planning max 1031.491 ms,
4/16 planning runs above 1000 ms, and first-Play p90 1014.255 ms. p90 is
descriptive; this exception grants no universal sub-second playback guarantee.
Historical paired mean +16.1775 ms (95% interval +1.0333 to +30.9589) and matched
paired mean −1.9302 ms (−18.6544 to +12.8818) remain distinct from the matched
difference of p50 +2.284 ms. A stable repair penalty is not reproduced; equivalence
is unproven, the fresh base itself exceeds 972 ms, and environmental uncertainty
remains. This is accepted performance debt, not a code-level performance fix.

Gregory owns the debt pending the dedicated planning/performance overhaul. The
exception expires at that overhaul or an earlier change to this planning producer
requiring requalification, whichever occurs first. Other patches do not inherit
it; global performance gates and the existing overhaul sequence remain unchanged.

#### G39C: Debug prewarm stack lifetime

Event assembly starts only after adaptation returns, removing the registered
Bx+303 and held-traversal Debug prewarm stack-guard crash. The worker stack policy,
event materialization and pitch/effect semantics are unchanged. Measured x86_64
Debug vibrato-entry headroom rises from 9,032 to 133,752 bytes; this sampled
boundary is not a universal stack bound. Native arm64 CI independently passes
the canonical Debug worker prewarm regression. Real canonical Debug host
controls pass and all 608 protected WAV/full-JSON pairs reproduce their accepted
contents, retaining the 600 unaffected / eight historically qualified split.

Matched ordinary Release p50 gates pass: planning 969.629 ms <=972,
First Play 970.875 ms <=1000 and heavy planning 2126.769 ms <=2333.
The planning margin is 2.371 ms. One sentinel planning/First Play run exceeds
1000 ms (maxima 1054.931 / 1053.630 ms); one heavy run reaches 2371.324 ms.
These are bounded median gates, not tail guarantees or proof of zero attributable
cost. No G39E exception is inherited; its historical failed gate remains above.

All six preregistered families pass merged-source bounded in-song acceptance
above. The historical runtime/offline post-song discrepancy (first frame 11528
after song end 11520, 9512 samples, maximum 289 PCM16 LSB) and other release-row
tails were separate from the accepted one-LSB sum-order residual. The bounded
finite-tail correction subsequently closed through #574. Broader host/offline
parity stays open. G40, G41, the bounded #516 contract and callback safety
have their respective acceptance boundaries. Integrated planning/resource and
release qualification remains OPEN.

### Decision inputs and current status

Impact/severity and prevalence are in the preceding matrix/ledger. The table
below supplies dependency leverage, isolation, reference confidence, testability
and architectural risk for the closed foundations and remaining inventory,
without invented scores.
Closed rows retain their decision inputs for traceability. **High**
confidence means current tests/source plus a fresh distinguishing control;
**bounded** means a parent/known boundary is established but interactions are not.
Temporary controls are evidence, not newly committed regression tests.

| IDs | Dependency leverage / implementation isolation | Reference confidence / focused test | Architectural risk |
| --- | --- | --- | --- |
| G02 | CLOSED, bounded onset; reusable new-source start, C voice initialization and window carry. | High for onset; constant source at both rates and truncated windows. | Medium: per-voice transition state; source identity and first sample matter. |
| G03 | CLOSED, bounded song retirement; shares N with onset while owning outgoing-source overlap. | High; two constant sources, consecutive replacement and window split. | Medium: bounded retiring voices and overlap limits. |
| G04 | CLOSED, bounded retained-source cut; reuses O to keep source/cursor and lower base/output. | High for ordinary cuts; EC0/EC3 plus later volume restoration, speed 1 and hard stop. | Medium semantic-lifetime risk, little new callback state. |
| G05 | CLOSED above; reuses O for represented XM sources from birth, preserving generic C controls. | Bounded; plain vs managed updates at two rates, quick/ordinary changes and protected G32 IDs/order. | Medium: generic mixer clients and double-ramp regression. |
| G17 | CLOSED above; reuses F and existing lifetime eligibility. | Directional replay, cold restoration, deduplication and mode gates are pinned. | Adapter-only memory; no C-state or callback changes. |
| G18 | CLOSED above; reuses F and existing lifetime eligibility. | Directional/family independence, cold restoration, deduplication and mode gates are pinned. | Adapter-only memory; no C-state or callback changes. |
| G19 | CLOSED above; ordinary source routing with instrumentless channel carry. | Tick-zero shapes, release metadata, exact routes and both-rate delivery are pinned. | No interval memory, Rxy coupling, DSP or ramp changes. |
| G20 | CLOSED above; two semantic bytes in existing padding, separate from E9. | Independent resolution/provenance/lifetime, replay/explicit PCM and event delivery are pinned. G21 separately closes native outgoing-source retirement delivery. | G21/G22 semantic closures remain unchanged; the native retirement policy is reused. |
| G21 | Semantic counter/carry and bounded offline outgoing-source retirement are CLOSED above. | Tick-zero gates, interval zero, reset boundaries and semantic carry remain pinned; native old-generation retirement, overlapping deadlines and continuation agree in both modes/rates. | G22 arithmetic and the narrow C exclusion are unchanged; the qualified musical-study numerical difference has a separate narrow policy and broader host/offline qualification remains OPEN. |
| G22 | CLOSED above; one pure integer helper at the existing R execution point. | Exhaustive 0...64 vectors, repeated scaling, carried-state integration and both-rate delivery are pinned. | G20/G21 semantics, ChannelState layout and callback/DSP remain unchanged. |
| G23 | CLOSED above; shared retained-source routing and instrument reset authority. | Pinned row-entry/delayed state, exact routes, speeds/Fxx, column ordering, lifetime and both-rate delivery. | No ChannelState growth, callback/DSP change or ramp redesign; G24 remains separate. |
| G24 | CLOSED above through existing release/reset/writer and semantic carry authorities; host delivery and startup attribution pass. | Raw K00, later masked ticks, default/writer ordering, ownership and cold consumers are pinned. | No ChannelState growth, second release engine, callback/DSP or ramp changes. |
| G25 | CLOSED in-range ordering above; pure remaining-tick selector at the existing pitch seam. | Speeds 1–8, asymmetric/single-nibble controls, Fxx, source carry and both-rate delivery; G30B closes bounded B-7 projection separately. | No ChannelState growth, conversion, DSP/callback or startup architecture changes. |
| G26 | CLOSED in-range above; shared G25 selector plus existing Amiga lookup. | Both-rate tuning/octave, Fxx, source/cursor and whole/window/core/host controls; paired Release planning/cache and startup attribution pass. G30 boundaries remain pinned separately. | No ChannelState, lookup/clamp, portamento, DSP/callback or startup architecture changes. |
| G28 | CLOSED above; reuses both ownership paths, Amiga 3xx and the shared A/5/6 writer. | Pinned 5xy/500 and Fx/F0 controls, both-rate reference audio and runtime/window/host delivery. | No new pitch/memory/reset/source or callback authority; G30 and parent pitch limitations remain separate. |
| G29 | CLOSED in-range above; existing memories, scheduler and ordinary trigger lookup. | Fine/extra-fine grid, E5 overrides and five actual crossings match pinned FT2 at both rates. | No ChannelState growth, target/direction authority, C/DSP/callback or startup architecture changes; G30 remains separate. |
| G30A / G30B | Both bounded contracts and their combined verification are closed above. | Numerical fingerprints, explicit admission/reset/cache ownership, native-word slide/tone boundaries, bounded arpeggio projection and both-rate source/frame parity. | ChannelState remains 1152 bytes; no C DSP/callback, parser/document or startup architecture rewrite. |
| G31 | CLOSED above; one volume-only Q8 policy in existing direct/carried S/O factors. | Signed nongrid slopes, endpoints, carry/clamps, sustain/release and both-rate delivery are pinned. | No state growth, extra pass or C change; volume-Lxx/cold initialization and pan/G40 remain separate. |
| G32 | CLOSED, bounded VTX policy; reuses period update path with independent instrument phase/sweep state. | Approved waveform, bounded sweep, release/reset and note-only controls; intentional reference differences remain explicit. | Medium: planned state and independent effect-vibrato ownership. |
| G33 | CLOSED above; existing pan/tick writer with channel memory. | High for absent parent, bounded quirks; nonzero ticks, P00/mixed nibbles and PE interaction. | Low/medium: pan writer precedence. |
| G34 | CLOSED above; counter/memory through the existing O final-output authority. | Bounded T00 replay, signed phase, Fxx, trigger carry and envelope/volume writers are qualified and maintainer-accepted. | Medium: independent output mute versus base-volume mutation. |
| G35 | Ordinary timing/dispatch CLOSED using T and existing Q2 delivery. | Both-mode/rate ordinary EE/Fxx/last-writer and source/clock controls are qualified; local combined B/D/E6/EE is implemented under G38A; G38B local/safety policy is CLOSED. | Effective speed and actual tick count remain distinct; no callback rewrite or cap change. |
| G36 | CLOSED above; projects audible tone output through the existing bounded grid and final-pitch publisher. | Both-mode/rate crossings, ties, aliases, tuning, continuous clamps, shared tone consumers, source lifetime and delivery are qualified. | ChannelState/child strides remain 1152/144 bytes; no extra event array or C/host/callback change. Bounded in-song modulation interactions are closed under G39 above. |
| G37 | CLOSED through merged #552 for bounded cold live entry and explicit user Loop under the [#516 contract](design/user-pattern-loop-continuation.md). | G37A and accepted G38B remain protected. Local/source controls, exact-head native qualification and maintainer merge qualify the bounded contract. | Gregory owns integrated resource/release acceptance. Ordinary authored Bxx cycles follow the separate [bounded playback contract](design/ordinary-cold-start-continuation.md). Finite analysis guards and unknown cyclic TIME remain. |
| G38 | CLOSED, bounded G38A/G38B contract through the existing traversal owner. | Ordered B/D/E6/EE plus pattern-local anchors/counters, row-0 natural entry and documented safe input/restart scope. Both-mode/rate source/frame/delivery controls distinguish intentional FT2 differences. | Existing long-pattern behavior, finite/capacity guards and host/callback authority remain; no legacy profile or new planner. |
| G39 | CLOSED for the six-family bounded in-song interaction contract above. | Merged-byte identity, concrete semantic/native/delivery assertions, actual Debug hosts, native arm64 CI and protected outputs qualify the contract. | Broader pan, host/offline parity and integrated resource/release gates remain OPEN. The respective bounded tail, G41, #516 and callback contracts are recorded separately. |
| G40 | CLOSED for merged bounded FT2 coefficient evaluation. | Native Q16 bytes, source/cursor and protected 360/248 partition. | VTX defaults unchanged; broader pan-envelope exclusions remain. |
| G41 | CLOSED for bounded integrated in-song lifecycle through #573. | Shared endpoint geometry, exact continuation, L=1 and original performance gates. The 56 historical-only controls remain NOT RERUN. | Broader integrated release acceptance remains. |

### Dependency graph and transition boundaries

```mermaid
flowchart TD
  S[Existing channel and silent-route semantics] --> G[Song gain ownership]
  O[Existing final L/R targets] --> G
  S --> P[Audible pan-envelope factor]
  O --> P
  P --> L[Lxx pan positioning]
  S --> Q[ECx zero-volume source retention]
  O --> Q
  N[New source and retiring source output state] --> A[Onset ramp]
  N --> R[Replacement overlap]
  M[Channel effect memory] --> V[Volume fine-slide and R memory]
  F[Frequency-mode period math] --> I[Amiga pitch families]
  F --> C[Arpeggio tick selection]
  T[Pattern traversal state] --> E[Pattern delay and loop ordering]
```

G01 and pan output both reuse S/O without a new render-callback state machine.
Onset/replacement need new-source/retirement state, not another envelope clock.
G04 implements a **separate semantic contract**: set channel base/output to
zero, retain the active source/cursor and use existing O quick targets. It may
share the 5 ms duration/curve machinery with onset, but not trigger, retirement
or hard-stop policy. Internal hard stops continue to retire immediately.

Memory, timing and mode math are separate axes. A corrected parent does not
implicitly close cold zero memory, and an Amiga representation factor does not
justify changing already correct 2xx/3xx. Pattern delay/loops alter the frame
plan; their changes do not belong in a ramp or callback-safety PR.

Directional memory is confirmed by the pinned
[fine-pitch](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L620-L648),
[fine-volume](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L685-L713)
and [extra-fine](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L1182-L1219)
handlers. [P/T handlers](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L2106-L2161)
establish whole-byte replay only; they do not supply exhaustive counter/output
evidence. Source confirmation does not turn these gaps into closed VTX work or
alter the audit population below.

### Fresh prevalence and evidence

The original audit population below remains fixed; later G08–G28 fixtures and
closure controls are listed in the closed contracts above.

The population is the **16 project-generated fixture files**: 14 Linear and two
Amiga. This measures public regression coverage, not real-song prevalence.
No explicit private label map was supplied; private evidence was skipped for
every row. Twenty-two additional temporary synthetic controls distinguish gaps
but are excluded from this population and are not committed fixtures.

`M` = modules; `S` = stored cells (metadata rows count declared headers/curves);
`L` = listed bounded decisions, or source events for metadata/trigger cohorts;
`D` = observed diagnostic decisions, with the applied subset shown when smaller
(source cohorts: accepted voices); `V` = distinct stored parameters, notes or
metadata values. `Lin/Ami` splits **stored** occurrences.
`—` means no trustworthy statistic for that layer, not zero or inferred parity.
Grouped rows preserve family counts; candidate-specific absences are marked Z.

| Key / population behavior | M | S | L | D | V | Lin/Ami | Public authority |
| --- | ---: | ---: | ---: | ---: | ---: | --- | --- |
| N normal-note/source cohort | 16 | 137 | 119 | 119 | 12 | 125/12 | All fixtures; tone-target and empty-route notes need not create a source. |
| R same-channel replacements | 12 | — | 88 | 88 | — | — | Current lifetime diagnostics: 79 Linear / 9 Amiga replacement applications; no stored replacement opcode. |
| Q positive quiet headers | 5 | 12 | 15 | — | 5 | 12/0 | Metadata/default/empty-slot/note-only fixtures, including declared zero-PCM slots. |
| PE nonneutral enabled pan curves | 2 | 2 | 3 | — | 2 | 2/0 | Evidence-baseline fixture counts; G06 now adds public model regressions for their audible factor. |
| PE-clock all enabled pan curves | 5 | 6 | 18 | — | — | 6/0 | Includes neutral curves; clock presence does not imply audible movement. |
| VE enabled volume curves | 6 | 8 | 21 | — | 7 | 8/0 | Envelope/keymap/default/reset/routing fixtures; not all slopes test Q8 arithmetic. |
| AV nonzero instrument autovibrato | 1 | 1 | 2 | — | 1 | 1/0 | Historical coverage counts for `instrument-envelopes-keymap.xm`; enabled G32 composition now has dedicated numeric/publication/runtime controls. |
| PA noncenter sample-header pan | 4 | 15 | 12 | — | 6 | 15/0 | Metadata/default/empty-slot/routing fixtures. |
| A Axy including A00 | 1 | 2 | 2 | 2 (1 applied) | 2 | 2/0 | `effect-memory.xm`; one no-op/clamp outcome. Cold-restoration control is separate. |
| 5 5xy including 500 | 3 | 4 | 4 | 4 (2 applied) | 2 | 4/0 | Scaling/memory/routing fixtures; two no-target decisions. |
| 6 6xy including 600 | 3 | 25 | 25 | 25 | 7 | 22/3 | Vibrato/Amiga/memory fixtures; completed tick schedule. |
| TR 7xy / E7x | 1/1 | 37/8 | 37/8 | 37/8 | 4/8 | 37/0; 8/0 | `tremolo-effects.xm`; 26 700 cells and 28 zero-nibble cells. Unit tests cover all 16 E7 aliases. |
| UP 1xx | 1 | 2 | 2 | 2 | 2 | 2/0 | `portamento-scaling-linear.xm`. |
| DOWN 2xx | 2 | 4 | 4 | 4 | 2 | 2/2 | Both scaling fixtures, including zero memory. |
| TONE 3xx | 4 | 7 | 7 | 7 | 3 | 5/2 | Scaling/routing fixtures; Amiga 3xx and 300 both applied, one 300 reuse. |
| V 4xy | 3 | 46 | 46 | 46 | 6 | 25/21 | Vibrato/Amiga/memory fixtures; 20 memory reuses. |
| FP E1x/E2x nonzero | 1 | 2 | 2 | 2 | 2 | 2/0 | Linear scaling fixture. E10/E20 are Z. |
| XP X1x/X2x nonzero | 1 | 2 | 2 | 2 | 2 | 2/0 | Linear scaling fixture. X10/X20 are Z. |
| VF volume-column Fx/F0 | 2 | 3 | 3 | 3 | 3 | 3/0 | Linear scaling/routing fixtures. Amiga Fx was Z in this fixed audit; G28 adds its regression above. |
| 8 effect-column 8xx | 2 | 2 | 2 | 2 | 1 | 2/0 | Metadata/default fixtures; parameter E0 only. |
| K Kxx | 2 | 2 | 2 | 2 | 1 | 2/0 | Instrument-only and empty-slot fixtures; K00 only. |
| Z absent candidate cases | 0 | 0 | 0 | 0 | 0 | 0/0 | Each of: Hxy/H00, EA/EB, E10/E20, X10/X20, EC, ED, E9/E90, R, L, nonzero 0xy, E5, P, T, E8, EE, E3, B/D/E6, volume 6/7, 8/9, D/E, A/B, C; nongrid finetune. Amiga-specific missing families also have zero stored cases. |

Z means a hole in this committed fixture population, not rarity or permission
to defer. Several cases have embedded Swift test stimuli; the new controls
provide independent FT2 distinctions, not evidence of committed regression
completion. G01's 15 source events are a coverage signal, not a corpus rate.

Fresh consolidated runs: `corpus_map update` on the public fixture directory;
`residual_scan summarize` with that explicit public map, coverage and triage outputs;
`effect_coverage summarize` on 16 compact artifacts; `audio_compare compare` on
24 pinned-reference pairs (two committed fixtures plus 22 controls);
`reference_triage correlate` for quiet-header levels and `focused-window` for
onset/cut; `runtime_trace summarize` and `correlate-window` for canonical-host
delivery. Schemas/wrappers are unchanged. All WAVs, maps, traces, observer source,
JSON, reports and logs remain external temporary artifacts.

The compact coverage total is **272 detected, 268 applied, four no-op outcomes,
45 memory reuses, zero deferred/unsupported/missing-memory decisions**. The four
no-ops are two 5xy no-target, one Axy no-change and one inactive note-off. These
counts describe this deliberately supported-path fixture pack; they do not
close absent commands or certify audible parity. The fixed scanner agrees with
37/37 7xy, 8/8 E7x and 2/2 Amiga 3xx coverage. That fixed audit predates
G28; its Amiga 5xy/Fx absence is covered by the new regression above. No
material scanner/renderer/runtime contradiction remains in the audit.

Temporary controls use project-generated looped mono PCM and explicit small
cell sequences, with constant PCM for level/ramp isolation: header 16 then C20,
instrument-only reset and note-only continuation; note replacement then EC0 or
EC3 at both rates; 61/71/81/91/C8/D0/E0/D1/E1; A4/B8; H01/H00/H12;
EA1/EA0/EB1/EB0/E11/E10/E21/E20/X11/X10/X21/X20; 748 then cold A00;
R93/R00/R03/R90, R63 and envelope-bearing R93/E93/E90; instrument-only ED1
and note ED3; L08 with paired volume-sustain flags; mode-paired 037/104/fine/
extra-fine/E51/304/501/F1; nongrid finetune +1; autovibrato; P01/T11/E8F/EE1/
E31; and E61 without E60. Combination probes establish the listed distinctions,
not exhaustive interaction parity.

Runtime captures use the VTX profile, matched against separately rendered VTX
offline audio, not the FT2 comparison profile. Correlations exceed 0.999999998
and maximum error is below `2.64e-5`, consistent with Float32/PCM16 quantization.
Late PlaybackEngine row-transition breadcrumbs are scheduler observations, not
late C event application. Post-song silence in delivery summaries does not
establish callback underruns or resolve `VTX-D1-001`.

### Known reference differences and deferred boundaries

The bounded G40 law and merged #538/#539 volume-envelope slices are Closed.
Warm reset is CLOSED through #564 under its [intentional bounded policy](design/xm-reset-output-ramp.md#intentional-warm-volume-reset).
The accepted [before-first Lxx policy](design/xm-reset-output-ramp.md#intentional-before-first-volume-lxx)
is CLOSED through merged #565. The [intentional pan release policy](design/xm-reset-output-ramp.md#intentional-logical-pan-sustain-release)
is CLOSED through merged #563. Broader output qualification remains OPEN. G05's bounded
final-output admission is closed above; generic non-XM/editor-preview ramp policy
is unchanged. Current
[volume ownership](design/xm-volume-ownership.md)
and [reset/output design](design/xm-reset-output-ramp.md) deliberately preserve
the VTX static pan law and bounded, non-wrapping G06 output. The normal-domain
pan Q8 policy is separate from its extreme reference-wrap difference. Bounded G31 volume Q8 arithmetic is closed
separately above. Song header scaling is owned by channel defaults and consumed
once. A future slice
must explicitly revise its owned policy and focused tests. Neither the retained
label nor an aggregate audio correlation proves a difference inaudible.

Current classifications are in the primary inventory and Outside v1 table above; the original boundary rationale is retained in the [technical inventory evidence](#technical-inventory-evidence).

Bounded G33 Pxy and G34 Txy are CLOSED under the accepted merges above.
Any remaining Amiga/memory interaction must keep its named boundary above;
closed G17/G18/G27/G28/G29/G30 foundations are not missing implementations.
No new product exclusion is adopted by this reconciliation. Bounded export's finite one-pass/end/loop-guard policy
is distinct from reference indefinite replay; document and test that boundary
without ignoring supported in-song traversal. Editable Amiga admission and RT
callback hardening remain outside this branch and recommendation.

### G01 completion boundary

Sample-header volume initializes/restores the cached channel default, and song
gain consumes channel/output volume once. Header 16 gives default gain `0.25`;
C20 gives `0.5` independently of the original header. Represented mapped PCM at
header volume 0 remains an active source: initial output and cached reset are
silent, while later Cxx reveals its continuing cursor without a new trigger.
Canonical empty/unrepresented routes remain source-less.

The song-only resolver eligibility keeps canonical identity/map validation and
strict routing under accepted Policy B. Preview availability, safety gain and headroom retain
their prior policy. G01 adds no render-callback state and leaves default reset,
note-only state carry, tremolo output, global volume, envelope/fadeout, causal
release and final-L/R transitions intact. G04 closes the bounded ECx contract
separately; G02/G03 onset/retirement, G05 final-output admission and G32 autovibrato
are closed within their stated bounds. Pan laws and other effect interactions
retain their separate closure obligations; generic non-XM/editor-preview ramps
retain their existing policy.

### Overall milestone closure criteria

For each supported case below, require a public synthetic regression, pinned
reference semantic/frame/output expectations and matched runtime/offline/window
verification where audible. A retained difference must be explicitly outside
v1, accepted as an architectural deferral with rationale, or proven inaudible/
nonsemantic within the supported scope. Otherwise the milestone stays open.

| Domain | Required exit evidence |
| --- | --- |
| Routing/defaults and loaded ownership | Exact keymap/sample identity, declared empty/sparse routes, cached defaults, explicit/instrument-only/note-only precedence and no fallback. Loaded MOD/XM stays read-only; audition/export/copy grants no source ownership. |
| Linear and loaded Amiga pitch | Mode-specific normal/finetune/relative-note periods, all in-scope pitch families, modulation, clamps/wrap/zero-step and integer reference conversion boundaries. Correct Fxx/portamento units remain closed; missing families and memory cannot borrow that closure. |
| Volume/global volume | One header/channel default ownership, base/output writer precedence, slides/fine slides/global fanout, tremolo/tremor and exact memory initialization/replay/clamps. |
| Panning | Exact static values and conversion law, pan slides/zero quirks, audible pan-envelope factor, sustain/loop/release/reset and Lxx positioning/gates through one final-L/R authority. |
| Volume envelopes and release/fadeout | Segment arithmetic/edges, sustain/loop, Kxx/note-97/default ordering, silent channel clocks, resets and integer fadeout; floating/Q8 differences explicitly resolved or justified. |
| Effect timing and memory | Tick 0 versus nonzero ticks, speed 1 and changing Fxx rows, zero whole/nibble parameters, cross-family/channel memory, cold valid zero and no-source states. Recognition/listing/application counts alone do not qualify. |
| Trigger/retrigger/delay/cut and ramps | New onset/replacement overlap, ED note/instrument-only, E9/E90, R counter/memory/volume/semantic carry, ECx retained source versus immediate internal hard stop; ordinary/quick/generic targets and window continuation at both rates. |
| Pattern traversal | B/D/E6/EE per-channel precedence, implicit/explicit loop starts, counts/restarts/bounds, row duration and exported finite-end guards; no unexplained in-song timing divergence. |
| Runtime/offline/window and rates | Shared planned/applied event frames, host provenance, whole/window carry, 44.1/48 kHz sample-time/ramp conversion and PCM-format-aware tolerances. No audio-profile mismatch or late UI breadcrumb masquerading as a C scheduling failure. |
| Scope/deferred differences | Every remaining row implemented and proven, explicitly excluded by an accepted target decision, or deferred with technical/product rationale and bounded regression. Preserve ADR 014 and keep RT safety/editable Amiga work separately sequenced. |

Verification of the evidence baseline: fixture regeneration
verification (16 files), Python diagnostic suite (299 tests), `swift test`
(274 tests), canonical repo-root Debug Xcode test action (1,591 passing test
cases), file hygiene, tracked-private-leak scan and diff whitespace checks.
There are no production, test, fixture, diagnostic-schema or wrapper changes.
