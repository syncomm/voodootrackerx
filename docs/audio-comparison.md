# Audio Reference Comparison

This is the current local workflow for comparing VoodooTracker X candidate WAVs
against reference renders. It is diagnostic evidence only. It does not prove
tracker semantic correctness and should lead to one narrow follow-up PR at a
time.

Older investigation notes were moved to
`docs/reports/audio-comparison-history.md`. Do not make that history file
normal agent reading.

## Current Backend Context

- Runtime playback defaults to the CoreAudio DefaultOutput Audio Unit C mixer.
- `VTX_AUDIO_BACKEND=c_mixer` and `VTX_AUDIO_BACKEND=c_mixer_coreaudio` select
  the same CoreAudio C mixer host.
- `VTX_AUDIO_BACKEND=av_audio` is retired and falls back to the CoreAudio C
  mixer with a diagnostic fallback reason.
- Offline C mixer render/export is the authoritative comparison workflow.
- Runtime CoreAudio capture and offline render have been shown equivalent for
  tested modules when sample rate, gain/headroom, and bounds match.
- Product audio export is available separately in the app as
  `File > Export Audio > WAV...` and `File > Export Audio > M4A...`. Both use
  whole-song 48 kHz rendering with the VTX mix profile, default song-end tail,
  64-row windowed offline rendering, and export-boundary auto-headroom to a
  user-selected destination. Those values come from the shared product export
  profile. The app uses an explicit product whole-song plan and does not use
  the diagnostic bounded-render cap. App auto-headroom renders the mixer once,
  computes peak diagnostics during that render, then applies gain through a
  streamed Float32 WAV post-process. Unity-gain auto-headroom exports can
  safely skip that rewrite; output semantics remain unchanged. The app export
  can be cancelled
  at safe pipeline boundaries without mutating the source or leaving temporary
  output, and its determinate progress is continuous and weighted across
  render, headroom, and final-write work. M4A export consumes that completed
  scaled Float32 temp WAV through a narrow AVFoundation boundary and writes
  192 kbps AAC for convenient sharing. WAV remains the preferred diagnostic
  and lossless-ish export path. Neither UI is a diagnostic comparison profile
  selector or exposes FT2 profile, isolation/stem, pattern/order range, PCM16,
  user-selectable gain/headroom, or comparison-report options.

Do not infer behavior changes from a comparison report alone. Use reports to
choose the smallest next implementation or diagnostic PR.

## Primary Reference Policy

For FT2-style linear XM comparisons, ft2-clone Linear is the preferred primary
reference when it can be exported locally with matching settings.

Record these reference settings in local notes or public-safe summaries:

- renderer name and version
- sample rate
- WAV format and bit depth
- Linear interpolation
- Linear frequency slides
- amplification and master volume
- volume ramping setting
- precise BPM setting
- whether individual-track/stem export was used

MikMod, OpenMPT/libopenmpt, Renoise, and other renderers are secondary
triangulation references. Their defaults can change duration, gain, ramping,
interpolation, and loop behavior, so do not mix reference families in one
conclusion unless the task is explicitly a settings experiment.

## Candidate Render Command

Write candidates and diagnostics outside the repository:

```bash
LOCAL_XM="path-to-untracked-local-module.xm"
ORDER_COUNT="module-song-length"

swift run -c release vtx_render_bounded_xm \
  --input "$LOCAL_XM" \
  --output /tmp/vtx-ft2-profile-candidate.wav \
  --diagnostics-json /tmp/vtx-ft2-profile-diagnostics.json \
  --order 0 \
  --order-count "$ORDER_COUNT" \
  --sample-rate 48000 \
  --until-song-end \
  --tail-seconds 3 \
  --window-rows 64 \
  --allow-long-render \
  --wav-format float32 \
  --mix-profile ft2
```

Use the module's effective song length for `ORDER_COUNT` when rendering a full
one-pass local comparison. Keep the resolved private module path and generated
diagnostics under `/tmp` or another ignored local path.

Performance comparisons must use Release builds unless the measurement is
explicitly about Debug behavior. Plain `swift run` builds Debug by default and
is not valid for render/export timing comparisons. For product-comparable local
render timing, prefer:

```bash
./scripts/bench-render.sh "$LOCAL_XM"
```

The helper uses `swift run -c release vtx_render_bounded_xm`, writes to `/tmp`
by default, prints the exact command, and reports elapsed wall-clock time. It
passes `--product-export-profile`, which expands to the app's shared 48 kHz
Float32 WAV, VTX mix, song-end, 3-second tail, 64-row window,
auto-headroom, and user-initiated long-render settings. The selected order range
must still cover the module song length for a whole-song comparison.
Generated WAVs, diagnostics, reports, and timing notes remain local artifacts
and must not be committed or named in public docs when they come from private
modules.

The equivalent direct product-profile invocation is:

```bash
swift run -c release vtx_render_bounded_xm \
  --input "$LOCAL_XM" \
  --output /tmp/vtx-product-export-profile.wav \
  --order 0 \
  --order-count "$ORDER_COUNT" \
  --product-export-profile
```

Explicit value options such as `--sample-rate`, `--tail-seconds`,
`--window-rows`, `--wav-format`, and `--mix-profile` override profile values
regardless of argument order. Existing duration-mode and gain-policy conflicts
still fail clearly. Without `--product-export-profile`, the render tool keeps
its separate diagnostic defaults: 44.1 kHz, PCM16, VTX mix, the conservative
frame clamp, no tail, no windowing, unity gain, and no long-render override.

For shorter bounded checks, constrain the render:

```bash
swift run -c release vtx_render_bounded_xm \
  --input "$LOCAL_XM" \
  --output /tmp/vtx-bounded-candidate.wav \
  --diagnostics-json /tmp/vtx-bounded-diagnostics.json \
  --order 10 \
  --order-count 1 \
  --rows 16 \
  --sample-rate 48000 \
  --wav-format float32 \
  --mix-profile ft2
```

The helper uses the existing parser, playback builder, and bounded offline C
mixer render/export path. It must not be treated as a parser bypass or an
alternate runtime backend.

## Float32 vs PCM16

Use `--wav-format float32` when:

- comparing against ft2-clone 32-bit float exports
- measuring overrange values before choosing headroom
- avoiding an implicit PCM16 clamp decision
- generating evidence for gain, scaling, or mix-profile work

Use the default PCM16 export when:

- doing a quick listening smoke check
- testing a tool that only accepts PCM WAV
- intentionally checking clipping/clamping behavior

PCM16 clamps encoded samples after export gain/headroom. Float32 writes IEEE
float WAV format code `3` and preserves overrange samples as stored.

Export gain controls are export-boundary policy only:

- `--gain N` applies an explicit linear multiplier.
- `--headroom-db N` applies a dB attenuation.
- `--auto-headroom` computes local export gain from rendered Float32 peak with
  a fixed safety margin.

These options do not change C mixer DSP, runtime playback, parser behavior, or
tracker UI behavior.

The app product WAV export uses the shared product export profile: VTX mix at
48 kHz, Float32 WAV, whole-song/song-end scope, a 3-second tail, 64-row windows,
auto-headroom, and user-initiated long-render permission. It avoids a second
full mixer render by writing an unscaled Float32 temp WAV during the only mixer
render, then applying the computed gain in a streamed Float32 post-process.
Unity-gain auto-headroom exports can safely skip that rewrite; output semantics
remain unchanged. Preparation/indexing remains indeterminate; once rendering
begins, app progress uses whole-export weights of 5% prepared, 80% rendering,
10% headroom, and 5% final writing. Cooperative cancellation checks occur
between preparation/indexing work, render-window calls, headroom chunks, and
before final replacement, without interrupting a C mixer render call. For
comparable tool renders, pass
`--product-export-profile` with a full-song order range, or use
`scripts/bench-render.sh`. Runtime UI playback keeps its separate runtime output
gain/headroom policy.

App M4A export reuses that exact WAV plan and completed auto-headroom-scaled
Float32 PCM temp output, then encodes it as fixed 192 kbps AAC in an MPEG-4
audio container. Its progress adds an encoding phase and retains cooperative
cancellation plus temporary-file cleanup. This convenience path does not
change WAV bytes, render PCM, product profile defaults, runtime playback, or C
mixer DSP.

App WAV export and the shared windowed offline render path also expose
developer-facing performance diagnostics in their result models. These measure
plan/traversal/timing work, per-window scheduling and C mixer render time,
temporary WAV write time, headroom post-process time, final replace time,
render window counts, frame counts, scheduled/carryover/reject counters, and
Swift-side estimates of sample payload uploads copied into C mixer storage.
Payload diagnostics include accepted C voice adds, copied bytes, per-window
and continuation uploads, duplicate sample identities, defensive versus
pre-sanitized bulk-copy counts, and shared-payload allocations, references, and
avoided per-voice copies. Production accumulated and streaming windowed renders,
including app WAV export and product-equivalent tool renders, retain one
render-session cache of C-owned payloads across windows. The defensive and
pre-sanitized per-voice copy modes remain explicit fallback/reference paths;
runtime and immediate/non-windowed rendering remain on copied payloads.
Byte-identical shared-versus-copied, accumulated-versus-streaming,
indexed-versus-scan, and app-versus-tool tests pin output, while continuation
shared-reference diagnostics cover window carryovers.
App export reports an indexing-render-windows preparation phase before the
first completed-window render update. Continuation replacement-ramp lookup is
pre-indexed by old event identity while preserving the prior last-matching-ramp
rule; existing index-build duration diagnostics include this preparation work.
The diagnostics are not shown in normal product UI and must not change PCM
output, C mixer DSP, runtime playback, parser behavior, or tracker UI
behavior. Use them to choose and validate narrow future render/export
performance PRs.

Each successful app export with performance instrumentation also provides a
typed `WAVExportPerformanceSummary` through its coordinator completion result.
The summary keeps raw metrics separate from its one-line formatter and covers
planning/adaptation, preparation/indexing, rendering, headroom post-process,
temporary-WAV write/final replace, windows, frames, accepted/rejected events,
carryovers/boundary drops, shared versus copied sample-payload costs,
auto-headroom gain, and unity-fast-path use. For an opt-in app log, launch with
`VTX_WAV_EXPORT_PERFORMANCE_SUMMARY=1`; the default is silent. The formatted
line is public-safe by construction and omits paths, filenames, titles, local
labels, and pointer addresses. It is diagnostic only and does not change WAV
bytes or normal completion UI.

The shared windowed offline render core now consumes pre-indexed event,
continuation, and update-candidate buckets to reduce repeated whole-plan
scheduling scans. Scan-reference, accumulated-vs-streaming, and app-vs-tool
parity tests pin PCM and final WAV bytes, while performance diagnostics report
index build duration, consumed buckets, and reduced-scan estimates. C mixer DSP
and runtime playback are unchanged.

## FT2 Mix Profile vs VTX Mix Profile

`vtx_render_bounded_xm` supports explicit mix profiles:

- `--mix-profile vtx` is the default project policy: current VTX panning and
  unity offline mix scale.
- `--mix-profile ft2` is the FT2-style reference policy used for ft2-clone
  Linear comparisons. It applies equal-power center panning and the ft2-clone
  Linear output scale inside the offline render block before WAV export gain.

Both profiles receive resolved sample-header panning through the shared event
plan: byte `0` maps to `-1`, `128` exactly to `0`, and `255` to `+1` with
monotonic piecewise interpolation. Existing downstream profile laws are unchanged.

Use `--mix-profile ft2` for FT2-style XM parity comparisons. Use
`--mix-profile vtx` when validating default VTX output behavior or checking
that a change did not alter the project profile.

Do not compare an FT2-profile candidate against a VTX-profile candidate without
labeling the report as a mix-profile experiment.

## Reference Renderers

For focused Fxx comparison, use
`tests/reference-xm/generated/fxx-timing.xm`, order 0, order count 1, 16 rows,
48 kHz stereo Float32, and the FT2 mix profile. In ft2-clone select Linear
interpolation, volume ramping on, amplification 10, master volume 256, and
**Precise BPM on**. Precise BPM retains fractional tick frames like VTX;
disabling it rounds each tick and can accumulate a separate quantization
difference at the `FF` tempo parameter. The one-pass VTX plan ends at frame 210461 before any tail.
Compare row/note boundaries as well as waveform metrics; Fxx changes both
command-row duration and all subsequent absolute event frames.
The reference rule follows ft2-clone's
[tick-zero speed/BPM handler](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L801-L814)
and [WAV tick scheduling](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_wav_renderer.c#L369-L381),
which reads tick duration after processing the row's commands.

For portamento scaling, use `portamento-scaling-linear.xm` (56 rows, 6.72 s)
and `portamento-scaling-amiga.xm` (16 rows, 1.92 s) from
`tests/reference-xm/generated/`. The [fixture row map](../tests/reference-xm/README.md)
identifies isolated cases. Render at 48000 Hz, stereo Float32, Linear (FT2)
interpolation, amplification 10x, master volume 256, volume ramping on, and
**Precise BPM off**. These fixtures use speed 6/BPM 125 throughout, so every
tick is exactly 960 frames and this setting introduces no rounding ambiguity.

Load each XM before checking Frequency Slides: **Linear** for the Linear
fixture, **Amiga** for the Amiga fixture. The
[XM loader reads header flag bit 0](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/modloaders/ft2_load_xm.c#L85)
and the [module loader selects that table](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_module_loader.c#L490).
The Frequency Slides buttons can override the loaded choice; Linear
interpolation does not require Linear frequency slides.

Build the canonical Debug app using `docs/testing.md`, then launch
`./build/Build/Products/Debug/VoodooTrackerX.app/Contents/MacOS/VoodooTrackerX`.
Open each fixture, play through its isolated cases, and compare with its
matching ft2-clone export. Automated period/plan/render checks do not establish
maintainer listening evidence.

For a bounded Linear candidate (use `amiga`, 16 rows and 92160 frames for the
other fixture):

```bash
swift run -c release vtx_render_bounded_xm \
  --input tests/reference-xm/generated/portamento-scaling-linear.xm \
  --output /tmp/vtx-portamento-linear.wav \
  --diagnostics-json /tmp/vtx-portamento-linear.json \
  --order 0 --order-count 1 --rows 56 --max-frames 322560 \
  --sample-rate 48000 --wav-format float32 --mix-profile ft2
```

Use the unified compare/correlate/coverage commands below with those outputs
and the corresponding reference. Compare 20 ms tick windows around command
rows. G30A uses reference-compatible Q16 steps in both modes; remaining
waveform residuals include onset and interpolation fraction/integer PCM rounding.
Exact period trajectories, normalized by four for VTX Amiga state, are the numeric scale authority; WAV residual alone is
not a reason to change pitch conversion or mixer DSP.

When ft2-clone is used as the primary reference, export outside the repository
and record the full profile. Prefer Float32 for direct comparison with VTX
Float32 candidates.

For shared vibrato semantics use `vibrato-semantics.xm`: order 0, one order,
46 rows, 264960 frames (5.52 seconds). Use **Linear Frequency Slides**, Linear
(FT2) interpolation, 48000 Hz Float32 stereo, amplification 10x, master volume
256, ramping on, and Precise BPM off. The
[fixture row map](../tests/reference-xm/README.md)
isolates memory, all waveform/reset aliases, instrument-only reset, and seeded
`6xy`. Compare exact tick periods first: C-4 `448` starts with
`4608, 4632, 4653, 4666, 4671` on ticks 1–5; the next `400` row holds 4671
through tick 0. Stepping is reference-compatible under G30A; onset, interpolation
rounding and gain ramps can still produce waveform residuals. This fixture does
not validate Amiga execution or `600` slide memory.

For Amiga vibrato use `amiga-vibrato.xm`: order 0, one order, 30 rows,
172800 frames (3.6 seconds). Use the same profile above with **Amiga Frequency
Slides**. Its sample finetune +8 gives C-4 period 1706; `448` ticks 1–5 yield
1706, 1730, 1751, 1764, 1769 before VTX's 4x mapping. A#7 at row 25 has base
119; row 27 tick 3 reaches period/step zero at frame 158400 and resumes at
159360. Compare exact tick periods and frames first; reference WAV residuals
include existing interpolation rounding and trigger/ramp differences.
The fixture README defines the public listening windows. Listening is a
separate maintainer gate and must not be inferred from automated comparison.

When `openmpt123` is installed locally, a simple full render can be useful for
secondary checks:

```bash
openmpt123 --samplerate 48000 \
  --render /tmp/openmpt-reference.wav \
  "$LOCAL_XM"
```

MikMod is also acceptable for secondary checks, but avoid its default playlist
mode with the WAV disk writer. Use one-pass mode when available:

```bash
mikmod -norc -q --playmode 0 --noloops \
  -d 2,file=/tmp/mikmod-reference.wav \
  -f 48000 \
  -o 16s \
  "$LOCAL_XM"
```

If a renderer cannot bound by order/row, record manual trimming, duration
bounds, silence padding, or offset workarounds in the local report.

## Compare WAVs

Use the unified smoke mode when you want default report paths under `/tmp`:

```bash
python3 -m tools.vtx_diag audio_compare smoke \
  --candidate /tmp/vtx-ft2-profile-candidate.wav \
  --reference /tmp/ft2-linear-reference.wav \
  --label local-linear-ft2-profile-smoke \
  --metadata "48000 Hz Float32, FT2 mix profile, reference settings recorded locally"
```

Use the unified compare mode for explicit JSON/Markdown paths:

```bash
python3 -m tools.vtx_diag audio_compare compare \
  --candidate /tmp/vtx-ft2-profile-candidate.wav \
  --reference /tmp/ft2-linear-reference.wav \
  --seconds 240 \
  --window-ms 100 \
  --top-windows 8 \
  --alignment-search-frames 256 \
  --json /tmp/vtx-audio-compare.json \
  --markdown /tmp/vtx-audio-compare.md
```

The legacy paths `scripts/audio-compare.py`,
`scripts/local-reference-compare-smoke.py`,
`scripts/stem-scaling-diagnostics.py`, and
`scripts/analyze-audio-discontinuities.py` remain executable compatibility
aliases with the same arguments and behavior. The authoritative implementation
for all four workflows is under `tools/vtx_diag/`.

The comparison script supports uncompressed PCM WAV input and IEEE Float32 WAV
input. It does not resample, normalize, downmix, upmix, or compensate for
renderer latency. Match sample rate, channel count, duration, and bounds before
interpreting sample-level metrics.

## Stem Checks

Use the unified stem mode for local stem-sum validation under `/tmp`:

```bash
python3 -m tools.vtx_diag audio_compare stems \
  --stem /tmp/reference-channel-01.wav \
  --stem /tmp/reference-channel-02.wav \
  --candidate-stem /tmp/candidate-channel-01.wav \
  --candidate-stem /tmp/candidate-channel-02.wav \
  --sum-output /tmp/reference-stem-sum.wav \
  --full-render /tmp/reference-full.wav \
  --focus-window 12.0:12.5 \
  --alignment-analysis-frames 12000 \
  --json /tmp/vtx-stem-diagnostics.json
```

Pass one `--candidate-stem` per `--stem` plus one or more
`--focus-window START:END` values. Ranking is by raw RMS difference inside each
focus window, and `--alignment-analysis-frames` bounds expensive local-shift
searches for long windows. Treat stem evidence as diagnostic until the relevant
stem sums are shown to reconstruct their full renders closely enough for the
conclusion being drawn. `scripts/stem-scaling-diagnostics.py` remains the
legacy compatibility path.

## Discontinuity Checks

Use the unified discontinuity mode to rank adjacent-sample jumps and optionally
correlate them with bounded-render diagnostics:

```bash
python3 -m tools.vtx_diag audio_compare discontinuities \
  --wav /tmp/vtx-ft2-profile-candidate.wav \
  --diagnostics-json /tmp/vtx-ft2-profile-diagnostics.json \
  --threshold 12000 \
  --correlation-frames 128 \
  --json /tmp/vtx-audio-discontinuities.json \
  --markdown /tmp/vtx-audio-discontinuities.md
```

The threshold is expressed in PCM16-equivalent units. Nearby diagnostic events
are triage evidence, not proof of a root cause.
`scripts/analyze-audio-discontinuities.py` remains the legacy compatibility
path.

## Correlate Worst Windows

When candidate diagnostics JSON is available, correlate comparison windows with
adapter/render events:

```bash
python3 -m tools.vtx_diag reference_triage correlate \
  --comparison-json /tmp/vtx-audio-compare.json \
  --diagnostics-json /tmp/vtx-ft2-profile-diagnostics.json \
  --output-markdown /tmp/vtx-audio-correlation.md \
  --label local-linear-ft2-profile \
  --metadata "public-safe summary; private settings kept locally"
```

For known timestamps, use focused windows instead of relying only on top
ranked comparison windows:

```bash
python3 -m tools.vtx_diag reference_triage focused-window \
  --diagnostics-json /tmp/vtx-ft2-profile-diagnostics.json \
  --window 75.5:75.7 \
  --format markdown \
  --output /tmp/vtx-focused-window.md
```

The package implementation is authoritative for both workflows. The legacy
paths `scripts/correlate-audio-comparison.py` and
`scripts/focused-window-voice-timeline.py` remain executable compatibility
wrappers with their existing arguments and output behavior.

Use these reports to classify the likely mismatch family: timing, traversal,
pitch/sample-step, gain/headroom, panning/stereo, envelope/fadeout, loop,
sample offset, retrigger, note cut/delay, unsupported effect, or unknown.
Candidate diagnostics JSON includes `lxx_set_envelope_position_effects` for
first-pass effect-column `Lxx` volume-envelope-position updates, including
applied/no-active/no-envelope status and requested/applied envelope positions.
It also reports volume-column `F0...FF` tone portamento through
`tone_portamento_effects` with `command_source: "volume_column"`,
`raw_volume_column`, applied/no-active/no-target/no-speed status, and scheduled
sample-step update counts.

## Runtime Capture Checks

Use runtime capture only when investigating host/runtime delivery. It is not
the first tool for FT2 reference comparison.

If runtime/offline mismatch is suspected:

1. Capture runtime CoreAudio output locally with
   `VTX_C_MIXER_RUNTIME_CAPTURE_PATH`.
2. Render an offline C mixer candidate at the runtime trace sample rate.
3. Compare runtime capture vs offline render with
   `python3 -m tools.vtx_diag audio_compare compare`.
4. Correlate with
   `python3 -m tools.vtx_diag runtime_trace correlate-window` only if the WAV
   comparison shows a real mismatch after bounds and gain are checked.

For G21 E9/Rxy retirement comparisons, use the exact same XM, start/bounds,
sample rate, mix profile and declared gain/headroom in actual CoreAudio capture
and offline rendering. Compare the original offline Float32 through the existing
PCM16 projection against the captured PCM16, without fitted gain, offset or
resampling; report extra callback frames separately. Whole and window renders
must preserve the same native 5 ms outgoing-generation retirement. The
[G21 contract](design/xm-reset-output-ramp.md#g21-offline-e9r-outgoing-source-retirement)
closes these bounded controls in both modes and rates.

For the two public C4 musical studies, use the registered Intel offline
reference and the exact signed words in the
[coordinate tables](design/xm-musical-study-pcm16-coordinates.md). The rules
cover Linear and loaded Amiga at 44.1 and 48 kHz under the
[accepted C4 profile and bounds](design/xm-reset-output-ramp.md#bounded-musical-study-numerical-difference).
Require exact agreement everywhere else in those captures. Keep exact
Float32, frame and source-state requirements in the comparisons that use them.
The original Linear 48 kHz executable regression keeps its own scope.

The two Fxx combined-evidence baselines also pin raw Float32 PCM separately for
arm64 and generic x86_64. An isolated replay of native
`vtx_c_mixer_output_value` multiply-add contraction reproduces all eight arm64 CI
digests exactly; event payloads, source history, window state, physical hashes and
non-retrigger evidence remain byte-exact. Only the final R93 tail differs:
28 interleaved samples at 44.1 kHz (first frame 25642, maximum
`7.450580596923828e-9`) and 18 at 48 kHz (first frame 27903, maximum
`3.725290298461914e-9`), entirely inside the respective 220/240-frame retirements.
Both complete renders quantize to identical PCM16. This Fxx witness uses the
architecture-specific hashes. The C4 PCM16 tables apply to the named musical studies.

Tested runtime CoreAudio captures have matched offline render behavior at the
render-core/output-capture level. Treat a new mismatch as a diagnostic lead,
not proof that playback semantics should change.

## Effect Coverage Summaries

For effect implementation work, read `docs/xm-effect-support.md` first. It is
the canonical support table.

Local coverage summaries can use:

```bash
python3 -m tools.vtx_diag effect_coverage summarize \
  /tmp/vtx-ft2-profile-diagnostics.json \
  --markdown /tmp/vtx-effect-coverage.md
```

The package command is authoritative.
`scripts/summarize-xm-effect-coverage.py` remains an executable compatibility
wrapper with the same arguments and output behavior. The summary command
consumes diagnostics; the separate
`vtx_render_bounded_xm --effect-coverage-json` option produces compact bounded
offline coverage input.

Keep generated reports local unless the maintainer explicitly requests a
public-safe committed report under `docs/reports/`.

## Interpreting Metrics

Useful `vtx_diag audio_compare compare` evidence includes:

- duration and frame-count deltas
- RMS and peak levels
- normalized RMS difference
- scalar gain-normalized RMS difference
- max absolute difference
- clipping or overrange counts
- stereo-as-is, mono, left, right, and side-channel comparisons
- normalized correlation
- worst mismatch windows
- optional local alignment search results

Lower numeric difference is not automatically more correct tracker behavior.
Check whether the candidate/reference settings match before choosing work.

## Report Placement

Use these locations:

- `/tmp` for local WAVs, JSON, Markdown, traces, screenshots, logs, and filled
  findings reports.
- `docs/templates/local-audio-comparison-findings.md` as the blank report
  template.
- `docs/reports/` only for public-safe long reports explicitly requested by
  the maintainer.
- `docs/reports/audio-comparison-history.md` for archived historical context.

Do not append long investigation reports to `docs/audio-comparison.md`,
`docs/roadmap.md` or `docs/playback-trace.md`.

## Private Artifact Rules

- Never commit private/local modules.
- Never commit generated WAVs, diagnostics JSON, comparison Markdown, traces,
  screenshots, logs, or listening notes.
- Never publish private filenames, local absolute paths, or machine-specific
  notes.
- Use anonymized labels only when examples are necessary.
- Keep local corpus label maps outside the repository.
- Before committing, run `git status --short` and stage only intended docs or
  source changes.

## Manual Verification For This Workflow

Before a comparison PR or report:

- confirm candidate/reference sample rate, channels, bounds, and profile
- inspect candidate export peak/overrange/clipping diagnostics
- run `python3 -m tools.vtx_diag audio_compare compare` on existing WAVs
- correlate worst windows when diagnostics JSON exists
- confirm generated artifacts are outside git
- confirm no playback, parser, tracker viewport, or runtime backend behavior
  changed unless that was the explicit PR scope
