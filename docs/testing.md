# Testing Guide

Practical build, test, and snapshot-regression notes.

## Build And App Test Commands

From the repo root, build the Debug app with:

```bash
xcodebuild -project app/VoodooTrackerX/VoodooTrackerX.xcodeproj -scheme VoodooTrackerX -configuration Debug -destination 'platform=macOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

Run the app test action with:

```bash
xcodebuild -project app/VoodooTrackerX/VoodooTrackerX.xcodeproj -scheme VoodooTrackerX -configuration Debug -destination 'platform=macOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO test
```

For optimized app verification, replace `-configuration Debug` with
`-configuration Release` and add `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG` to
the Xcode test command; the suite requires existing DEBUG-only inspection hooks.
Then run ordinary Release and canonical Debug `build` actions without that
override, using the same repo-root Derived Data directory.

Run the repo hygiene check with:

```bash
./scripts/check-files.sh
```

Run the tracked-file privacy/artifact scan with:

```bash
./scripts/scan-tracked-private-leaks.sh
```

The scan checks only `git ls-files` entries. It fails on tracked local/private
path markers, private corpus label-map markers, private module sentinel names,
generated diagnostic/release artifact extensions, and unapproved tracked
tracker modules. It intentionally ignores ignored local build outputs and
temporary diagnostics.

Run Python tool tests with:

```bash
python3 -m unittest discover -s tools -p '*_tests.py'
```

These public-data tests cover diagnostic redaction, private corpus label-map
summaries, local corpus runtime metrics helpers, residual-effect scan logic,
audio comparison helpers, and synthetic XM fixture generation. They run in CI
alongside the tracked-file scan.

## Fixture Rules

Tiny parser fixtures live in `tests/fixtures/`. The reviewed deterministic XM
corpus lives under `tests/reference-xm/`; its source manifest pins exact module,
instrument, sample, PCM, hash, and byte-count expectations.

Rules:
- Use synthetic, tiny fixtures generated for tests.
- Do not add copyrighted module music.
- Keep fixtures minimal and deterministic (header-only when possible).
- Update `tests/fixtures/README.md` if provenance/generation guidance changes.
- For `tests/reference-xm/`, follow that directory's README and keep binary XM
  fixture commits explicit and reviewed.
- Reference XM input must be entirely project-generated and MIT-licensed. Do
  not use private/third-party modules or imported sample data.
- Commit only manifest-approved `.xm` files under
  `tests/reference-xm/generated/`. Do not emit or commit XI, reference audio,
  screenshots, traces, reports, or benchmark artifacts.
- The tracked-file leak scan allowlists only the reviewed public tracker module
  fixtures under `tests/fixtures/` and `tests/reference-xm/generated/`.

Validate, regenerate, and verify the public synthetic XM pack from the repo
root with:

```bash
python3 scripts/generate-synthetic-xm-fixtures.py --validate
python3 scripts/generate-synthetic-xm-fixtures.py --write-manifest
python3 scripts/generate-synthetic-xm-fixtures.py --write-xm
python3 scripts/generate-synthetic-xm-fixtures.py --verify
```

Use `--fixture <approved-name>` for a scoped generate/verify operation and
`--output-dir` for test-temporary output. `--verify` is the merge gate: it
regenerates in memory and fails on any byte mismatch without rewriting the
committed XMs. Generator/schema tests run through the Python tool-test command;
loader/model/editable-copy/Export XM semantics run in the Swift and Xcode
suites.

### XM effect column verification

`tracker-effect-labels-v1.xm` uses version 1 of the recipe in the
[public manifest](../tests/reference-xm/source/basic-instrument-sample.manifest.json).
Regenerate to a temporary fixture root and verify the committed binary.

```bash
vtx_fixture_dir="$(mktemp -d /private/tmp/vtx-effect-labels.XXXXXXXX)"
python3 -B scripts/generate-synthetic-xm-fixtures.py --fixture tracker-effect-labels-v1.xm \
  --output-dir "$vtx_fixture_dir" --write-xm --verify
python3 -B scripts/generate-synthetic-xm-fixtures.py --fixture tracker-effect-labels-v1.xm --verify
```

Run `TrackerViewportTests` and
`AppDocumentEditTests/testTrackerShowsDecodedXMEffectLabelsInLoadedAndEditablePatterns`
in the app suite. For the visual check, open the fixture in the canonical Debug
app and inspect pattern 00 rows 00–04. Look for `K00 L00 P00 R00`, then
`T00 X10 X2F ?AB`. Row 03 includes `E9C X50 ?00 F20`. Check the cursor over
the command and parameter and move up and down from row 00 to verify wrap and
gutter alignment. Playback reaches Speed 03/BPM 32 and Stop restores 06/125.

## Run Core Tests

```bash
swift test --filter ModuleCoreTests
```

## Run Render Tool Tests

```bash
swift test --filter VTXRenderBoundedXMTests
```

Run these before changes that touch the bounded XM render tool, render/export
policy, CLI argument handling, or render diagnostics JSON. The same filtered
suite runs in `basic-checks` CI.

## XM Envelope Semantic Targets

Run the focused tick, release, fadeout, reset and window-import tests with:

```bash
swift test --filter XMEnvelopeSemanticTests
swift test --filter NonretriggeringResetTests
swift test --filter XMResetOutputTests
swift test --filter InstrumentOnlyVolumeTests
swift test --filter XMWarmVolumeEnvelopeTests
```

`instrument-only-volume-semantics.xm` adds cached defaults, carried versus
sounding instrument identity, cold/completed sources, K00 ordering, and real
adapter reset dispatch. `InstrumentOnlyVolumeTests` pins same-cell writers,
modulation/memory preservation, 5 ms completion/hold/resume and window boundaries.
Runtime tests check generation/cursor preservation, exact application frames and
a twelve-channel stress case under unchanged fixed headroom. Listening includes
baseline/reference/candidate; the separate note-only coverage below includes
the fixture's final note-only row.

`XMWarmVolumeEnvelopeTests` uses tiny in-memory public controls for the
[intentional warm-reset policy](design/xm-reset-output-ramp.md#intentional-warm-volume-reset):
exact signed Q8 and pending/slope transitions, flat/cold/note-only controls,
retained-source instrument-only targets and whole/window/stream PCM.
Run it with the existing silent/empty/unavailable route guards, `XMColdVolumeEnvelopeTests`,
`XMVolumeEnvelopeQ8Tests`, `XMVolumeLxxLoopEndTests`, `OrdinaryAbsentKeymapTests`
and the existing reset/source-lifetime guards. The app's
`RuntimeCMixerTests.testWarmVolumeResetSharesExactCoreFramesTargetsAndRetainedSource`
checks the real render core, exact application frames, retained cursor/step and
the existing 5 ms ramp. No generated XM/reference assets or long renders are required.

`envelope-release-fadeout-timing.xm` covers a carried voice across `FFA` and
`F03`, sustain/release, no-envelope key-off with a later volume write, and an
envelope loop. The app `RuntimeCMixerTests` compare its runtime plan/application
with offline targets at 48 and 44.1 kHz, including source coordinates, generation,
key state, exact integer fadeout and zero planned/applied frame delta. Window
imports compare exact semantic state. Constant-source PCM is exact; the public
sine case permits `1e-7` PCM error from existing fractional source-cursor
reconstruction. `XMAudibleOutputTests` additionally pins exact stereo interiors,
previous-target interruption, redundant-target holds, typed quick-volume intent,
no double ramps, and continuation inside ordinary/replacement transitions.
Runtime tests cover mono/stereo and both mix profiles. `XMResetOutputTests` pins
current-audible reset rebasing, exact truncated 5 ms duration, stereo interiors,
completion/hold/resume, same-frame factors, unchanged targets, fractional
ping-pong cursor preservation and continuation across every reset boundary.
Runtime reset tests pin generation safety and zero application-frame delta.
Audible XM pan envelopes use the shared final-L/R target. The
[logical pan release policy](design/xm-reset-output-ramp.md#intentional-logical-pan-sustain-release)
is guarded by `XMPanningEnvelopeTests.testLogicalPanSustainReleaseBoundariesKeepTheAuthoredTailInBothModes`,
`testLogicalPanReleaseKeepsSilentPCMAndExactEmptyRouteDistinct` and the app's
`RuntimeCMixerTests.testLogicalPanSustainReleaseSharesExactCoreFramesTargetsAndPCM`.
The public recipe/hash test generates the long reference-wrap input without rendering it.

For manual listening, compare matching public-source before/after renders for
sustain → release → fadeout, no-envelope key-off, and an active voice crossing
a BPM change. Compare FT2/VTX for unexpected ordinary-boundary clicks, pumping,
lag, incorrect fadeout cadence, tempo-change lag, and stereo motion. Reset-click
parity and whole-WAV correlation are not gates for ordinary target cadence.
The reset transition requires its own baseline/VTX/FT2 listening check at reset
start, 5 ms completion, ordinary resume and release/fadeout reset. Include a
natural release tail so repeating a bounded clip does not confuse its ending
with reset behavior. Keep all renders and reference observations outside git,
and record listening only after maintainer confirmation.

## Empty-slot playback state

Run `swift test --filter EmptySlotPlaybackStateTests` and the app
`RuntimeCMixerTests` / `LoadedModuleEditableCopyCoordinatorTests` suites.
`empty-slot-playback-state.xm` covers separate volume, pan and tuning metadata,
source-free release/reset, Fxx clocks, completed sources and explicit default
refresh. Tests compare single-pass/windowed PCM and semantic publications,
exact runtime frames, zero active voices during silent intervals, stale source
and silent-selection generations, and canonical/cosmetic copy playback across
unchanged Export XM/reopen.

This prerequisite does not require a new listening gate when represented-route
PCM is unchanged and empty intervals produce no PCM. Reference/candidate state
checks are primary; any later-route listening is optional corroboration. Normal
note-only routing uses the separate acceptance matrix below.

## Note-only routing

Run `swift test --filter NoteOnlyRoutingTests` and the app `RuntimeCMixerTests`.
`note-only-routing.xm` covers exact carried-instrument routing, represented
restarts/replacements, cold/completed sources, tone-portamento exclusions,
release carry and a volume-40 empty-header → silent reset → playable note-only
chain. Direct controls cover K00, ED0/in-row/out-of-row EDx, E9x, existing Rxy,
pending envelope segments, source-only tuning and a volume-zero counter-control.
At 44.1/48 kHz, runtime checks exact application frames, source cursors, channel
publications without C voices, and single-pass/window PCM agreement within
`1e-7`. ADR 014 tests must continue to reject required significant empty headers
while accepting canonical structure and approved inert normalization.

Maintainer listening is required: use one FT2-then-VTX comparison containing
represented routing and the audible later-valid empty-state consequence, with
equal fixed gain and a natural release tail. Identify the retained immediate
VTX onset versus FT2's 5 ms onset ramp separately. Keep reference code, WAVs,
state traces and listening results outside git.

## Render / Export Performance Timing Policy

Correctness tests and Debug app smoke runs are not performance benchmarks. Any
local render/export timing used for comparison, PR evidence, or optimization
planning must use Release builds unless the measurement is explicitly about
Debug behavior. Plain `swift run` builds Debug by default and is not valid for
render/export performance comparisons.

Use the Release benchmark helper for local render timing:

```bash
./scripts/bench-render.sh tests/reference-xm/generated/basic-instrument-sample.xm
```

The helper runs:

```bash
swift run -c release vtx_render_bounded_xm
```

with `--product-export-profile`, which expands to the app's shared
product-comparable settings: 48 kHz, Float32 WAV, VTX mix profile, song-end
scope, a 3-second tail, 64-row windowed rendering, long-render permission, and
auto-headroom. The helper supplies the whole selected song range from order 0.
Generated WAVs, diagnostics, reports, and timing notes are local artifacts; keep
them under `/tmp` or another ignored path and do not commit them.

The helper may auto-detect the XM song length for `--order-count`. For unusual
inputs, pass `--order-count N` explicitly. Extra render-tool flags such as
`--progress` or `--diagnostics-json /tmp/render-diagnostics.json` may be passed
after `--`.

Run the normal SwiftPM test filters to verify correctness. Run
`VTXRenderBoundedXMTests` before render-tool, render/export policy, CLI, or
diagnostics changes. Run `scripts/bench-render.sh` only when collecting local
Release-mode render/export timing evidence; do not add long benchmark runs to
CI.

## Manual Playback Stabilization Checklist

Use a local, known-good XM file. Do not commit copyrighted module files.

- Launch the app.
- Load the XM file.
- Press Play and confirm audio plays while the tracker follows rows.
- Confirm the readouts follow the `Fxx` command rows and return to the original
  Speed/BPM on Stop. In a stopped editable song, change both values, then
  Undo/Redo and confirm that Song Time follows the authored values.
  Use `tests/reference-xm/generated/fxx-timing.xm` for the focused case; its
  command rows use the new timing immediately. Run `swift test --filter
  FxxTimingTests` for exact row/tick/frame and bounded/windowed regression
  coverage. `RuntimeCMixerTests` also pins exact callback application and
  sample-time follow without advancing the PlaybackEngine timer.
- Confirm modules with `Bxx` position jumps or `Dxx` pattern breaks continue safely without crashes or corrupted tracker state.
- Confirm modules with `0xy` arpeggio commands produce audible tick-cycled pitch changes.
- Confirm modules with `1xx` or `2xx` portamento commands produce smooth
  pitch slides without destabilizing playback. Use the public
  `portamento-scaling-linear.xm` and `portamento-scaling-amiga.xm` fixtures;
  `swift test --filter PortamentoScalingTests` pins exact periods, sample steps,
  memory, target arrival, and bounded/windowed rendering. `RuntimeCMixerTests`
  pins runtime plan/application parity. See `docs/audio-comparison.md` for the
  matching ft2-clone profile; listening remains a separate maintainer check.
- Confirm modules with `3xx` tone portamento commands slide active notes toward target notes without doubled retriggers.
- Confirm modules with `4xy` vibrato commands produce audible pitch modulation.
- Use `vibrato-semantics.xm` for the exact shared Linear vibrato contract:
  run `swift test --filter VibratoFoundationTests`, then load the public fixture
  in the canonical Debug app and compare ordinary `4xy`, first-tick motion,
  memory, `E4x` controls, instrument reset/suppression, and seeded `6xy` with
  the matching ft2-clone Linear export. `RuntimeCMixerTests` pins identical
  pitch plans and exact applied frames. See `docs/audio-comparison.md` for the
  profile and fixture README for the row map. Automated checks do not establish
  maintainer listening.
- Use `amiga-vibrato.xm` and `swift test --filter AmigaVibratoTests` for Amiga
  `4xy`/`6xy` pitch. `RuntimeCMixerTests` checks exact applied frames, cursor
  hold/resume, and advancing sample-time follow at period zero. Compare rows
  0...5, 6...19, 20...23, and 25...28 with ft2-clone Amiga Frequency Slides;
  `6xy` slide timing remains outside acceptance.
- Use `effect-memory.xm` and `swift test --filter VolumeSlideMemoryTests` for
  shared `Axy`/`5xy`/`6xy` memory and exact `6xy`/`600` tick scheduling at speeds
  1, 3, and 6. `RuntimeCMixerTests` pins identical plans/gain frames and PCM
  within Float rounding tolerance. In the canonical Debug app, compare channel 0's
  `602` → `600` at rows 1–2 against channel 1's unseeded `600`; rows 4–11
  cover cross-family replay. The [fixture row map](../tests/reference-xm/README.md)
  gives exact controls. Also compare speed-1 holds at rows 13–14 and the speed-3
  same-cell `602` / no-note `600` at rows 16–17. Listen for the within-row
  stair-step cadence against ft2-clone; Gregory's listening report remains a merge gate.
- Use `tremolo-effects.xm` for `7xy`/`E7x`: check modulation, zero-nibble
  memory, waveform/reset controls, and held output across empty rows.
  `swift test --filter TremoloTests` pins tracker-volume semantics;
  `RuntimeCMixerTests` pins the shared plan and exact applied gain frames.
  Compare with ft2-clone using [volume ownership](design/xm-volume-ownership.md#reference-coverage-and-retained-boundaries)
  for the retained sample-scaling, routing, and ramp differences. Listening
  remains a separate maintainer check.
- Confirm modules with `9xx` sample offset commands start sample playback later in the sample without crashing on out-of-range offsets.
- Confirm modules with `Gxx` global volume commands safely change overall playback volume without breaking per-channel volume behavior.
- Confirm modules with `Hxy` global volume slide commands change overall playback volume progressively across ticks.
- Confirm modules with `E9x` retrigger commands repeat active notes at the configured tick interval without runaway stacked audio.
- Confirm modules with `ECx` note cut commands stop active notes cleanly on the configured tick.
- Confirm modules with `EDx` note delay commands trigger notes later in the row, and invalid delay values fail safely.
- Treat `EEx` pattern delay as deferred per `docs/xm-effect-support.md`; it is
  not a current playback pass criterion.
- Confirm modules with `Axy` volume slide commands change volume progressively across ticks.
- Press Play again while already playing and confirm playback does not stack, restart unexpectedly, or create doubled audio.
- Press Stop and confirm tracker progression stops and audio stops immediately.
- Press Stop again and confirm there is no crash or bad state.
- Repeat Play/Stop several times and confirm there are no stuck notes, stale timers, or hangs.
- Load another XM while stopped and confirm playback state resets cleanly.
- Load another XM while playing and confirm the old playback stops before the new module is shown.
- Let playback reach the end if practical and confirm it stops predictably.
- Confirm tracker viewport alignment remains stable.

## Playback Load / Play Timing Diagnostics

Lifecycle timing diagnostics are disabled by default. To measure module load
and Play setup phases during a local smoke run, launch the Debug app from a
terminal with:

```bash
VTX_PLAYBACK_TIMING_TRACE=1 \
./build/Build/Products/Debug/VoodooTrackerX.app/Contents/MacOS/VoodooTrackerX
```

Open a public synthetic fixture or another public-safe module, then press Play.
The trace writes stderr lines prefixed with `vtx_playback_timing` and reports
milliseconds for load phases, playback-song setup, async adapter-plan prewarm,
first-Play fallback/reuse state, Play start position resolution, transient
runtime-state reset, adapter event schedule setup, and CoreAudio prepare/start
when reached from Swift-side lifecycle code.

Load traces should show `runtime_adapter_event_plan_invalidated` and
`runtime_adapter_event_plan_prewarm_scheduled`, but not load-time
`runtime_adapter_event_plan_make`. Async prewarm emits a separate `prewarm`
lifecycle with `runtime_adapter_event_plan_prewarm_make` and
`runtime_adapter_event_plan_prewarm_configure` when the plan is installed before
Play. The first Play after loading emits
`runtime_adapter_event_plan_ready_for_play` with `play_adapter_plan_mode`:
`prewarmed` when prewarm finished, `waited` when Play waited for the in-flight
prewarm job, `sync_fallback` when Play had to build synchronously, or
`unavailable` if planning failed. Stop followed by Play should report
`cached_reuse` and omit creation phases unless the song was invalidated by a
new load or File New.

Timing output is observability only. It should not include local paths or
private module titles, and enabling it must not change playback, parser, mixer,
headroom, TIME display, tracker viewport, editor, note audition, or control
panel behavior.

## Adapter Plan Construction Profiling

Adapter-plan construction profiling is disabled by default. To measure
`RuntimeCMixerAdapterEventPlan.make` internals during a local smoke run, launch
the Debug app with:

```bash
VTX_ADAPTER_PLAN_PROFILE=1 \
./build/Build/Products/Debug/VoodooTrackerX.app/Contents/MacOS/VoodooTrackerX
```

Use it with `VTX_PLAYBACK_TIMING_TRACE=1` when you also need load/prewarm/Play
lifecycle context. The profile writes compact stderr lines prefixed with
`vtx_adapter_plan_profile`; no files are written unless another diagnostic flag
explicitly requests them.

Profile lines include phases such as order traversal, timing/frame
calculation, traversal-effect status indexing, pattern/row iteration, adapter
event generation, event sorting/grouping, `PlaybackSongSyntheticAdapter.adapt`
total, `RuntimeCMixerAdapterEventPlan.make` total, and backend plan
configuration when measured. Fields are sanitized counts and timings only:
planned event count, order count, pattern count, row count, category count, and
planned song-end frame. Module paths, filenames, titles, and raw event dumps
are not emitted.

Runtime adapter-plan XM histories are indexed once per song generation. Channel
reset/control queries use bounded frame lookups, and activation seeds reuse the
existing event gain/pan histories in original writer order. Supported planning
does not rescan whole XM histories per route/event. Profile fields prefixed
`xm_row_history_` and `xm_voice_history_` count index builds, indexed entries,
queries, visited entries and fallback full scans; row fields also estimate the
additional ordinal-array bytes. Public stress tests bound work without timing
thresholds. These diagnostics do not change plan events or audio output.

Fine/extra-fine admission additionally reports `fine_pitch_source_history_build`
and `fine_pitch_source_eligibility`. The latter includes the build and both are
inside adapter adaptation; do not sum these overlapping phases. Fields report
one build (zero when no source queries exist), source/compact-record counts and
strides, logical index bytes, diagnostics visited once, eligibility/position
query counts and binary-search visits. Construction scans each pitch family once
and stably orders scalar records per source; queries use O(log source-history)
position lookup and the existing lifetime rules, with no song-wide pitch scans.
Construction is O(n log n) in the single-source worst case because ordering must
preserve the scan's cross-family frame/tick ties; it is never repeated per query.
`PitchSourceHistoryTests` compares the indexed and scan predicates, complete
G17/G18 plans, runtime payload/order/categories, whole/window PCM, nonzero-order
starts, replacement boundaries and independent rebuilds. Deterministic scaling
tests bound query work rather than asserting machine-dependent elapsed times.

`global_volume_channel_projection` measures the Gxx/Hxy target pass inside
adapter adaptation. It reports compact record count/stride/logical bytes, peak
row record count, channel turns, zero full-controls turn copies and target-state
materializations. Logical bytes total the records constructed across rows, not
retained RSS. Canonical channel-state width is unchanged. `GlobalVolumeProjectionTests`
pins bounded temporary work and compares complete plans, runtime payload/order,
categories and whole/window PCM against a frozen pre-compaction Debug oracle.
The oracle covers public G12–G18 controls, nonzero starts and replacement plans;
it is not a second production projection or playback authority.

The local corpus runtime metrics helper enables this profile automatically and
adds parsed adapter-plan profile summaries to its local-only JSON/Markdown
outputs. Those outputs must remain under `/tmp` or another ignored local
directory and must use only anonymized labels.

## Runtime Mixer Metrics Trace

Runtime mixer metrics diagnostics are disabled by default. To emit one
sanitized output-level summary when playback stops, launch the Debug app with:

```bash
VTX_RUNTIME_MIXER_METRICS_TRACE=1 \
./build/Build/Products/Debug/VoodooTrackerX.app/Contents/MacOS/VoodooTrackerX
```

The flag also accepts `true`, `yes`, and `on`. The trace writes stderr lines
prefixed with `vtx_runtime_mixer_metrics` and reports aggregate runtime mixer
output metrics from the existing render-core snapshot, including sample rate,
rendered/requested frame counts, output peak/RMS, overrange and clipping sample
counts, adjacent-sample jump/discontinuity counters, and the active runtime
gain/headroom policy.

Example sanitized line:

```text
vtx_runtime_mixer_metrics schema=1 phase=stop_summary runtime_audio_backend=c_mixer stop_reason=transport_stop sample_rate=48000.000000 channel_count=2 rendered_frame_count=96000 output_peak=0.421875 output_rms=0.104331 overrange_sample_count=0 clipping_sample_count=0 clipping_detected=false max_output_adjacent_sample_jump=0.125000 runtime_output_gain=0.251189 runtime_headroom_policy=default_runtime_headroom_db runtime_default_headroom_db=-12.000000 runtime_gain_policy_source=default runtime_auto_headroom_enabled=false
```

Runtime mixer metrics output is observability only. It does not include module
titles, module paths, raw sample data, or private local identifiers, and
enabling it must not change playback, C mixer DSP, scheduling, runtime gain,
runtime headroom, parser behavior, tracker viewport, editor, note audition, or
control panel behavior. It is not runtime auto-headroom.

Interpret runtime mixer output metrics by signal family:

| Field family | Meaning | Merge-gate guidance |
| --- | --- | --- |
| `output_peak`, `output_rms` | Aggregate post-runtime-gain output level telemetry. | Informational unless paired with clipping, overrange, or a targeted gain/headroom investigation. |
| `overrange_sample_count`, `clipping_sample_count`, `clipping_detected` | Output samples reached or exceeded the normalized full-scale boundary after runtime gain/headroom. | Level concern. Treat new nonzero counts as a warning and likely blocker for audio/gain PRs unless the PR intentionally changes output level policy and documents it. |
| `adjacent_jump_count_gt_0_25`, `adjacent_jump_count_gt_0_35`, `adjacent_jump_count_gt_0_50`, `max_output_adjacent_sample_jump` | Raw same-channel adjacent output sample delta counters. These can rise for normal musical transients such as sharp percussion, high-frequency sample content, retriggers, or legitimate waveform edges. | Watch telemetry only. Adjacent jumps alone do not prove a click/pop regression and should not block a PR without listening evidence, reference comparison, or discontinuity evidence. |
| `output_discontinuity_count` | Count of adjacent output sample deltas above the stricter runtime discontinuity threshold reported by `output_discontinuity_threshold`. | Possible continuity concern. New nonzero counts should trigger focused investigation and listening before merge. |
| `continuity_status` | Derived text from existing jump/discontinuity metrics: `clean`, `watch`, or `possible_discontinuity`. Raw values remain authoritative. | `watch` means lower-threshold adjacent jumps only; `possible_discontinuity` means the stricter discontinuity counter is nonzero. |
| `output_level_status` | Derived text from clipping/overrange metrics: `clean` or `level_concern`. | Separate from continuity. A level concern can exist even when continuity is clean, and a continuity concern can exist without clipping. |

Adjacent-jump metrics are not a waveform-quality verdict. A high maximum
adjacent jump with `output_discontinuity_count=0`, `clipping_detected=false`,
and zero overrange/clipping counts is a watch item that may simply identify
normal transient content. Treat it as a pointer for targeted listening or
render/capture comparison, not as an automatic failure.

For click/pop regressions, use a layered gate:

1. Harder warning: nonzero `output_discontinuity_count`, callback underrun/
   zero-fill/failure counters, output-copy failures, or nonzero clipping/
   overrange counts.
2. Watch telemetry: adjacent-jump counts below the discontinuity threshold,
   high `max_output_adjacent_sample_jump`, or top-jump locations near dense
   musical event bursts.
3. Final judgment: human listening and, when needed, runtime capture/offline
   render comparison. Metrics can point to the window, but they cannot by
   themselves distinguish every intended musical transient from an audible
   continuity artifact.

## Local Corpus Runtime Metrics Runbook

Maintainers can run the disabled timing and runtime mixer metrics diagnostics
against a small private XM corpus subset by supplying a local label map. The
label map must stay outside the repository, and all generated outputs must stay
under `/tmp` or another ignored local directory.

Use only anonymized `xm-corpus-###` labels in summaries, issue notes, and PR
descriptions. Do not publish private module filenames, paths, titles, generated
logs, traces, WAVs, screenshots, or reports.

Build the Debug app first, then run a small subset:

```bash
export VTX_PRIVATE_XM_CORPUS_LABEL_MAP=/path/to/local/private-map.json

scripts/run-local-corpus-runtime-metrics.py \
  --label-map "$VTX_PRIVATE_XM_CORPUS_LABEL_MAP" \
  --labels xm-corpus-001,xm-corpus-002 \
  --seconds 10 \
  --output-dir /tmp/vtx-runtime-metrics-smoke
```

Use `--pre-play-delay-seconds N` to give async prewarm a fixed window before
debug autoplay. The default is `0`, which exercises the immediate-first-play
path where Play may wait for or synchronously complete planning. A short value
such as `5` seconds exercises the delayed-first-play path where first Play
should usually report `prewarmed` if prewarm finished in time.

To inspect the selected anonymized labels before launching the app:

```bash
scripts/run-local-corpus-runtime-metrics.py \
  --label-map "$VTX_PRIVATE_XM_CORPUS_LABEL_MAP" \
  --limit 2 \
  --dry-run
```

The helper launches the Debug app directly with `VTX_OPEN_PATH`,
`VTX_DEBUG_AUTOPLAY=1`, `VTX_DEBUG_STOP_AFTER_SECONDS`,
`VTX_DEBUG_REPLAY_AFTER_STOP=1`, `VTX_PLAYBACK_TIMING_TRACE=1`,
`VTX_RUNTIME_MIXER_METRICS_TRACE=1`, and a label-based local runtime C mixer
trace path. It does not require Accessibility permissions or GUI automation.
Because it defaults to the Debug app binary, use this helper for local runtime
diagnostics only, not for Release render/export performance comparisons. Use
`scripts/bench-render.sh` for Release render timing.

By default the helper runs Play, debug Stop, then Play/Stop again so summaries
can compare first Play adapter-plan preparation with cached second Play reuse.
Use `--single-play` only when a one-cycle diagnostics smoke is enough.

Output filenames are based on the anonymized label only, for example
`xm-corpus-001.stderr.txt`, `xm-corpus-001.runtime-c-mixer-trace.jsonl`, and
`xm-corpus-001.metrics.json`, plus top-level `summary.json` and `summary.md`.
Summaries include load timing, metadata/build timing, prewarm adapter-plan
timing, first Play timing, first Play adapter-plan mode
(`prewarmed`, `waited`, `sync_fallback`, or `unavailable`), second Play timing,
second Play adapter-plan mode, whether second Play reused the cached plan,
runtime peak/RMS, clipping/overrange counts, adjacent-jump counts, max adjacent
jump, `continuity_status`, and `output_level_status`. The helper redacts the
private source path and basename from captured stdout/stderr and writes
summaries without module paths, filenames, or titles.
It refuses to write inside the repository unless `--allow-repo-output` is
supplied for synthetic tests.

Private corpus runs are manual local diagnostics only. Do not add them to CI or
automated tests. Keep raw logs, JSON, Markdown, traces, WAVs, screenshots,
private label maps, module files, private filenames, private titles, and local
paths under `/tmp` or another ignored local location. Public summaries should
use only anonymized labels and aggregate numbers.

## Audio Reference Comparison

Use `docs/audio-comparison.md` when comparing VoodooTracker X playback against a
reference WAV from a local renderer such as `openmpt123` or MikMod.

Example:

```bash
./scripts/audio-compare.py \
  --reference /tmp/reference.wav \
  --candidate /tmp/voodootrackerx.wav \
  --seconds 30 \
  --report /tmp/audio-compare.txt
```

Run its focused regression tests with `python3 -m unittest tools/audio_compare_tests.py`.

## Golden Snapshot Tests

Golden snapshot checks are part of `ModuleCoreTests`.
They compare parser output against stable JSON snapshots in `tests/golden/`.
XM coverage includes a summary snapshot and a single-pattern event snapshot.

Run them with:

```bash
swift test --filter ModuleCoreTests
```

## Regenerate Golden Snapshots (Intentional Behavior Changes Only)

When parser behavior changes intentionally, regenerate snapshots and review the diff:

```bash
./scripts/run-golden.sh
```

Manual equivalent commands:

```bash
swift run mc_dump --json tests/fixtures/minimal.mod > tests/golden/minimal.mod.json
swift run mc_dump --json tests/fixtures/minimal.xm > tests/golden/minimal.xm.json
swift run mc_dump --json --pattern 1 tests/fixtures/minimal.xm > tests/golden/minimal.xm.pattern1.json
```

Then:
- Inspect changes under `tests/golden/`
- Update tests/docs as needed
- Explain the behavior change in the PR description

## Release DMG Workflow

The release workflow runs when a tag matching `v*.*.*` is pushed. It builds the
`VoodooTrackerX` Xcode scheme in Release configuration on a macOS runner as a
universal `arm64` + `x86_64` app, signs it with a Developer ID Application
certificate, packages `VoodooTrackerX.app` into
`dist/VoodooTrackerX-<tag>.dmg`, signs the DMG, notarizes and staples the DMG,
then attaches that DMG to the GitHub Release for the tag.

Manual `workflow_dispatch` runs are package-only dry runs: they build the app,
create the DMG, and upload it as a workflow artifact, but they do not publish a
GitHub Release.

Tag releases require these GitHub Secrets:

- `APPLE_DEVELOPER_ID_CERTIFICATE_BASE64`
- `APPLE_DEVELOPER_ID_CERTIFICATE_PASSWORD`
- `APPLE_TEAM_ID`
- `APPLE_ID`
- `APPLE_APP_SPECIFIC_PASSWORD`
- `APPLE_KEYCHAIN_PASSWORD`

Encode the Developer ID Application `.p12` as a single-line base64 secret with:

```bash
base64 -i path/to/cert.p12 | tr -d '\n' | pbcopy
```

The release build must set `CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO`. Without
that setting, Xcode can inject `com.apple.security.get-task-allow`, which is
not valid for a notarized Developer ID release. The workflow checks the final
app entitlements and fails if that entitlement is present.

The DMG itself is signed with the Developer ID Application identity before
notarization. This is separate from signing the app bundle inside the DMG.

Useful local validation commands for signed releases:

```bash
codesign --verify --deep --strict --verbose=2 VoodooTrackerX.app
codesign -d --entitlements :- VoodooTrackerX.app
codesign -dv --verbose=4 VoodooTrackerX.app
codesign --verify --verbose=2 VoodooTrackerX-<tag>.dmg
codesign -dv --verbose=4 VoodooTrackerX-<tag>.dmg
xcrun notarytool submit VoodooTrackerX-<tag>.dmg --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --wait
xcrun stapler staple VoodooTrackerX-<tag>.dmg
spctl -a -vvv -t open --context context:primary-signature VoodooTrackerX-<tag>.dmg
```
