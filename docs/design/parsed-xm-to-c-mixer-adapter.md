# Parsed XM to C Mixer Adapter Plan

## Purpose

This note documents the bridge from the parsed playback model to the synthetic
scheduling layer that already drives the C-backed offline mixer:

```text
PlaybackSong / PlaybackSongBuilder
-> Swift adapter
-> SyntheticPattern / SyntheticTrackerEvent
-> SyntheticPatternScheduler / SyntheticTrackerScheduler
-> CSoftwareMixer
-> MixerCore C renderer
```

This began as a planning document. The minimal bounded adapter now exists, but
it still does not connect real parsed XM playback to the C mixer, change runtime
playback, implement broad XM effect parity, or provide a full public
module-rendering CLI.

## Implementation Status

**Routing supersession note:** the first-pass sample-selection fallback bullets,
tables, diagnostic categories and test-plan assertions below are historical.
Their invalid/empty mapped-target fallback descriptions are superseded by exact
identity resolution: a present map never redirects an unavailable destination.
Declared empty-header source/cut/reset semantics follow [current effect support](../xm-effect-support.md#instrument-only-cells).
Surviving nil-map fallback in ordinary explicit-note paths and some tone targets
is legacy implementation behavior, not an approved compatibility exception.
[Accepted Policy B](../decisions/012-from-scratch-instrument-sample-composition-model.md#accepted-superseding-routing-clarification-policy-b)
controls current architecture; surviving fallback is an implementation gap, and
[current absent-map status](../xm-effect-support.md#absent-keymap-compatibility-gap)
does not establish FT2 parity. Historical descriptions below are retained, not
restated as current policy; no source-selection behavior changes with this note.

G25 supersedes historical base/x/y-cycle and deferred-arpeggio-memory wording
below. Linear `0xy` uses base pitch at tick zero, then
`[base,x,y][(effectiveSpeed - tick) % 3]`; `000` is inert without memory.
In-range ordering is closed. G26 reuses that selector for Amiga `0xy`, resolving
selected notes through the existing quantized note/finetune lookup and sample
relative-note metadata. Transposed range/extreme conversion remains G30.

G12 supersedes this note's historical row-level Hxy descriptions. Nonzero Hxy
now executes on ticks `1..<effectiveSpeed`, mutating one canonical global value
in channel order and publishing each turn's explicit gain target. Plain targets
can remain held after the row; volume envelopes/release refresh each tick.
Runtime, whole offline and windows share this plan. G13 also supersedes the
historical H00 no-op descriptions below: seeded H00 resolves independent
channel-local whole-byte memory through G12. Cold H00 remains a true no-op;
FT2's zero-memory target-refresh artifact is intentionally not emulated.
See [volume ownership](xm-volume-ownership.md#hxy-channel-turn-gain-publication-g12)
and [effect support](../xm-effect-support.md) for the current bounded contract.

PR 2.7.10 added `PlaybackSongSyntheticAdapter`, a Swift-side offline adapter
that converts an explicit bounded order selection from `PlaybackSong` into a
`SyntheticTrackerTimingConfig`, `SyntheticPattern`, and diagnostics. It uses
the song's initial speed/BPM plus minimal `Fxx` timing changes inside the
bounded row selection, emits basic note/instrument/sample triggers at tick 0,
copies sample PCM into `MixerSampleBuffer`, maps sample volume to event gain,
maps disabled/forward/ping-pong sample loops into the existing synthetic loop
metadata, and now carries a minimal deterministic note/sample-derived playback
step into the C-backed scheduled voice path.

The follow-up bounded offline render helper now adapts tiny `PlaybackSong`
segments, schedules the adapted synthetic pattern through `CSoftwareMixer`, and
returns the in-memory `MixerRenderBlock` with source-to-synthetic diagnostics.
Those diagnostics record the requested order range, sample rate, initial
speed/BPM, synthetic rows/events, skipped or empty rows, ignored cells, deferred
effect and volume-column fields, applied volume-column state changes,
source order/pattern/row/channel coordinates, synthetic row/tick coordinates,
selected instrument/sample identifiers, and mapped loop mode. They also record
row start frames, effective speed/BPM per adapted row, and any `Fxx` timing
cells encountered. Oversized frame requests are clamped to a conservative
maximum before rendering.
The bounded adapter diagnostics now include an event-coverage summary for
missing-note investigations. It counts total visited cells, empty cells, normal
note cells, note-off cells, invalid notes, instrument-only cells, note cells
with and without an instrument, scheduled note events, skipped note events,
note-off cells that had no active adapted voice, and ignored/deferred cells. It
also classifies skip reasons such as missing instrument, unknown instrument,
empty sample PCM, no playable sample, sample offset out of range, deferred
effect interaction, and C mixer scheduled voice capacity rejection.
Bounded offline note triggers now use parsed XM instrument note-sample maps
when the selected instrument has a usable multi-sample mapping. Diagnostics
record whether a map is present, the mapped sample index, whether that mapped
sample is playable, the selected sample index, and the selection method:
`sample_map`, `first_playable_fallback`, `fallback_after_invalid_map`, or
`skipped_no_valid_sample`.
Pitch diagnostics include the source note, selected sample base sample rate,
output sample rate, sample relative note, raw/effective finetune, effective
note value/index, song linear-frequency flag, frequency-table status, XM linear
period/frequency intermediates when used, calculated playback step, whether the
linear-frequency path was applied, whether Amiga behavior was deferred, and
whether mapping used the neutral default step.

The adapter and helper are still intentionally not full pitch parity.
Linear-frequency songs now use the explicit XM linear-period calculation:
`period = 7680 - zeroBasedNote * 64 - finetune / 2`, with C-4 at period 4608.
That period is converted into a deterministic frequency from the sample base
rate, then into the C mixer's source-sample step by dividing by the output
sample rate. Effective note values are clamped to the valid XM note range and
finetune is clamped to the signed XM byte range before this calculation. Amiga
table behavior is not implemented; non-linear songs are reported as a deferred
Amiga-table path and use a neutral step fallback. The bounded adapter handles a
small set of regular effect-column cases. Minimal `Fxx` timing support treats
`F01...F1F` as speed changes, `F20...FFF` as represented by byte parameters
`0x20...0xFF` as BPM changes, and `F00` as an ignored no-op. Nonzero changes
govern their command row from tick zero, including all row events. The last nonzero speed and BPM writers win independently in channel
order; F00 cannot supersede either. See the
[safe F00 policy](../xm-effect-support.md#intentional-f00-safe-zero-speed-policy).
`Cxx` set volume and `8xx` set
panning update the bounded adapter channel state and can update the currently
tracked active C voice on empty-note rows. `Axy` volume slide is a deterministic
row-level approximation for nonzero parameters; `A00` effect memory is not
implemented. `Hxy` global volume slide is also a minimal row-level bounded
offline approximation: the adapter keeps a clamped XM global volume value
`0...64`, defaults it to `64`, applies `Hxy` up/down changes once at the source
row start, multiplies active and later event gains by `globalVolume / 64`, and
uses generic C mixer gain update events for active voices. `H00` is a diagnosed
no-op without effect memory. When both nibbles are nonzero, the bounded adapter
diagnoses and uses the existing runtime-compatible up-nibble precedence policy.
`Gxx` set global volume uses the same clamped `0...64` global-volume state and
active voice gain update path as `Hxy`, without effect memory.
Minimal `3xx` tone portamento support applies only in bounded/offline adapter
renders. A `3xx` cell with a normal note does not retrigger the sample; instead
it sets a target linear-period/sample-step for the currently tracked active
voice on that channel. Subsequent ticks slide the active voice's sample step
toward that target by the `3xx` speed in XM linear-period units, clamping at the
target without overshoot. `3x0` uses the channel's remembered 3xx speed when
one exists. A `3xx` cell without a note continues toward the existing target;
if no target exists it is diagnosed as `no_target`. If no active adapted voice
exists it is diagnosed as `no_active_voice` and no playback is invented. This
first pass uses the existing linear-frequency calculation and the active
sample's relative note, finetune, base sample rate, and output sample rate; the
Amiga-table path remains deferred. Windowed renders carry the current 3xx target
sample-step state and integrate prior step changes into continuation source
positions where practical.
Minimal `1xx` portamento up and `2xx` portamento down support also applies only
in bounded/offline adapter renders. When a nonzero `1xx` or `2xx` cell has a
tracked active adapted voice, later ticks in the current row schedule generic C
mixer sample-step updates on that voice. This first pass uses the same XM
linear-period representation as `3xx`: `1xx` subtracts the parameter from the
current linear period per tick, `2xx` adds it per tick, and the adapter converts
each clamped period back into the active sample step with the active sample's
relative note, finetune, base sample rate, and output sample rate. Zero
parameters are diagnosed as effect-memory-deferred no-ops. No-active-voice and
non-linear/Amiga-table cases are diagnosed and do not invent playback. This is
a conservative deterministic approximation, not a claim of FT2/OpenMPT
tick-exact scaling parity. Windowed renders fold prior `1xx`/`2xx` step updates
into carried continuation voices and schedule in-window updates where practical.
Minimal nonzero `9xx` sample offset
support applies only to a note/sample trigger in the same cell and starts that
adapted voice at `xx * 256` source sample frames. `900` is diagnosed as an
ignored/deferred no-op; effect memory is not implemented. Offsets at or beyond
the selected sample length are diagnosed as out-of-range and the voice is
skipped, producing deterministic silence for that trigger. Minimal `E9x`
retrigger support applies only in bounded/offline adapter renders. The adapter
decodes extended effect `E` subcommand `9`, computes retrigger ticks `x`, `2x`,
`3x`, and so on while the tick remains inside the current row speed, and
schedules fresh same-channel starts at the row's effective speed/BPM absolute
frames. Generated retrigger events reuse the tracked active event's selected
sample, source offset, pitch step, loop metadata, volume-envelope and panning
envelope mapping, and the channel's current volume/pan state. The first-pass
envelope policy is to restart the mapped envelope for each generated event.
The previously tracked same-channel voice is hard-cut at each retrigger frame
for deterministic replacement. `E90` is diagnosed as an ignored/deferred no-op;
effect memory and retrigger volume-change variants are not implemented. `E9x`
with no active adapted voice is diagnosed as `no_active_voice`; `x >= speed` is
diagnosed as out-of-row/no-op. Other XM effect-column commands remain deferred.
Diagnostics identify remaining deferred pitch-modulation commands (`5xy`,
`7xy`, and deferred volume-column pitch commands) with source coordinates and
friendly labels so local comparison reports can choose a narrow follow-up.
Applied `0xy` arpeggio, applied `1xx`/`2xx` portamento slides, applied `3xx`
tone portamento, and applied `4xy`/`6xy` vibrato-family effects are reported
separately with sample-step details where applicable.
The bounded adapter applies only these
conservative XM volume-column commands to bounded offline adapted event gain/pan:
set-volume (`0x10...0x50`), volume slide down/up (`0x60...0x7F`), fine volume
slide down/up (`0x80...0x9F`), set-panning (`0xC0...0xCF`), and panning slide
left/right (`0xD0...0xEF`). Slides are row-level approximations: the adapter
updates Swift-owned per-channel volume or panning state once while planning the
source row, events emitted for that row use the post-command state, and
empty-note rows can schedule a generic frame-stamped gain/pan update for the
currently tracked active C voice. The C-backed offline mixer now smooths those
generic gain/pan update events with a fixed 32-frame deterministic micro-ramp.
This is a small dezipper for already-supported state updates, not tick-level
XM volume/panning automation. Volume-column vibrato,
tone-portamento, undefined ranges, and zero-amount effect memory remain
deferred or no-op as diagnosed; the bounded diagnostics count volume-column
vibrato speed, vibrato, and tone-portamento separately for local prioritization.
Parsed
`PlaybackInstrument.volumeEnvelope` points are mapped to the existing
frame-based `MixerEnvelope` representation for bounded offline adapted renders
when a playable sample voice is emitted. The bounded offline path now includes
a conservative first pass for volume-envelope sustain frames, envelope loop
frames, note value `97` key-off release, and instrument fadeout after key-off.
These semantics are deterministic and diagnosed, but they are still
approximations rather than full FT2/OpenMPT envelope parity.
Default runtime playback now uses the CoreAudio-hosted C mixer through the
existing playback path. `VTX_AUDIO_BACKEND=c_mixer` and
`VTX_AUDIO_BACKEND=c_mixer_coreaudio` select the same CoreAudio host, while
`VTX_AUDIO_BACKEND=av_audio` is a retired value that falls back to that host.

The bounded offline C mixer uses fixed deterministic voice storage. Scheduled
and active voices currently share one preallocated C pool with capacity 256;
there is no separate active-voice stealing policy, and render calls do not
allocate additional voice storage. Event-coverage diagnostics distinguish the
configured scheduled capacity, active capacity, accepted scheduled voices,
scheduled-capacity rejects, active-capacity rejects, invalid scheduled voice
rejects, and rejected event coordinates. Scheduled events also report the
current sample-selection method, fallback usage, missing/deferred keymap state,
and capacity rejections so later PRs can target remaining audible gaps with
evidence.
For long/full-song candidate exports, `scheduled_voice_capacity` rejects are
diagnosed separately from active voice pressure because they can indicate that
the helper attempted to schedule too much of the future song into the fixed C
scheduled-event pool at once. That is the chunked/windowed offline scheduling
problem, not a reason to keep increasing C capacity or change audio behavior.
The developer-only bounded XM render helper now has an explicit
`--window-rows` mode for long local candidate WAV exports. That mode keeps the
C mixer inside the offline helper path, plans the bounded range through the existing Swift
adapter, schedules one row window into a fresh C mixer at a time, reschedules
practical continuation voices at later window starts, renders that window,
appends deterministic PCM, and aggregates scheduled-capacity and carryover
diagnostics across windows.

The same developer helper also has an opt-in `--until-song-end` duration mode.
It computes the end frame of the selected bounded order range with the existing
adapter timing planner, including the minimal supported `Fxx` timing changes,
and may add `--tail-seconds N` after that calculated end. This is a local
candidate-render convenience only: it does not implement full FT2/OpenMPT song
duration parity, song repeat/loop behavior, `Bxx`/`Dxx` traversal, or `EEx`
pattern-delay traversal. Fixed `--seconds` and `--max-frames` remain hard
debug caps. Runtime playback remains separate from this bounded offline helper.

Windowed rendering is not full runtime playback or full XM traversal parity.
The carryover pass is deliberately small: it computes continuation state from
the bounded Swift adapter plan and reschedules voices that are still expected
to be audible at a window boundary.
The continuation state includes source sample position, forward or ping-pong
loop direction, volume-envelope position, key-on/key-off release state, fadeout
value, gain, and pan. If a newer adapted note event on the same channel reaches
the boundary, the older voice is not carried into the next window.
Frame-stamped volume/panning updates that occurred before a boundary are folded
into continuation gain/pan, active gain/pan micro-ramp state is carried when a
boundary lands inside the fixed 32-frame ramp, prior `1xx`/`2xx`/`3xx`
sample-step updates are folded into continuation pitch state and source
position, and updates inside the new window are scheduled on the fresh C mixer
at local window frames.

This is still an approximation rather than a general mixer-state serialization
framework. Unsupported/deferred effects, deferred volume-column semantics,
pattern traversal effects, and full FT2/OpenMPT voice rules remain outside the
adapter scope. Minimal `E9x` retrigger, `ECx` note cut, and `EDx` note delay
are the only extended-effect voice timing exceptions currently applied by this
bounded offline adapter. Rows and note events contained wholly within a window
retain the existing bounded adapter behavior.

Bounded adapter diagnostics now also identify pattern traversal and timing
hazards without changing render behavior. The diagnostics count `Bxx` position
jump, `Dxx` pattern break, `EEx` pattern delay, `Fxx` speed/BPM timing changes
for context, and other observed `E` subcommands. Each reported command includes
source order/pattern/row/channel coordinates, raw effect type/parameter, a
friendly decoded label, and a status such as applied, ignored/no-op,
deferred/unsupported, or unknown. `Bxx`, `Dxx`, and `EEx` remain
diagnostic/deferred only in this PR; bounded renders still flatten the requested
order range and do not perform effect-driven traversal, pattern breaks, or
pattern delays.

The C-backed offline mixer now renders fractional source-sample positions with
simple deterministic linear interpolation. Integer source positions still read
the exact source sample, no-loop samples clamp safely at the final frame before
stopping, forward loops interpolate across the exclusive loop-end wrap, and
ping-pong loops interpolate safely through turnarounds. This is a bounded
offline resampling foundation only; it is not full OpenMPT/MikMod resampler
parity and does not add runtime playback settings.

The developer-only bounded XM render helper now also has an export-time
headroom policy for local candidate WAVs. `--gain` and `--headroom-db` are
applied after the C-backed Float32 render block is produced and before PCM16
WAV conversion. Diagnostics report pre-export peak/RMS/overrange counts,
post-gain peak/RMS, and PCM16 clipping/clamping counts. This is a
developer-helper export concern only; it does not change adapter scheduling, C
mixer DSP semantics, runtime playback, parser ownership, or the default output
gain when no option is passed.

## Current Parsed Playback Model

`PlaybackSongBuilder` is the current app-side bridge from
`ParsedModuleMetadata` into playback-ready Swift structures. It accepts XM
metadata only, requires decoded XM patterns, filters the order table to entries
that reference decoded patterns, loads XM sample PCM from the module path when
available, and copies the XM header's default tempo/BPM into
`PlaybackSong.initialTiming`.

The parsed playback model owns XM-shaped song structure and runtime playback
decisions:

| Type | Current responsibility |
| --- | --- |
| `PlaybackSong` | Playback-facing XM song model: title, order list, pattern lookup, instrument lookup, restart/end behavior, initial timing, and linear-frequency-table flag. It can resolve start positions, rows, samples, instruments, and simple next-row/order stepping. |
| `PlaybackOrderEntry` | One playable order entry after builder filtering. It maps an order index to a decoded pattern index. |
| `PlaybackPattern` | One decoded pattern with a stable pattern index and ordered rows. |
| `PlaybackRow` | One row index plus per-channel `PlaybackCell` values. |
| `PlaybackCell` | Raw XM cell fields: note, instrument, volume column, effect type, and effect parameter. Empty note is `0`; note-off is `97`; normal note triggers are `1...96`. |
| `PlaybackInstrument` | App-side instrument container with samples, a parsed XM 96-note sample map when present, and a parsed volume envelope. The bounded offline adapter uses the map for valid multi-sample triggers and falls back safely otherwise. |
| `PlaybackSample` | Decoded mono Float32 PCM plus sample volume, relative note, finetune, base sample rate, sample length, and loop metadata in sample frames. It exposes `isPlayable` and a clamped `loopRegion`. |
| `PlaybackVolumeEnvelope` | Parsed XM volume envelope points, flags, sustain/loop indices, and fadeout. The C-backed bounded offline adapter consumes enabled volume-envelope point shapes plus first-pass sustain, loop, key-off, and fadeout metadata for bounded offline renders. |
| `PlaybackTiming` | XM-style timing values. Tick duration is `2.5 / bpm`; row duration is tick duration times clamped speed. |
| `PlaybackEffect` types | Runtime playback effect decoding and channel/global state. These are not part of the first adapter scope. |
| `PlaybackEngine` | Current live playback orchestrator. It advances rows/ticks on a timer, applies first-pass effects and volume-column behavior, triggers `PlaybackAudioOutput`, and writes playback traces. Runtime output now goes through the CoreAudio-hosted C mixer. |

Layer ownership today:

- `ModuleCore` and the existing Swift loader parse module metadata/patterns
  under ADR 001's hybrid parser policy.
- `PlaybackSongBuilder` shapes decoded XM metadata into a playback-facing Swift
  model.
- `PlaybackEngine` owns current live order/row/tick traversal, effect state, and
  AVAudio triggering.
- The C mixer owns only offline hot-path sample rendering for explicitly
  scheduled synthetic voices.

## Current Synthetic Timing and Mixer Model

The synthetic layer is deliberately smaller than the parsed playback model. It
does not know about XM orders, instruments, effects, volume columns, note
periods, or parser structures.

| Type | Current responsibility |
| --- | --- |
| `SyntheticTrackerTimingConfig` | Constant speed/BPM/sample-rate configuration for offline row/tick scheduling. Values are sanitized like `PlaybackTiming`; invalid sample rates fall back to the mixer default. |
| `SyntheticTrackerTiming` | Deterministic row/tick-to-absolute-frame conversion using `PlaybackTiming`'s XM-style tick formula and floor rounding. |
| `SyntheticTrackerEvent` | One flat synthetic event: row, tick, mono sample buffer, gain, pan, playback step, loop metadata, and optional synthetic volume/pan envelopes. |
| `SyntheticTrackerScheduler` | Stateless Swift helper that converts synthetic events to absolute frames and calls `CSoftwareMixer.addScheduledVoice`. |
| `SyntheticPattern` | Tiny flat pattern container with a row count and synthetic events. It filters events outside the row range. It is intentionally not an XM pattern model. |
| `SyntheticPatternScheduler` | Swift helper that schedules a `SyntheticPattern` through `SyntheticTrackerScheduler`. |
| `MixerSampleBuffer` | Sanitized mono Float32 sample buffer used by Swift and C-backed mixer tests. |
| `MixerSampleLoop` | Synthetic loop mode and exclusive start/end frames. Invalid loops sanitize to no loop. |
| `MixerEnvelope` | Synthetic frame-based envelope copied into C voice storage. Parsed XM volume envelope points are mapped into this shape for bounded offline adapted renders only. |
| `CSoftwareMixer` | Thin Swift wrapper around MixerCore. It copies sample PCM and envelopes into C-owned voice storage, schedules voices at absolute frames, renders deterministic interleaved Float32 offline blocks, and supports reset/clear operations. It is not connected to live playback. |
| `MixerCore` C API | Fixed-size C mixer state and voice storage for deterministic offline one-shot, forward-loop, ping-pong-loop, simple linear interpolation, envelope, pan, and absolute-frame scheduled rendering. |
| `MixerWAVExporter` | Offline PCM16 WAV export boundary. Developer helper gain/headroom policy and clipping diagnostics live here, after Float32 rendering and before PCM16 conversion. |

Layer ownership in the synthetic path:

- Swift owns row/tick scheduling and any future parsed-song traversal.
- `CSoftwareMixer` owns Swift-to-C copying and narrow render calls.
- MixerCore owns only low-level deterministic sample/voice rendering.
- WAV export gain/headroom belongs to the developer helper/export boundary, not
  to MixerCore or adapter command semantics.

## Adapter Boundary

`PlaybackSongSyntheticAdapter` converts from the existing `PlaybackSong` model
into the existing synthetic scheduling model without claiming full XM
compatibility.

The adapter produces an offline render plan rather than rendering directly:

```text
PlaybackSongSyntheticAdapter
  input: PlaybackSong, bounded order range, output sample rate
  output: SyntheticTrackerTimingConfig, SyntheticPattern, diagnostics
```

The synthetic pattern should flatten the requested order range into one
bounded row timeline. For each included playback row, the adapter can map:

```text
flattenedSyntheticRow = rowsBeforeCurrentOrder + PlaybackRow.index
```

Diagnostics should preserve enough source mapping for tests and debugging, for
example:

```text
synthetic row -> PlaybackPosition(orderIndex, patternIndex, rowIndex)
```

Boundary rules:

- The adapter remains Swift orchestration.
- Parser logic stays out of the adapter and out of C.
- Pattern/order traversal stays in Swift and does not move into MixerCore.
- MixerCore receives only copied PCM, gain, pan, playback step, loop metadata,
  optional synthetic envelopes, and absolute scheduled start frames.
- Runtime playback remains on the existing `PlaybackEngine` boundary.
- The adapter remains a bounded offline planning/render input path even though
  runtime playback now uses the CoreAudio-hosted C mixer.

## Minimal Adapter Scope

The current adapter implementation is intentionally small:

- Use `PlaybackSong.initialTiming` as the first bounded timing state.
- Apply nonzero `Fxx` speed/BPM changes from command-row tick zero; preserve
  inherited timing and valid nonzero writers when F00 is present.
- Accept one order or an explicit bounded order range.
- Flatten decoded `PlaybackPattern` rows into a single `SyntheticPattern`.
- Schedule only basic note + instrument cells.
- Treat notes `1...96` as triggers with a minimal deterministic playback step,
  `0` as empty, `97` as a channel-local key-off for the most recently adapted
  active voice on that channel when one is tracked, and other values as ignored.
- Select a sample from `PlaybackInstrument.noteSampleMap` for normal notes
  `1...96` when a valid multi-sample map is present; otherwise use the existing
  first-playable-sample fallback.
- Copy `PlaybackSample.pcm` into `MixerSampleBuffer`.
- Use `PlaybackSample.volume` as base event gain, multiplying it by the current
  Swift-side adapter channel volume. Supported set-volume and volume slide
  commands update that channel volume at row-planning time and clamp it to
  `0...64`. Empty-note state commands also schedule a future gain update for
  the currently tracked active voice when one exists.
- Map `PlaybackSample.loopRegion` to `.none`, `.forward`, or `.pingPong`.
- Use a neutral pan default, or update Swift-side adapter channel panning from
  supported set-panning and panning slide commands at row-planning time. The
  resulting pan is clamped to the existing `-1.0...1.0` C mixer convention.
  Empty-note panning state commands also schedule a future pan update for the
  currently tracked active voice when one exists.
- Schedule triggers at tick `0` of each source row.
- Render only tiny bounded offline segments in tests.
- Use synthetic or redistribution-safe parsed fixtures, or tiny hand-built
  `PlaybackSong` fixtures.

Sample selection fallback policy:

- Single-sample instruments preserve the previous first-playable behavior.
- Missing sample maps fall back to the first playable sample and are diagnosed
  as `first_playable_fallback`.
- Valid mapped playable samples are diagnosed as `sample_map`.
- Mapped sample indices that are out of bounds or refer to non-playable/empty
  samples fall back to the first playable sample when one exists and are
  diagnosed as `fallback_after_invalid_map`.
- If no valid sample exists after map lookup and fallback, the trigger is
  skipped safely and diagnosed as `skipped_no_valid_sample`.
- Selected mapped samples keep their own PCM, volume, relative note, finetune,
  base sample rate, loop metadata, and volume envelope behavior.

Important limitation: the adapter now makes note values affect source stepping
for linear-frequency songs, but it still should not claim full FT2/OpenMPT
parity. The current C-backed scheduled voice path advances by a deterministic
fractional source-sample step per output frame and uses simple deterministic
linear interpolation for fractional source positions. This improves bounded
offline render quality for non-integer steps, but it is still not a full
reference-matching resampler architecture.

The current adapter does not:

- change runtime backend defaults or reintroduce retired AVAudio backends
- implement full XM effect parity beyond the explicitly documented minimal
  adapter commands, including bounded/offline/runtime-plan gain commands such
  as `Cxx`, row-level `Axy`, row-level `Gxx`, and row-level `Hxy`
- implement `5xy` tone portamento plus volume slide or volume-column tone
  portamento
- implement full XM volume-column parity
- implement tick-level volume-column slide ramps
- implement full tempo/BPM or tick-level timing effect parity
- implement full traversal semantics beyond the documented focused `Bxx`,
  `Dxx`, and `E6x` planning; `EEx` pattern delay remains deferred
- implement `9xx` effect memory for `900`
- implement `E90` retrigger effect memory or retrigger volume-change variants
- implement Amiga-table period/frequency behavior or broad pitch-changing effects
- implement full OpenMPT/MikMod resampler parity or configurable interpolation modes
- provide full runtime/reference-renderer parity or a public module-rendering
  CLI; `vtx_render_bounded_xm --window-rows` remains a developer/offline long
  candidate helper
- use private/local XM modules in automated tests

## Data Mapping

| Playback model field | Synthetic/mixer target | First adapter behavior | Deferred behavior |
| --- | --- | --- | --- |
| `PlaybackSong.initialTiming.speed` | Swift timing plan and initial `SyntheticTrackerTimingConfig.speed` | Use as the initial bounded speed; `F01...F1F` updates speed for following rows. | Full tick-level speed semantics later. |
| `PlaybackSong.initialTiming.bpm` | Swift timing plan and initial `SyntheticTrackerTimingConfig.bpm` | Use as the initial bounded BPM; `F20...FFF` as byte parameters `0x20...0xFF` updates BPM for following rows. | Full tempo/BPM effect parity later. |
| `PlaybackSong.usesLinearFrequencyTable` | Adapter diagnostics and pitch-step status | Preserve in diagnostics. Linear songs use explicit XM linear-period to frequency to sample-step conversion. Non-linear songs report Amiga-table behavior as deferred and use a neutral step fallback. | Full Amiga period/frequency behavior later. |
| `PlaybackSong.orders` | Bounded flattened synthetic row timeline | Traverse one order or explicit bounded order range in Swift. | Full song traversal, restart behavior, `Bxx`, and `Dxx` later. |
| `PlaybackOrderEntry.patternIndex` | Pattern selection | Resolve each included order to `PlaybackPattern`. Skip or fail safely on missing patterns. | Effect-driven position changes later. |
| `PlaybackPattern.rows` | `SyntheticPattern.rowCount` and flattened events | Sum included pattern row counts into one flat synthetic pattern. | Pattern delay and richer order timeline later. |
| `PlaybackRow.index` | `SyntheticTrackerEvent.row` | Map to flattened row offset plus row index. | Pattern delay and row-repeat semantics later. |
| `PlaybackCell.note` | Trigger/release decision and playback step | Trigger only for `1...96`, deriving a linear-frequency sample step from note/sample metadata when the song uses the linear frequency table. Note value `97` schedules a key-off/release frame for the active adapted voice on that channel when one is tracked. Empty and invalid notes are ignored safely. `EDx` can delay a normal same-cell note trigger within the current row. `E9x` can generate additional starts for the active channel voice inside the row. | Amiga pitch behavior, effect memory, and broader effect-triggered release behavior later. |
| `PlaybackCell.instrument` | Sample lookup and event coverage diagnostics | Resolve the selected instrument, then choose a mapped sample from the parsed XM 96-note sample map for normal notes `1...96` when a valid multi-sample mapping exists. Fall back safely to the first playable sample when no useful mapping exists, or skip when no valid sample can be selected. Diagnostics distinguish missing zero instruments, unknown instruments, empty sample PCM, invalid/non-playable map targets, selected sample index/length/loop mode, sample-map selection, fallback-after-invalid-map, first-playable fallback, and skipped-no-valid-sample cases. | Previous-instrument semantics and richer FT2/OpenMPT edge cases later. |
| `PlaybackCell.volumeColumn` | Event gain/pan and diagnostics | Apply set-volume (`0x10...0x50`), volume slide down/up (`0x60...0x7F`), fine volume slide down/up (`0x80...0x9F`), set-panning (`0xC0...0xCF`), and panning slide left/right (`0xD0...0xEF`) as row-level Swift adapter state updates. Events emitted on that row use the post-command state. Empty-note updates that change an active carried voice are smoothed by the C mixer's fixed 32-frame gain/pan micro-ramp. Diagnostics report raw value, decoded command, applied/deferred state, slide amount/direction, effective volume/pan before/after when applicable, source order/pattern/row/channel, and synthetic row/tick. | Tick-level ramps, effect memory, vibrato, tone portamento, undefined ranges, and full volume-column parity later. |
| `PlaybackCell.effectType` / `PlaybackCell.effectParam` | Swift timing plan, event source offset, and bounded channel/global state updates | Apply nonzero `Fxx` speed/BPM changes from command-row tick zero; diagnose raw `F00` as an unapplied timing no-op without superseding nonzero writers. Apply nonzero `9xx` only when a same-cell note/sample trigger emits a bounded offline event, using `xx * 256` source sample frames as the initial source position. Diagnose `900` as ignored/deferred/no-op. Apply `Cxx` set volume and `8xx` set panning as channel state updates, and schedule a ramped gain/pan update for the active voice on empty-note rows when one is tracked and the value changes. Apply nonzero `Axy` as a row-level volume slide approximation. Apply minimal `0xy` arpeggio as deterministic base/x/y tick-cycle sample-step updates for the active voice without retriggering notes; `000` remains a no-op and arpeggio memory is deferred. Apply minimal `1xx` portamento up and `2xx` portamento down by sliding the tracked active voice's linear-period/sample-step on later row ticks; zero-parameter effect memory, no-active-voice, clamped, and Amiga-table cases are diagnosed. Apply minimal `3xx` tone portamento by retaining the active voice, setting a linear-frequency target from normal-note `3xx` cells, and scheduling generic C mixer sample-step updates on later ticks; no-active/no-target/no-speed and Amiga-table cases are diagnosed. Apply minimal row-level `Gxx` set global volume and `Hxy` global volume slides with clamped `0...64` global volume, `H00` no-op diagnostics, and diagnosed up-nibble precedence for both-nibble slide parameters. Apply minimal `E9x` retrigger, `ECx` note cut, and `EDx` note delay using the row's effective speed/BPM. Diagnose `E90`, out-of-range offsets, out-of-row retrigger/cut/delay ticks, and no-active/no-note cases deterministically. Keep other effect-column commands deferred. | Targeted effect integration PRs later, including `5xy`, volume-column tone portamento, `9xx`/`Axy`/`E90` memory, retrigger volume-change variants, tick-level slide refinements, tick-accurate global-volume automation, and broader effect parity if needed. |
| `Bxx` / `Dxx` / `EEx` effect commands | Traversal hazard diagnostics | Count and report coordinates/status only. These commands are classified as deferred/unsupported and summarized as traversal hazards when present in the bounded range. | Minimal bounded traversal implementation for position jump, pattern break, and pattern delay later. |
| `PlaybackInstrument.samples` / `noteSampleMap` | Sample selection source | Use `noteSampleMap[note - 1]` for normal XM notes when the instrument has a usable multi-sample map and the mapped sample is playable; otherwise apply the documented first-playable fallback/skip policy. | Previous-instrument behavior and richer instrument edge cases later. |
| `PlaybackInstrument.volumeEnvelope` | `MixerEnvelope` and voice key-off/fadeout metadata on `SyntheticTrackerEvent` | Convert enabled, valid volume envelope points to frame-based mixer points using the timing active for the event row and the render sample rate. If valid parsed sustain/loop flags and point indices are present, pass mapped sustain and loop frames to the C mixer. If note value `97` later appears on the same adapted channel, pass an absolute release frame and a simple fadeout decrement. Diagnostics record absent, disabled, invalid/empty, mapped, applied, deferred, and approximated states. | Full FT2/OpenMPT envelope parity, panning envelopes, and dynamic envelope retiming after later tempo changes. |
| `PlaybackSample.pcm` | `MixerSampleBuffer` / C-owned voice sample storage | Copy mono Float32 PCM through `MixerSampleBuffer` and `CSoftwareMixer`. | Ownership optimization and reuse/caching later. |
| `PlaybackSample.volume` | `SyntheticTrackerEvent.gain` | Use as base gain and multiply by the current adapter channel volume and global volume after supported row-level state commands. Parsed volume envelopes and post-key-off fadeout remain separate mixer multipliers at render time. | Tick-accurate global-volume automation and full effect integration later. |
| `PlaybackSample.panning` | `SyntheticTrackerEvent.pan` | Each actual sample trigger initializes pan from the resolved keymap sample. Map byte `0` to `-1`, `128` exactly to `0`, and `255` to `+1` with monotonic piecewise interpolation; then apply supported same-row volume-column panning before `8xx`. | Panning envelopes and broader FT2/OpenMPT interaction parity later. |
| Active adapted voice gain/pan | C mixer voice state update event | The adapter tracks the latest adapted event per channel. Empty-note volume/panning state commands, supported `Cxx`/`8xx`/`Axy` effect-column state commands, and applied `Gxx`/`Hxy` global-volume changes can schedule generic absolute-frame gain/pan updates for active C voices. The C mixer interpolates changed gain/pan values over a fixed 32-frame ramp, starting a later update from the current interpolated value when a ramp is interrupted. Minimal `ECx` note cut uses a separate immediate gain-zero set at the cut frame, so it remains a deterministic hard cut rather than a note-off/key-off envelope release or gain/pan dezipper. Windowed renders fold prior completed updates into carried continuation voices, carry active ramp state at boundaries, and schedule in-window updates at local frames. Global volume state is planned in Swift across the bounded range, so later window events and carried active gains use the same planned multiplier. | Tick-level automation, overlapping old-voice policy beyond the latest tracked channel voice, and full tracker voice semantics later. |
| Active adapted voice sample step | C mixer voice sample-step update event | Minimal `0xy` arpeggio, minimal `1xx`/`2xx` portamento slides, minimal `3xx` tone portamento, and minimal `4xy`/`6xy` vibrato-family effects schedule generic absolute-frame sample-step updates for the active C voice. The C mixer has no XM effect knowledge; it only applies the adapter-computed source-sample step at the requested frame. Windowed renders fold prior completed step updates into the carried continuation step and integrate the previous step segments to compute continuation source position. | Full pitch-modulation parity, Amiga-table period behavior, glissando, tremolo, and tick-exact FT2/OpenMPT semantics later. |
| `PlaybackSample.relativeNote` / `finetune` / `baseSampleRate` | Synthetic event playback step and diagnostics | Use base sample rate, relative note, and clamped finetune in the XM linear-period calculation for linear-frequency songs. Diagnostics include output sample rate, effective note/finetune, linear period/frequency, and neutral fallback status. | Amiga table behavior and pitch-changing effects later. |
| `PlaybackSample.loopRegion` | `MixerSampleLoop` | Map disabled to `.none`, loop type `1` to `.forward`, and loop type `2` to `.pingPong`. Let C-side sanitization reject unsafe loops. A valid nonzero `9xx` starts the C voice at the requested source sample frame before normal stepping/loop behavior continues. | FT2 loop quirks and richer sample-offset memory/interactions later. |
| `PlaybackVolumeEnvelope.points` / flags / fadeout | `MixerEnvelope` and voice release/fadeout state | Convert enabled, valid volume envelope points to frame-based mixer points using the timing active for the event row. Sustain holds at the mapped sustain frame while keyed-on. Envelope loops repeat between mapped loop start/end frames while keyed-on. Note value `97` releases the tracked adapted voice and allows envelope advance/fadeout. Fadeout uses a linear per-frame decrement derived from the parsed fadeout value as a first-pass approximation. `E9x` generated starts copy the mapped envelope and restart it as fresh events; `ECx` does not trigger key-off/fadeout and hard-cuts gain to zero. | Full FT2/OpenMPT envelope parity, panning envelopes, effect memory, and dynamic envelope retiming after later tempo changes. |
| Developer export gain/headroom | `MixerWAVExporter` PCM16 conversion policy | Default gain is unchanged. Optional `--gain` or `--headroom-db` scales the rendered Float32 block immediately before PCM16 conversion and reports clipping diagnostics. | Click/discontinuity diagnostics and any actual audio-compatibility fixes remain separate PRs. |

## Risks And Mitigations

| Risk | Mitigation |
| --- | --- |
| Scope expands into full XM playback. | The bounded adapter supports initial timing plus minimal `Fxx`, minimal nonzero `9xx`, minimal `E9x`, bounded orders, note triggers, sample-map/keymap selection with fallback, gain, sample-header initial pan, row-level volume/panning state, and loops only. Everything else is documented as deferred. |
| Accidental runtime behavior change. | Keep adapter changes under offline/test harness paths unless a PR explicitly targets runtime playback. Do not touch `PlaybackEngine`, transport wiring, or AppKit controls in adapter-only PRs. |
| Parser architecture drift. | Adapter consumes `PlaybackSong` only. It must not parse files, change `ModuleCore`, or move Swift parser responsibilities. |
| Incorrect note-to-frequency behavior. | The adapter labels linear-frequency support explicitly and keeps Amiga behavior deferred. Tests cover monotonic linear steps, octave sanity, relative note, finetune, base/output sample rates, neutral fallback, split/reset determinism, and explicit Amiga-table deferral without claiming full FT2/OpenMPT parity. |
| Sample ownership and copying between Swift and C. | Continue using `MixerSampleBuffer` and `CSoftwareMixer` copied storage. Defer caching/ownership optimization. |
| Instrument/sample selection complexity. | Keep selection inside the bounded adapter and `PlaybackInstrument` model. Use parsed XM note-sample maps only when already carried by `PlaybackSong`; validate mapped indices and fall back or skip deterministically. Do not move parser ownership or implement broader instrument fallback semantics. |
| Full volume-column and effect semantics may be mistaken as supported. | Apply only set-volume, set-panning, volume slides, fine volume slides, panning slides, `Cxx`, `8xx`, nonzero row-level `Axy`, minimal `0xy`, minimal `1xx`/`2xx`, minimal `3xx`, minimal `4xy`/`6xy`, minimal row-level `Gxx`, and minimal row-level `Hxy` in the bounded adapter. Keep pitch effects as first-pass approximations, defer tremolo/`5xy`/volume-column tone portamento/other effect behavior in diagnostics except the explicitly documented `Fxx`, nonzero `9xx`, `0xy`, `1xx`, `2xx`, `3xx`, `E9x`, `ECx`, `EDx`, `Cxx`, `8xx`, `Axy`, `Gxx`, and `Hxy` cases, and document compatibility limits in test names. |
| Timing, sample-offset, retrigger, portamento, arpeggio, or global-volume support is mistaken for full effect parity. | Apply only minimal `Fxx` speed/BPM timing changes to following bounded rows, minimal nonzero `9xx` source starts on same-cell note triggers, minimal `0xy` arpeggio sample-step updates on the tracked active voice, minimal `1xx`/`2xx` linear-frequency portamento slides on the tracked active voice, minimal `3xx` linear-frequency tone portamento on the tracked active voice, minimal `E9x` same-channel retriggers from the tracked active voice, the documented volume/panning state commands, and row-level `Gxx`/`Hxy` global-volume changes. Diagnose `F00`, `000`, `900`, zero-parameter `1xx`/`2xx`, `E90`, `H00`, both-nibble `Hxy` policy, out-of-range offsets, no-active `0xy`/`1xx`/`2xx`, no-active/no-target/no-speed `3xx`, no-active retriggers, out-of-row retriggers/cuts/delays, and all other effect-column commands without adding broad effect state. |
| Gain/pan micro-ramping is mistaken for full automation. | Keep the ramp internal and fixed at 32 output frames. Apply it only to already-supported active-voice gain/pan update events in the offline C mixer path. Do not add UI/runtime settings, default-gain changes, tick-level slide semantics, or runtime playback integration. |
| Local/private module temptation. | Keep private/local XM modules manual-only and outside the repo. Automated tests use hand-built songs or redistribution-safe fixtures. |
| Synthetic tests are confused with real compatibility. | Test names and docs should say "adapter smoke" or "bounded offline render", not "XM parity". Reference comparison remains later. |
| C voice limit is too small for dense rows. | The offline C mixer now uses a 256-voice fixed pool for scheduled/active voices. Treat scheduled-event pool exhaustion separately from active voice pressure, especially in long renders that schedule too much future material up front. Keep any later increases or chunked/windowed scheduling focused and deterministic, with no heap allocation in the render hot path. |
| Local listening suggests missing notes before the C mixer. | Event-coverage diagnostics compare parsed normal note cells with scheduled C-backed events, report skipped coordinates and reasons, and expose scheduled/active capacity values plus rejected event coordinates without changing runtime playback. |

## Test Strategy For Adapter PRs

Adapter implementation PRs use focused tests around adapter output and
bounded offline rendering:

- Use tiny hand-built `PlaybackSong` fixtures when a full parser fixture is not
  needed.
- Use redistribution-safe parser fixtures only when parser integration itself is
  being validated.
- Do not use private/local XM modules in automated tests.
- Do not commit generated audio, WAV files, traces, screenshots, or comparison
  reports.
- Assert adapter timing uses `PlaybackSong.initialTiming.speed` and `.bpm`.
- Assert rows from a bounded order range map to expected synthetic rows.
- Assert silence before expected row-derived trigger frames.
- Assert non-silence begins at expected row-derived frames.
- Assert empty cells, missing instruments, non-playable samples, invalid notes,
  and key-off-without-active-voice cases are ignored or deferred safely.
- Assert sample volume maps to gain.
- Assert forward and ping-pong loop metadata reaches the already-tested C loop
  path.
- Assert parsed volume envelope points map to frame-based mixer envelope points
  using the timing active at the event row.
- Assert disabled, empty, and invalid parsed volume envelopes are ignored safely.
- Assert parsed volume envelope sustain points hold while keyed-on.
- Assert parsed volume envelope loops repeat while keyed-on.
- Assert note value `97` releases the tracked adapted channel voice and reports
  applied/deferred key-off diagnostics.
- Assert parsed instrument fadeout reduces output after key-off.
- Assert supported set-volume, set-panning, volume slide, fine volume slide, and
  panning slide volume-column fields affect bounded offline output and
  diagnostics.
- Assert empty-note volume-column set-volume and set-panning update channel
  state and the currently tracked active voice from the update frame forward.
- Assert `Cxx` set volume and `8xx` set panning update bounded channel state
  and active voice gain/pan from the update frame forward.
- Assert nonzero `Axy` is diagnosed and applied as a row-level volume slide
  approximation.
- Assert `Hxy` global volume slide down/up affects active and later voices,
  clamps safely, diagnoses `H00` as no-op, diagnoses both-nibble up precedence,
  appears in JSON/correlation diagnostics, and carries through windowed renders.
- Assert channel volume carries while each actual sample trigger resets pan from
  its resolved sample before same-row panning commands; windowed carryover
  preserves gain/pan updates across row-window boundaries.
- Assert supported active-voice gain/pan updates ramp over the fixed 32-frame
  offline C mixer micro-ramp, interrupted ramps restart from the current
  interpolated value, and `ECx` note cuts still use immediate hard-cut behavior.
- Assert unsupported volume-column commands and effect-column fields remain
  deferred/ignored in the adapter.
- Assert nonzero `Fxx` owns command-row tick/frame timing and later rows, while
  F00 preserves positive timing and nonzero writers under its accepted policy.
- Assert nonzero `9xx` starts same-cell note/sample triggers at `xx * 256`
  source sample frames, preserving pitch step, interpolation, loops,
  volume-column state, and parsed volume-envelope behavior.
- Assert `900` is diagnosed as ignored/deferred/no-op and that out-of-range
  `9xx` offsets skip the voice safely with deterministic silence.
- Assert `E9x` generates retrigger starts at ticks `x`, `2x`, `3x`, and so on
  while inside the row's effective speed, uses effective speed/BPM absolute
  frames, and hard-replaces the previous same-channel adapted voice
  deterministically.
- Assert `E9x` preserves selected sample, nonzero `9xx` source offset where
  already active, pitch step, gain, pan, loop metadata, and the documented
  fresh-event envelope restart policy.
- Assert `E90`, no-active-voice retriggers, and `x >= speed` retriggers are
  diagnosed without inventing samples or scheduling extra starts.
- Assert windowed renders apply in-window `E9x` retriggers for carried active
  voices where the bounded adapter can determine that state.
- Assert single-sample instruments preserve first-playable behavior.
- Assert multi-sample instruments with note-sample maps select different
  samples for different notes.
- Assert mapped sample volume, relative note, finetune, base sample rate, loop
  metadata, parsed envelope behavior, volume-column state, `Fxx` timing, and
  nonzero `9xx` offsets are applied using the selected mapped sample.
- Assert invalid mapped indices and mapped empty PCM are diagnosed and fall back
  or skip according to the documented policy.
- Assert missing sample maps fall back to first playable samples without losing
  normal notes unexpectedly.
- Assert event coverage counts visited cells, normal notes, note-offs, scheduled
  notes, skipped notes, and skip reasons without changing render output.
- Assert scheduled and skipped note diagnostics include source
  order/pattern/row/channel coordinates and sample-selection metadata.
- Assert capacity diagnostics report scheduled and active capacity values.
- Assert C mixer scheduled voice capacity rejections and rejected coordinates
  are reported when a synthetic fixture exceeds the fixed voice limit.
- Assert dense synthetic fixtures above the former 32-voice limit and below the
  current 256-voice limit schedule without capacity rejects.
- Assert traversal hazard diagnostics count `Bxx`, `Dxx`, and `EEx`, preserve
  source coordinates, classify them as deferred/unsupported, and keep `Fxx`
  classified as applied or ignored/no-op according to the existing timing
  support.
- Assert traversal diagnostics do not change rendered PCM output.
- Assert windowed long candidate renders reuse scheduled-event capacity across
  deterministic row windows and aggregate per-window accepted/rejected counts.
- Assert windowed renders carry practical continuation state for sustained
  one-shots, forward loops, ping-pong loop direction, volume-envelope position,
  key-off/release/fadeout, channel volume/pan state, and Fxx row timing where
  those features are already represented by the bounded adapter.
- Assert windowed diagnostics report carried voices, released/fadeout
  carryovers, boundary continuation attempts, boundary drops, unsupported
  carryover reasons, and whether boundary cuts may remain.
- Assert windowed single-window renders match the existing non-windowed bounded
  output where practical.
- Assert note/sample metadata produces deterministic playback steps while a
  neutral step preserves one-source-frame-per-output-frame behavior.
- Assert split render determinism for the scheduled output.
- Assert reset determinism for the scheduled output.
- Keep any WAV comparison local and ignored until a later WAV/export workflow
  exists.

## Proposed PR Sequence After This Planning PR

1. Done: minimal `PlaybackSong` to synthetic adapter: constant initial speed/BPM,
   bounded order range, basic note/instrument/sample triggers, sample volume,
   loop metadata, no effects, offline tests only.
2. Done: adapter diagnostics and bounded offline render helper for parsed
   `PlaybackSong` segments, still using redistribution-safe fixtures only.
3. Done: parsed volume envelope point mapping for bounded offline adapted
   `PlaybackSong` renders, using the existing C-backed frame-based envelope
   behavior and reporting sustain/loop/fadeout as deferred.
4. Done: minimal note-to-sample-step pitch foundation for bounded offline
   adapted renders, still without full FT2/OpenMPT parity.
5. Deep project handoff checkpoint covering the software mixer transition,
   C-backed mixer path, synthetic scheduling, adapter bridge, and next roadmap.
6. Done: local-only reference render workflow against MikMod/OpenMPT once
   bounded parsed offline renders exist.
7. Done: targeted minimal `Fxx` speed/BPM timing changes for bounded offline
   adapted renders.
8. Done: conservative volume-column set-volume/set-panning integration for
   bounded offline adapted renders.
9. Done: conservative row-level volume-column volume/panning slide integration
   for bounded offline adapted renders.
10. Done: focused pitch/period accuracy pass for bounded linear-frequency
    sample-step behavior and diagnostics, with Amiga behavior still deferred.
11. Done: simple deterministic linear interpolation for fractional C-backed
    offline mixer sample steps, without runtime backend changes or full
    resampler parity.
12. Done: first-pass volume-envelope sustain/loop/key-off/fadeout semantics for
    bounded offline adapted renders, with deterministic diagnostics and
    documented approximations.
13. Done: minimal nonzero `9xx` sample offset for bounded offline adapted
    renders, with `900` diagnosed as ignored/deferred/no-op and out-of-range
    offsets skipped safely.
14. Done: bounded adapter event coverage and missing-note trigger diagnostics,
    reporting parsed normal notes, scheduled events, skipped notes, skip
    reasons, sample-selection fallback, and C mixer capacity rejections without
    changing audio behavior.
15. Done: bounded offline instrument sample-map/keymap selection, reporting
    sample-map selections, first-playable fallbacks, invalid-map fallbacks, and
    skipped-no-valid-sample cases without runtime backend changes.
16. Done: C mixer scheduled voice capacity / diagnostics hardening, increasing
    the fixed offline scheduled/active voice pool to 256 and reporting capacity
    values plus rejected event coordinates without runtime backend changes.
17. Done: pattern traversal and timing hazard diagnostics for bounded offline
    renders, counting `Bxx`, `Dxx`, `EEx`, contextual `Fxx`, and other observed
    `E` subcommands without implementing traversal behavior.
18. Done: chunked/windowed offline render scheduling for long developer
    candidate WAV exports, reusing fixed C scheduled-event capacity across
    deterministic row windows with aggregate diagnostics and documented
    window-boundary state limitations.
19. Done: window state carryover refinement for explicit row-windowed offline
    candidate renders, rescheduling practical continuation voices across fresh
    C mixer windows with carryover diagnostics while keeping runtime playback
    unchanged.
20. Done: minimal volume/panning state effects for bounded offline renders,
    applying empty-note volume-column set-volume/set-panning, `Cxx`, `8xx`,
    and nonzero row-level `Axy` to channel/active voice state before the later
    targeted `Hxy` global-volume pass.
21. Done: minimal `ECx` note cut and `EDx` note delay support for bounded
   offline renders, with diagnostics and windowed carryover handling where
   practical.
22. Done: developer-helper output headroom/clipping diagnostics and explicit
   export gain/headroom policy for bounded PCM16 candidate WAVs.
23. Done: fixed 32-frame gain/pan update micro-ramping for bounded/offline
   C-backed renders, with diagnostics and windowed carryover of active ramp
   state.
24. Done: minimal `E9x` retrigger support for bounded/offline renders, with
    diagnostics, `E90` no-effect-memory reporting, same-channel replacement,
    metadata preservation, and windowed carryover handling where practical.
25. Done: minimal `Hxy` global volume slide support for bounded/offline renders,
    with row-level clamped global-volume state, active voice gain updates,
    JSON/correlation diagnostics, and windowed carryover behavior.
25a. Done: minimal `Gxx` set global volume support for bounded/offline and
    runtime C mixer adapter plans, sharing the same clamped `0...64`
    global-volume multiplier and active voice gain-update diagnostics as `Hxy`.
26. Done: minimal `3xx` tone portamento support for bounded/offline renders,
    with no-retrigger target setting, deterministic linear-period sample-step
    slides, diagnostics, and windowed carryover where practical.
27. Done: minimal `1xx`/`2xx` portamento up/down support for bounded/offline
    renders, with deterministic linear-period sample-step slides, zero-parameter
    effect-memory deferral diagnostics, no-active diagnostics, clamping, and
    windowed carryover where practical.
28. Additional targeted effects such as `5xy`, arpeggio, vibrato, tremolo,
   pattern break, and position jump.
29. Done: initial feature-flagged runtime C mixer backend skeleton, opt-in only
   and not the default backend.

## Envelope Semantics First Pass

This bounded offline adapter pass supports only volume-envelope semantics:

- Enabled parsed volume envelope point shapes are still mapped to frame-based C
  mixer points using the timing active at the note event row.
- If the parsed sustain flag and sustain point index are valid, the C mixer holds
  the envelope at the mapped sustain frame while the adapted voice remains
  keyed-on.
- If the parsed envelope loop flag and loop point indices are valid, the C mixer
  loops between mapped loop start/end frames while the adapted voice remains
  keyed-on.
- XM note value `97` schedules a key-off/release frame for the currently tracked
  adapted voice on the same channel. If no active adapted voice is tracked, the
  key-off is diagnosed as deferred/no-active-voice.
- Parsed instrument fadeout is applied after key-off with a simple deterministic
  linear per-output-frame decrement. This is intentionally documented as a
  first-pass approximation, not exact FT2/OpenMPT fadeout parity.

Panning envelopes remain deferred. Minimal effect-column note cut (`ECx`) and
note delay (`EDx`) and minimal retrigger (`E9x`) are supported in bounded
offline renders only. `ECx` is a hard gain-zero cut at tick `x`, not
note-off/key-off envelope release; `EDx` delays only a normal same-cell note
trigger to tick `x`. `E9x` schedules fresh same-channel starts at ticks `x`,
`2x`, `3x`, and so on while inside the row, preserving the tracked active
sample metadata and restarting the mapped envelope for each generated event.
`ED0` uses the row start. `E90` does not use effect memory, and `x >= speed`
is diagnosed as out-of-row and skipped/no-opped safely. Minimal `Gxx` set
global volume and `Hxy` global volume slide support is row-level and
bounded/offline/runtime-adapter-plan only; pattern break, position jump, pattern delay,
`9xx`/`E90` effect memory, `A00` volume slide memory, retrigger volume-change
variants, and broad runtime playback integration remain out of scope. Runtime
playback uses the CoreAudio-hosted C mixer and shares the explicitly documented
adapter-plan commands, but this bounded adapter design does not imply full
runtime effect parity.

## Manual Verification Strategy

For the original planning PR:

- Review this document against the listed source files and ADRs.
- Run `./scripts/check-files.sh`.
- Run `git diff --check`.
- Confirm no Swift, C, project, fixture, generated audio, trace, screenshot, or
  tracker viewport files changed.

For the first adapter implementation PR:

- Run focused adapter and C mixer tests.
- Render a tiny bounded segment from a hand-built or redistribution-safe
  `PlaybackSong` fixture through the C-backed offline mixer.
- Confirm the render is silent before the first row-derived trigger and
  non-silent at the expected trigger frame.
- Confirm split renders and reset renders are deterministic.
- Manually inspect adapter diagnostics that map synthetic rows back to
  `PlaybackPosition`.
- Keep local module experiments, WAVs, traces, and comparison reports outside
  the repository.

## Explicit Non-Goals

This adapter bridge work does not:

- change runtime backend selection/defaults or transport/UI behavior
- reintroduce retired AVAudio backends
- implement full XM playback
- implement XM effect-column commands other than minimal `Fxx` speed/BPM timing,
  minimal nonzero `9xx` sample offset, `Cxx` set volume, `8xx` set panning,
  nonzero row-level `Axy` volume slide, minimal `0xy` arpeggio, minimal `E9x`
  retrigger, minimal `ECx` note cut, minimal `EDx` note delay, minimal
  `1xx`/`2xx` portamento up/down, minimal `3xx` tone portamento, minimal
  row-level `Gxx` set global volume, and minimal row-level `Hxy` global volume
  slide
- implement `5xy` tone portamento plus volume slide or volume-column tone
  portamento
- implement full Amiga period/frequency behavior
- implement full OpenMPT/MikMod resampler parity or runtime interpolation controls
- implement `9xx` effect memory for `900`
- implement `E90` effect memory or retrigger volume-change variants
- implement tick-accurate global volume slide or global-volume effect memory
- implement click/discontinuity detection or automatic saturation repair
- change default offline export gain
- add dynamic/unbounded mixer allocation or voice stealing
- implement full volume-column semantics beyond set-volume, set-panning, and
  the supported row-level volume/panning slide subset
- implement pattern break or position jump
- implement full tempo/BPM timing semantics beyond minimal bounded `Fxx`
- provide full-song WAV export or a public module-rendering CLI
- provide generic mixer-state serialization across row-window boundaries beyond
  the narrow offline continuation carryover described above
- delete or rewrite the Swift `SoftwareMixer`
- refactor parser architecture
- touch tracker viewport/rendering behavior
- commit private/local XM modules
- add generated WAV files, traces, screenshots, or comparison reports
