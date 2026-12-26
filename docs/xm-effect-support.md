# XM Effect Support

This page tracks public XM effect support for VoodooTracker X. It is a
maintainer reference, not a promise of FastTracker 2 bit-perfect playback.

This page owns concise command-family support. The
[closure matrix](ft2-xm-closure-matrix.md) owns unresolved gaps, evidence and
dependencies; [the roadmap](roadmap.md) owns milestone sequencing. The target
is original FT2/XM, including loaded Linear and the specified Amiga paths.
Editable-copy admission remains a separate [ADR 014](decisions/014-loaded-xm-editable-copy-planning.md)
contract; support labels neither change it nor make loaded sources editable.

Reference hierarchy:

1. Current VTX source/tests establish current runtime/offline behavior.
2. Pinned [ft2-clone replayer](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c)
   and matched reference renders establish the chosen FT2 behavior.
3. [MilkyTracker terminology](https://milkytracker.org/docs/manual/MilkyTracker.html)
   and [OpenMPT's reference](https://wiki.openmpt.org/Manual:_Effect_Reference#XM_Effect_Commands)
   triangulate it. Their extension behavior and generic descriptions do not
   redefine the FT2 target; disagreements are stated below.

The GPL reference is consulted for behavior/control flow only. Its source,
comments, tables, constants, fixtures and implementation structure are not
incorporated into MIT VTX.

## Independent status dimensions

| Dimension | Labels and meaning |
| --- | --- |
| Support | **Implemented**: the family exists in the default CoreAudio C-mixer runtime and bounded offline path. **Deferred**: an FT2 family has no implementation there yet. **FT2-inert**: the chosen FT2 dispatch intentionally does nothing. **Extension**: outside original FT2/XM v1. **Classification-only**: diagnostic unknown/unused byte, with no inferred playback behavior. |
| FT2 closure | **Closed**: evidence closes the stated bounded behavior only. **Partial**: a foundation exists, with unresolved interactions, memory or mode coverage. **Known difference**: a verified or explicitly retained mismatch. **Needs characterization**: the remaining reference behavior is not fully pinned. **Open**: a confirmed required behavior is absent. **Outside v1**: an extension/unknown is outside the chosen target. |
| FT2 memory | **None**: no parameter replay. **Own**: family-local memory, including independent directional or nibble state as specified. **Shared**: named families consume common state. **Special**: persistent control/loop state or special zero-form dispatch, rather than ordinary whole-command replay. **Not applicable**: outside the FT2 command target. This describes the reference obligation; notes say what VTX implements or lacks. |
| VTX pitch mode | **Linear**, **Amiga**, or **Both** identify implemented frequency-dependent paths. **Not applicable** means frequency-independent/inert behavior or no implemented pitch path; notes identify any missing Linear/Amiga target. It never grants support by itself. |

**Implemented + Partial** is valid. **Closed** does not assert complete audible
parity or close a neighboring family. FT2-inert no-op behavior is compatible
with this target, even where legacy diagnostics call the byte deferred.
Legacy diagnostic reason strings are historical VTX outcomes, not FT2 semantic
authority. E90 now reports applied, no-route or NOTE_OFF-suppressed dispatch.

## Effect Column Commands

Start here for what each command does. A Closed status covers its named bounded contract, not universal reference PCM or the Release gates. Shared-setting explanations and optional exact rules are in [more about effect commands](#more-about-effect-commands) and the linked technical sections. Shared warm-envelope, selected-order and output-tail obligations remain in the [closure inventory](ft2-xm-closure-matrix.md#open-and-retained-difference-inventory).

**Tracker labels.** The [effect field](tracker-behavior-spec.md#effect-column-display)
projects the raw command family and parameter. `X1x` and `X2x` implement
extra-fine portamento. Other parameters on raw byte `21` display under `X`,
including unsupported extension forms such as `X50`. The table below governs
playback support.

**Cold live entry and user Loop.** Normal Play resolves the selected cold
order/row before preparation. Explicit user-pattern Loop carries executed state
and source births through bounded native batches under the closed
[#516 contract](design/user-pattern-loop-continuation.md). G38B owns the
current-pattern and implicit row-0 policy. Broader resource and release gates
remain open.

**Tuning:** Linear and Amiga are the two XM tuning systems; they affect how notes and pitch slides are tuned.

| Command | Name | Support | FT2 closure | FT2 memory | VTX pitch mode | What it does / remaining boundary |
| --- | --- | --- | --- | --- | --- | --- |
| `0xy` | Arpeggio | Implemented | Partial | None; `000` is inert | Both | Rapidly alternates between the played note and two higher notes, creating a chord-like effect on one channel. Standard cycling works in Linear and Amiga tuning modes; remaining compatibility questions are tracked separately. |
| `1xx` | Portamento up | Implemented | Partial | Remembers an executed upward amount; `100` reuses it | Both | Slides the pitch upward on successive ticks. Standard slides and remembered-amount replay work in both tuning modes; wider combined compatibility remains incomplete. |
| `2xx` | Portamento down | Implemented | Partial | Remembers an executed downward amount; `200` reuses it | Both | Slides the pitch downward on successive ticks. Standard slides and remembered-amount replay work in both tuning modes; wider combined compatibility remains incomplete. |
| `3xx` | Tone portamento | Implemented | Partial | Target/speed shared with `5xy` and volume `Fx`; `300` reuses them | Both | Slides toward the new note without restarting the sample. The tested target, direction and remembered-speed behavior works in both tuning modes; wider combinations remain under review. |
| `4xy` | Vibrato | Implemented | Closed | Speed/depth remembered separately; shared with `6xy` and volume vibrato | Both | Wavers pitch around the note using the chosen speed, depth and waveform. The closed contract covers bounded in-song modulation; whole-runtime tails remain separate. |
| `5xy` | Tone portamento + volume slide | Implemented | Partial | Shared tone target/speed and `Axy`/`5xy`/`6xy` volume amount | Both | Slides toward a note without restarting it while also changing volume. The tested pitch/volume combinations and remembered settings work in both tuning modes; wider combined compatibility remains incomplete. |
| `6xy` | Vibrato + volume slide | Implemented | Closed | Shared vibrato settings and `Axy`/`5xy`/`6xy` volume amount | Both | Combines vibrato with a volume slide, keeping the current sample running. Bounded in-song ordering and zero-amount restoration are verified. |
| `7xy` | Tremolo | Implemented | Closed | Remembers speed and depth separately | Not applicable | Pulses the current note’s volume without changing its stored base volume. Bounded shared-modulation and reset behavior are verified. |
| `8xx` | Set panning | Implemented | Closed | None | Not applicable | Places the sound between left and right. The FT2 comparison profile uses the verified reference pan law; VTX keeps its documented linear-pan default ([scope](ft2-xm-closure-matrix.md#g40-bounded-opt-in-ft2-static-pan-law)). |
| `9xx` | Sample offset | Implemented | Closed | Remembers the offset; `900` reuses it | Not applicable | Starts a sample partway through in 256 decoded-frame units. Bounded loop/end, completion and retrigger composition is verified; historical-input and release limits remain explicit ([integrated G41 proof](ft2-xm-closure-matrix.md#g41-integrated-sample-lifecycle)). |
| `Axy` | Volume slide | Implemented | Closed | Volume amount shared with `5xy`/`6xy`; unseeded `A00` restores output | Not applicable | Gradually raises or lowers note volume on later ticks. A row with no later ticks does not seed or apply the slide. |
| `Bxx` | Position jump | Implemented | Closed | None | Not applicable | Jumps to another song order, including valid authored cycles with user Loop off. Live preparation stays bounded; analysis/offline keep finite guards and cyclic SONG TIME stays `--:--`. |
| `Cxx` | Set volume | Implemented | Closed | None | Not applicable | Sets the note’s channel volume immediately, within the tracker volume range. Sample-header volume supplies the default rather than a second multiplier. |
| `Dxx` | Pattern break | Implemented | Closed | None | Not applicable | Ends this pattern and continues at the chosen row of the next order. Decimal/short-pattern behavior is verified; unusual values follow the documented [safe traversal policy](#bounded-g38b-pattern-local-loop-and-traversal-policy). |
| `E0x` | Inert in FT2 XM | FT2-inert | Closed | None | Not applicable | Does nothing in the chosen FT2 XM target. It does not enable a MOD hardware filter. |
| `E1x` | Fine portamento up | Implemented | Known difference | Remembers the fine-up amount; `E10` reuses it | Both | Raises pitch once at row entry. Known difference — intentionally not emulated: zero fine-up does not invent a dummy pitch on an uninitialized silent channel. |
| `E2x` | Fine portamento down | Implemented | Closed | Remembers the fine-down amount; `E20` reuses it | Both | Lowers pitch once at row entry. Its remembered amount is independent of fine-up and extra-fine slides. |
| `E3x` | Glissando control | Implemented | Closed | Persistent glissando setting; zero off, nonzero on | Both | Makes tone slides step through tuned notes while preserving the underlying continuous slide. Ordinary in-song tone output is the bounded closed contract. |
| `E4x` | Vibrato control | Implemented | Closed | Persistent vibrato waveform/reset setting | Not applicable | Chooses the vibrato waveform and whether a new note restarts its cycle. |
| `E5x` | Set finetune | Implemented | Partial | None; without a note it is inert | Both | Changes the tuning used by a note triggered on this row. The tested same-note tuning changes work in both modes; a no-note command is inert and wider trigger compatibility remains unqualified. |
| `E6x` | Pattern loop | Implemented | Partial | Pattern-local loop start and repeat counter per channel | Not applicable | Repeats part of the current pattern, using row 0 when its channel has no applicable E60 marker. Cold live entry and explicit user Loop use executed state under the closed [#516 contract](design/user-pattern-loop-continuation.md). VTX intentionally keeps numeric anchors and counters local to each pattern. |
| `E7x` | Tremolo control | Implemented | Closed | Persistent tremolo waveform/reset setting, separate from vibrato | Not applicable | Chooses the tremolo waveform and whether a new note restarts its cycle. The verified ramp follows FT2’s shared-phase quirk. |
| `E8x` | Inert in FT2 XM | FT2-inert | Closed | None | Not applicable | Does nothing in FT2 XM. Use `8xx` for panning; the audible E8 alias is outside this target. |
| `E9x` | Retrigger note | Implemented | Closed | No ordinary interval replay; `E90` has separate row-entry behavior | Not applicable | Restarts the current sample at eligible local tick phases; `E90` restarts on row entry. Bounded in-song offset/completion and held/delayed/released composition is verified; post-song tails remain separate ([scope](ft2-xm-closure-matrix.md#g41-integrated-sample-lifecycle)). |
| `EAx` | Fine volume slide up | Implemented | Closed | Remembers the fine-up volume amount; `EA0` reuses it | Not applicable | Raises note volume once at row entry. A cold zero amount restores held output without inventing remembered history. |
| `EBx` | Fine volume slide down | Implemented | Closed | Remembers the fine-down volume amount; `EB0` reuses it | Not applicable | Lowers note volume once at row entry. Upward/downward memories are independent. |
| `ECx` | Note cut | Implemented | Closed | None | Linear + Amiga | Cuts note volume on the chosen tick. The sample keeps advancing, so a later volume command can reveal it again. |
| `EDx` | Note delay | Implemented | Partial | None | Not applicable | Delays starting a note until a later tick of this row, restoring its mapped sample defaults then. Unusual note-off plus delay/held-row precedence still needs characterization. |
| `EEx` | Pattern delay | Implemented | Closed | None | Not applicable | Holds the row longer while tick effects keep running. Ordinary timing and bounded jump/break/loop combinations are verified. |
| `EFx` | Inert in FT2 XM | FT2-inert | Closed | None | Not applicable | Does nothing in FT2 XM. Destructive MOD funk/invert-loop and XM macro hacks are not enabled. |
| `Fxx` (parameter `01`–`1F` / `20`–`FF`) | Speed / BPM | Implemented | Closed | None | Not applicable | Changes ticks per row or tempo immediately on this row. The last speed and last tempo commands win independently. `F20` is a valid tempo. |
| `F00` | Safe zero-speed policy | Implemented | Known difference | None | Not applicable | Intentional timing no-op: preserves positive speed/BPM and nonzero channel writers; bounded policy CLOSED. See [the accepted policy](#intentional-f00-safe-zero-speed-policy). |
| `Gxx` | Global volume | Implemented | Closed | None | Not applicable | Sets the whole song’s volume. Notes and held output observe the change in channel execution order. |
| `Hxy` / `H00` | Global volume slide | Implemented | Known difference | Remembers one global-slide amount; unseeded `H00` is a no-op | Not applicable | Gradually changes the whole song’s volume. Known difference — intentionally not emulated: `H00` without previous slide history leaves volume alone where FT2 can make a small volume change. |
| `Kxx` | Key off | Implemented | Partial | None | Not applicable | Releases the note on a chosen tick so its envelope/fadeout can continue. Unusual delayed/held-row release combinations and full tail qualification remain open. |
| `Lxx` | Set envelope position | Implemented | Partial | None | Not applicable | Moves the instrument’s volume/pan envelopes to a selected position. Warm reset is Closed through #564; the accepted [before-first volume seek policy](design/xm-reset-output-ramp.md#intentional-before-first-volume-lxx) holds the first value and reaches its authored point and slope. Codification closed through #565, and the separate [logical pan release policy](design/xm-reset-output-ramp.md#intentional-logical-pan-sustain-release) closed through #563. Broader output qualification remains open. The [merged cold and volume-loop slices](ft2-xm-closure-matrix.md#volume-envelope-closure-and-release-boundary) are Closed. |
| `Pxy` | Panning slide | Implemented | Closed | Remembers its own amount; `P00` reuses it | Not applicable | Slides sound left or right on later ticks. Stored-pan movement and writer order are verified; shared pan-envelope differences remain separate. |
| `Rxy` | Multi retrigger | Implemented | Known difference | Repeat interval and volume-change setting remembered separately | Not applicable | Repeats the current note at a chosen interval and can change its volume on each repeat. Known difference — intentionally not emulated: FT2 changes a silent volume value before any note exists; VTX does not. |
| `Txy` | Tremor | Implemented | Closed | Remembers its own on/off timing; `T00` reuses it | Not applicable | Alternates the note between audible and muted intervals without changing base volume or restarting the sample. |
| `X1x` / `X2x` | Extra fine portamento | Implemented | Known difference | Remembers independent extra-fine up/down amounts | Both | Makes a very small one-time pitch slide up or down. Known difference — intentionally not emulated: a zero upward slide does not create a dummy pitch on an uninitialized silent channel. |
| `X5x`, `X6x`, `X9x`, `XAx`, `Yxy`, `Zxx` | OpenMPT / ModPlug commands | Extension | Outside v1 | Not applicable | Not applicable | These OpenMPT/ModPlug extensions have no runtime/offline playback support in the chosen FT2 XM target. |
| `Vxx`, `Wxx` | High-byte diagnostic unknowns | Classification-only | Outside v1 | None in pinned FT2 | Not applicable | Unused/dummy high-byte commands remain diagnostic-only. Seeing one does not establish an audible FT2 effect. |

## Volume Column Commands

These commands occupy the volume column. Their zero-amount behavior does not borrow effect-column slide memory just because the names resemble it. See [more about the volume column](#more-about-the-volume-column) for shared settings and optional exact rules.

| Command family | Support | FT2 closure | FT2 memory | VTX pitch mode | What it does / remaining boundary |
| --- | --- | --- | --- | --- | --- |
| Set volume (`10...50`) | Implemented | Closed | None | Not applicable | Sets note volume immediately; the sample header supplies its default rather than another gain multiplier. |
| Volume slide down/up (`60...7F`) | Implemented | Closed | None | Not applicable | Lowers or raises volume on later ticks. Zero amounts restore output from base volume without borrowing effect-column parameter memory. |
| Fine volume slide down/up (`80...9F`) | Implemented | Partial | None | Not applicable | Makes a one-time volume change at row entry. Shared warm reset follows the accepted #564 policy; broader host/offline-tail qualification remains open. |
| Vibrato speed (`A0...AF`) | Implemented | Closed | Shared vibrato speed with `4xy`/`6xy`; zero keeps it | Both | Sets vibrato speed without itself applying vibrato or advancing its cycle. |
| Vibrato depth (`B0...BF`) | Implemented | Closed | Shared vibrato depth with `4xy`/`6xy`; zero keeps it | Both | Sets vibrato depth and applies vibrato on later ticks, before a same-tick effect-column modulation command. |
| Set panning (`C0...CF`) | Implemented | Closed | None | Not applicable | Sets a left/right pan position at row entry. Exact stored positions and the bounded opt-in FT2 pan law are verified. |
| Panning slide left/right (`D0...EF`) | Implemented | Closed | No replay; left-zero and right-zero differ | Not applicable | Slides sound left or right on later ticks. Left zero forces the stored pan fully left; right zero preserves it. |
| Tone portamento (`F0...FF`) | Implemented | Partial | Shared tone speed with `3xx`; `F0` keeps it | Both | Slides toward the selected note without restarting the sample. The tested tone-slide and remembered-speed behavior works in both tuning modes; wider combined compatibility remains incomplete. |
| Unsupported / unknown bytes | Classification-only | Outside v1 | Not applicable | Not applicable | Unknown/unsupported bytes are diagnostic-only and grant no playback behavior. |

## Technical evidence and compatibility boundaries

The main tables are the reader-facing reference. The subordinate sections retain exact arithmetic, reset/writer chronology and original proof; older measurement stages do not override merged acceptance or current Release obligations.

<a id="command-evidence-ledger"></a>
### More about effect commands

Some commands remember settings from earlier rows. A zero parameter can reuse a setting, but that is not a universal rule: `100` repeats an upward-slide amount only after a slide has actually run, while `000` does nothing.

Commands can share only part of a setting. For example, `5xy` uses tone-slide settings from `3xx` and volume-slide settings shared with `Axy`/`6xy`; `Rxy` remembers its repeat interval and volume-change setting separately. Changing pitch with a tone slide does not restart the sample.

Instrument defaults, ongoing notes and envelopes also interact. A cut can silence a sample that keeps playing, and a later volume command can reveal it again. The main table states the supported behavior and the important remaining differences; the exact arithmetic and verification references are optional below.

<details>
<summary>Exact effect-command rules and verification references</summary>

| Technical command | Exact behavior and verification notes |
| --- | --- |
| `0xy` | Recorded scope: G25/G26 in-range contracts closed. Ordinary tick zero is base; pure Bx held-output entry follows G32A-0R below. Later ticks select `[base,x,y][(effectiveSpeed - tick) % 3]` using effective same-row Fxx speed. Source/cursor and arithmetic are preserved; G30A supplies quantization/step conversion. G30B inverse projection gives B-7 `037` periods 1540/1540. Amiga phases resolve through the existing quantized note/finetune lookup, with relative-note metadata. G30B owns bounded Amiga extremes; step conversion is G30A. Reference memory: None; `000` inert. |
| `1xx` | Recorded scope: G27 in-range Amiga contract closed. Linear `4 * xx`, Amiga `16 * xx` subtraction per nonzero tick through the shared native-word arithmetic and G30A conversion. Corrected generic memory admission requires an executed nonzero tick; speed 1 neither seeds nor replaces history. Combined G30 closes the native minimum 1 (Amiga VTX 4), including the owned cold-100 signed-negative clamp without memory provenance. Reference memory: Own; `100` supported. |
| `2xx` | Linear `4 * xx`, Amiga `16 * xx` in VTX's 4x representation. Same memory admission rule as `1xx`; speed 1 neither seeds nor replaces it. G30B closes the distinct signed-threshold boundary below. Reference memory: Own; `200` supported. |
| `3xx` | No retrigger, target-clamped nonzero ticks and Amiga quantized targets are established. Targets, speed and period direction are independent channel state. Explicit 3xx/5xy/Fx target admission latches direction; equality installs none. Ordinary source/pitch changes retain it; 300/500/F0 consumes it. An executed clamp leaves higher-period direction, including a crossed-target clamp at implicit zero speed without memory provenance. G30B closes bounded extremes below; G36 closes bounded glissando output separately. Reference memory: Shared with volume-column `Fx`; `300` target/speed supported. |
| `4xy` | Recorded scope: bounded G39 in-song. Integer modulation, initially-zero memory, `400`/zero-nibble replay, Amiga wrap/zero-step hold and G10 shared volume-column dispatch are closed. Bounded G39B native-word Linear output and the six-family G39 in-song interactions are closed; reference and full-tail exclusions remain explicit. Reference memory: Shared with `6xy` and volume-column vibrato; independent speed/depth nibbles. |
| `5xy` | Recorded scope: G28 Amiga composition closed. Amiga reuses 3xx progression plus the existing shared volume writer, including independent cold 500 execution and whole-byte replay. Same-cell ownership selects retained/empty defaults or cold initialization before explicit writers. Fxx/speed-1, exact routes and source/cursor carry are pinned. Combined G30 closes bounded extremes below; broader parent limitations remain separate. Reference memory: Shared `3xx` target/speed and `Axy`/`5xy`/`6xy` slide byte. |
| `6xy` | Recorded scope: bounded G39 in-song. Vibrato then slide on ticks `1..<speed`; no tick-zero/speed-1 slide. Unseeded `600` restores base to output with zero amount and publishes against the held source target even when local values are unchanged. Timing/memory/local publication and bounded G39 in-song composition are closed. Reference memory: Shared `4xy` vibrato and `Axy`/`5xy`/`6xy` slide byte; `600` supported. |
| `7xy` | Recorded scope: bounded G39 in-song. `700`, `70y`, `7x0`, integer nonzero-tick output modulation and empty-row phase/output carry are closed. G39A consumes canonical vibrato phase per invocation, including Bx history and same-row crossings, without changing G10 pitch requests or output cadence. Bounded G39 integration and G39B Linear output are closed and G01 removes duplicate header scaling. Reference memory: Own; independent initially-zero speed/depth nibbles. |
| `8xx` | Merged [PR #533](https://github.com/syncomm/voodootrackerx/pull/533) closes bounded G40: exact tick-zero byte/precedence and opt-in byte-indexed Q16 coefficients at scale 0.3125. VTX linear/unity defaults remain intentional; [G06/G07 and tail exclusions](ft2-xm-closure-matrix.md#g40-bounded-opt-in-ft2-static-pan-law) remain. Reference memory: None. |
| `9xx` | Merged G41B pins 256 decoded frames per unit, channel memory, canonical-empty memory commitment and G03 refused-source retirement. Bounded G41C is CLOSED for shared endpoint/continuation geometry; [evidence](ft2-xm-closure-matrix.md#g41-bounded-offset-admission-and-shared-ping-pong-geometry) retains historical-input and integration limits. Reference memory: Own; `900` supported. |
| `Axy` | Recorded scope: G14 cold restoration and seeded replay. Nonzero-tick slides and cold base-to-output restoration use causal local publication. Speed 1 is inert; tremolo/E7 state and real seeded provenance are preserved. Broader output interactions remain separate. Reference memory: Shared with `5xy`/`6xy`; cold `A00` executes implicit zero without seeding. |
| `Bxx` | Recorded scope: bounded G38 plus authored live continuation. G38A ordered pending-row writes/EE holds and G38B visible invalid targets remain. Valid authored cycles continue through bounded native successors with user Loop off, preserving executed musical state. Full analysis/offline and duration retain finite cycle guards; cyclic SONG TIME is `--:--`. Header restart and clone security fixes remain separate. Reference memory: None. |
| `Cxx` | Bounded tick-zero channel-volume state/clamp is supported; audible header/gain/ramp obligations remain separate. Reference memory: None. |
| `Dxx` | Recorded scope: bounded G38. Ordered BCD D00...D63/short-pattern fallback is FT2-qualified. G38B retains diagnosed non-BCD row 0 and existing decimal D64...D99 long-target/short-clamp behavior as explicit non-parity scope. Reference memory: None. |
| `E0x` | Dummy dispatch. VTX's no-op needs no audible XM filter; MOD hardware-filter semantics are a separate target. Reference memory: None. |
| `E1x` | Recorded scope: G17 Linear / G29 in-range Amiga. Tick-zero Linear `4 * x` / Amiga `16 * x`; same-cell folding and independent replay. Cold forms restore meaningful held pitch without provenance; ineligible publications are suppressed. G30B supplies native-word clamps below. Reference memory: Own per-channel up amount; seeded `E10` supported. |
| `E2x` | Recorded scope: G17 Linear / G29 in-range Amiga. Same bounded timing/restoration as E1 with independent downward memory and positive deltas. Ordinary source changes preserve tone target/direction/speed. Combined G30 closes bounded native-word extremes below. Reference memory: Own per-channel down amount; seeded `E20` supported. |
| `E3x` | Recorded scope: bounded G36 parent. Actual 3xx/300, 5xy and volume Fx output uses the bounded note/finetune grid after continuous movement and target clamp. Internal period, target, direction, speed and source cursor remain independent; the control alone publishes no pitch. G32 composes after projected output. Bounded in-song modulation is closed under G39. Reference memory: Special; E30 off, E31...E3F on; persistent per-channel state. |
| `E4x` | All 16 controls: sine/ramp/square/square; bit 2 suppresses phase reset; bit 3 ignored. Bounded control contract only. Reference memory: Special; persistent control for `4xy`/`6xy`. |
| `E5x` | Recorded scope: G29 in-range Amiga trigger closed. Ordinary exact mapped note trigger uses `16 * nibble - 128` instead of header finetune, preserving relative note, defaults/reset and latent tone target/direction/speed. No-note E5 does not retune current/later sources. Amiga reports inert; the Linear legacy no-note diagnostic is unchanged. G30B supplies ordinary admission below. Reference memory: None; no-note form inert. |
| `E6x` | Recorded scope: bounded G38 closed. G37A initial-state and G38A ordered pending-row foundations remain closed. G38B uses this pattern's executed E60 or implicit row 0, independent counters and natural row-0 entry, intentionally excluding FT2 leakage. The closed [#516 contract](design/user-pattern-loop-continuation.md) covers bounded live cold entry. Reference memory: Special; pattern-local channel anchor/counter. |
| `E7x` | All nibble aliases and phase-reset suppression are supported; ramp retains FT2's vibrato-phase sign quirk. Bounded `7xy` in-song audio is closed under G39. Reference memory: Special; persistent control independent of E4. |
| `E8x` | Dummy dispatch; current no-op matches. OpenMPT's audible panning alias is outside FT2 v1; use supported `8xx`. Reference memory: None. |
| `E9x` | G19 `E90` row-entry routing/carry/reset is closed. E91...E9F retain existing nonzero-tick resets and offsets. Onset/ramp parity and `Rxy` are separate. Reference memory: Special; no ordinary interval replay. |
| `EAx` | Recorded scope: G16 directional replay and cold publication. Tick-zero +x, clamped to 64; seeded EA0 replays up memory. Cold EA0 restores base to output and publishes against the held target without seeding memory. Independent of EB/A/5/6 and volume-column 8x/9x. Reference memory: Own per-channel fine-up amount. |
| `EBx` | Recorded scope: G16 directional replay and cold publication. Tick-zero -x, clamped to 0; seeded EB0 replays down memory. Cold EB0 restores base to output and publishes against the held target without seeding memory. Independent of EA/A/5/6 and volume-column 8x/9x. Reference memory: Own per-channel fine-down amount. |
| `ECx` | Recorded scope: bounded. At actual tick x, zero base/output and publish a 5 ms final-output target without retiring the source, releasing its key or resetting its cursor/pitch. Later Cxx reveals progressed PCM. EC0/EC3, effective Fxx speeds, both rates, newborn/silent routes and runtime/offline/windows are covered by G04. Internal hard stop and G02/G03/G05 remain separate. Reference memory: None. |
| `EDx` | Ordinary delayed notes remain supported. G23 retained-note instrument-only ED1...EDF dispatch is closed: row-entry owner, delayed exact route/default/reset and one cursor-zero generation per eligible dispatch. Instrument-only ED0 resets without restarting on fresh entry; G35 held local-zero dispatch restarts the retained note. Out-of-row retains owner only. G24 bounded release/default precedence is closed below. Reference memory: None. |
| `EEx` | Recorded scope: bounded G35 ordinary timing. Last-channel x holds (x+1)*S actual ticks at effective same-row Fxx speed/BPM; EE0 cancels an earlier delay. One fresh entry, then nonzero dispatch on every elapsed tick including wrapped zero. Bounded local EEx+B/D/E6 precedence is implemented under G38A; G38B closes the bounded pattern-local/safety policy. Reference memory: None. |
| `EFx` | Dummy dispatch; no destructive MOD invert-loop/funk behavior. OpenMPT XM macro hacks are outside FT2 v1. Reference memory: None. |
| `Fxx`, parameters `01...1F` / `20...FF` | Nonzero command-row tick-zero timing is closed. `F20` is valid XM BPM 32. Last speed and last BPM each win in left-to-right channel order. Reference memory: None. |
| `F00` | Intentional safe timing no-op; no Stop, pause, zero-duration row or implicit F01. Raw content and nonzero Fxx channel order remain intact. [Bounded policy](#intentional-f00-safe-zero-speed-policy) CLOSED; reference zero-state traversal is deliberately not reproduced. Reference memory: None. |
| `Gxx` | Recorded scope: channel-turn birth/held-target delivery. One clamped `0...64` global; fresh notes observe their channel turn, including same-cell Gxx. Later writers do not backfill earlier targets. Real later publications refresh from held gain even when calculated gain was unchanged; whole/window/runtime share source-generation order. Generic ramps, onset and broader mix parity remain separate. Reference memory: None. |
| `Hxy` / `H00` | Recorded scope: G12 timing / G13 memory; retained cold artifact difference. Nonzero ticks `1..<effectiveSpeed`, upper nibble wins, clamp `0...64`. F01 neither seeds nor replaces memory. Seeded H00 uses G12 ascending channel turns and held targets against one song-global volume; later writers do not revise earlier targets. FT2's cold zero-memory target-refresh artifact is intentionally not emulated. Reference memory: Independent channel-local whole byte; cold `H00` is a true no-op. |
| `Kxx` | G24 bounded precedence closed: raw K00 suppresses ordinary starts and owns note97+K00 once; release → cached restore → column/Cxx/8xx writers. Literal K00 does not repeat on held zero. Nonzero Kxx uses low five bits after column writers, except K20/K40/K60/K80/KA0/KC0/KE0, which remain inert on fresh and held phases under [intentional Policy A](design/xm-volume-ownership.md#intentional-masked-zero-kxx-and-raw-k00-held-policy). Out-of-speed omits release. Cold key/fadeout carry and once-per-tick finalization preserve source/cache ownership. Both-rate canonical-host delivery and startup attribution passed. The C4 candidate met the registered 1 s First Play API median gate. Reference memory: None. |
| `Lxx` | Recorded scope: bounded volume loop/end CLOSED by PR #538. Volume exact-end wrap and past-end traversal use the qualified command tick under the [bounded contract](design/xm-reset-output-ramp.md#volume-lxx-loopend-positioning). Its specific performance exception does not transfer. G07 pan positioning stays closed under the sounding instrument's raw volume-sustain flag, including disabled volume envelopes and silent clocks. Warm reset is Closed through #564; [before-first volume seek](design/xm-reset-output-ramp.md#intentional-before-first-volume-lxx) intentionally holds the first value and reaches the authored point and slope. Its codification closed through #565. [Logical pan release](design/xm-reset-output-ramp.md#intentional-logical-pan-sustain-release) has its separate intentional policy and acceptance. The #539 cold slice is Closed; volume Q8 follows G31 and static pan law follows G40. Reference memory: None. |
| `Pxy` | Recorded scope: bounded G33 contract. G33: high nibble selects rightward movement, otherwise low nibble selects leftward; clamp stored pan to 0...255. P00 replays the channel byte; speed 1 neither seeds nor replaces it. Column slides precede P, then the existing G06/G07 projection and single final-output authority consume the result. Pan-only commands retain held scalar gain. Accepted [PR #514](https://github.com/syncomm/voodootrackerx/pull/514) closes the bounded contract. Cold initialization, G40 and pan-clock quirks remain separate. See [the bounded contract](design/xm-volume-ownership.md#g33-effect-column-panning-slide). Reference memory: Own whole byte; admitted only on executed nonzero ticks. |
| `Rxy` | Recorded scope: G20 memory / G21 counter and carry / G22 integer volume modes. Memory resolves before invocation gating. Eligible ticks increment the counter; reaching the interval resets it and restarts the exact retained route at cursor zero, carrying semantic state. Interval zero executes every eligible tick. Volume modes use exact pinned FT2 integer arithmetic over 0...64. Only fully uninitialized volume bookkeeping is excluded as C; G21 offline outgoing-source retirement closes separately through the existing native policy. Reference memory: Independent zero-initialized interval/mode bytes and persistent counter. |
| `Txy` | Recorded scope: bounded G34 contract. G34: T00 replays the byte; signed x+1/y+1 intervals advance after tick zero and hold across blank/no-T rows. Column 6x/7x precedes T; base volume, trigger/reset domains and exact source identity remain independent. Changed output uses the G05 quick 5 ms final target alone. Linear/Amiga and both-rate controls cover writer/envelope interactions and bounded offline admission. Accepted [PR #515](https://github.com/syncomm/voodootrackerx/pull/515) closes the bounded G34 contract; broader host/offline qualification, pan-envelope differences and planning/RSS debt remain open. Reference memory: Own whole byte; admitted only on executed nonzero ticks. |
| `X1x` / `X2x` | Recorded scope: G18 Linear / G29 in-range Amiga. Tick-zero Linear `x` / Amiga `4 * x`; seeded X10/X20 replay their direction independently of E1/E2. Cold restoration, deduplication and source eligibility are preserved. Fine:extra-fine granularity is 4:1; combined G30 closes bounded native-word extremes below. Reference memory: Own independent per-channel up/down amount/origin. |
| `X5x`, `X6x`, `X9x`, `XAx`, `Yxy`, `Zxx` | No runtime/offline support. Extension/hack families require a separately accepted compatibility target. Reference memory: Not applicable. |
| `Vxx`, `Wxx` | Unused/dummy in pinned FT2 dispatch. Diagnostic occurrence does not establish an FT2 effect or identify an extension. Reference memory: None in pinned FT2. |

</details>

<a id="volume-column-evidence-ledger"></a>
### More about the volume column

The volume column offers another place to control loudness, panning and pitch. Most slide amounts here are not remembered like effect-column slide amounts, so a zero value should not automatically be read as “repeat the previous slide.”

Volume-column vibrato shares its settings with effect-column vibrato. The speed command sets the speed without creating a wobble on its own; the depth command applies the wobble on later ticks. Volume-column tone slides share their speed with `3xx`, and `F0` keeps that speed without restarting the sample.

The two pan-slide zero forms deliberately differ: left-zero forces pan fully left, while right-zero leaves it alone. These command-specific rules are why the main table lists memory and zero behavior separately.

<details>
<summary>Exact volume-column rules and verification references</summary>

| Technical volume command | Exact behavior and verification notes |
| --- | --- |
| Set volume (`10...50`) | Bounded channel-volume write exists; cross-cutting gain/output obligations remain. Reference memory: None. |
| Volume slide down/up (`60...7F`) | G08: clamp base/output on ticks `1..<effective row speed`; tick zero and speed 1 preserve volume. Zero amounts restore output from base without parameter replay. Same-tick effect-column writers follow the column write; existing gain/output boundaries remain separate. Reference memory: None. |
| Fine volume slide down/up (`80...9F`) | Tick-zero scheduling is closed; zero amount still restores base to output. Shared gain/output boundaries remain. Reference memory: None. |
| Vibrato speed (`A0...AF`) | G10: nonzero Ax writes at tick zero, including speed 1; A0 preserves speed. Ax alone neither executes vibrato nor advances phase. Reference memory: Shared vibrato speed with `4xy`/`6xy`. |
| Vibrato depth (`B0...BF`) | G10: Bx writes nonzero depth and executes on each nonzero tick; B0 preserves depth and executes. Speed 1 has no Bx write or execution. Bx precedes same-tick 4xy/6xy writer/execution. Reference memory: Shared vibrato depth with `4xy`/`6xy`. |
| Set panning (`C0...CF`) | G11: tick-zero stored pan is `16 * nibble`, C8 = 128 and CF = 240. Header/Cx/8xx precedence, silent carry and G09/G06/G07 remain intact; final stereo conversion/law is separately G40. Reference memory: None. |
| Panning slide left/right (`D0...EF`) | G09: ticks `1..<effective row speed`, clamped stored pan; D0 forces zero, E0 preserves it. Speed 1 has no slide. Header/Cx/8xx tick-zero order and G06/G07 remain intact; G11/G33/G40 stay separate. Reference memory: None; D0/E0 are special zero cases. |
| Tone portamento (`F0...FF`) | Recorded scope: G28 Amiga consumer closed. Fx stores `nibble << 4` in shared raw speed, including at speed 1; existing mode conversion gives Linear `64 * nibble` / Amiga `256 * nibble` VTX period units per nonzero tick. Retained/empty/cold ownership, F0 replay and no-retrigger continuation are pinned. Combined G30 closes bounded extremes below; broader parent limitations remain separate. Reference memory: Shared `3xx` speed; `F0` retains it. |
| Unsupported / unknown bytes | Diagnostic visibility grants no playback support. Reference memory: Not applicable. |

</details>

<a id="rxy-arithmetic-evidence"></a>
### How repeats change volume

A repeat can leave volume alone, add or subtract a fixed amount, or scale the current volume. The change is applied again on each repeat, with the result kept inside the tracker’s volume range. Integer rounding matters most at low volumes; the exact cases are optional below.

<details>
<summary>Exact repeat-volume calculations and tests</summary>

`Rxy` volume modes use exact pinned FT2 integer arithmetic over `0...64`.
Modes `0` and `8` preserve volume; `1...5` subtract `1, 2, 4, 8, 16` and
`9...D` add the same constants. Mode `6` sums `v/2 + v/8 + v/16`, truncating
each division independently; mode `7` is `v/2`, mode `E` is `(3*v)/2`, and
mode `F` is `2*v`. Clamp the result to `0...64`. Mode 6 therefore gives
32→22→14→8→5→2→1→0, rather than a common-XM two-thirds approximation.
All 1,040 mode/input pairs and repeated scaling sequences are independently
pinned in `RxyVolumeArithmeticTests`. The pure helper changes numeric results
only; G20 memory, G21 execution/source carry and the narrow C exclusion remain
unchanged.

</details>

### Fixture-Backed FT2/XM Effect Closure

After the separate Fxx timing and Linear/Amiga portamento-scaling corrections,
the next playback milestone is fixture-backed FT2/XM effect closure and
C-engine correctness. It is a sequence of narrow effect-family PRs, not one PR.
Its exit criterion is:

> Every FT2/XM command in the chosen VTX v1 compatibility scope is implemented
> and tested, or explicitly deferred with an evidence-backed technical or
> product reason.

Remaining FT2/XM v1 targets include:

- remaining relevant E-command gaps;
- volume-column vibrato and effect-memory gaps; and
- broader Amiga-table pitch parity where it remains in v1 scope.

Deferred implementation is an open closure obligation until implemented or
given an accepted, evidence-backed scope rationale. It is not an automatic v1
exclusion. OpenMPT/ModPlug extensions remain outside that target.

The [FT2/XM closure matrix](ft2-xm-closure-matrix.md) separates bounded closed
contracts from remaining timing, memory, output and frequency-mode differences.

Bounded Q2 offline source admission is closed under the
[delivery foundation](ft2-xm-closure-matrix.md#closed-foundations). It preserves
source order/continuation and the 256/4096 native limits. G35 ordinary EEx now
uses that foundation under the bounded contract below. High variable process RSS
remains broader historical debt owned by the post-G41 planning/memory audit.
The closed [#516 contract](design/user-pattern-loop-continuation.md) records
its mixed resource profile. Whole-process memory and performance remain subject
to the [integrated release gates](roadmap.md#current-target--exit-gate). The
proposed [8 GiB study](decisions/015-playback-planning-history-resource-budgets.md)
remains deferred.

Each effect-family slice uses the smallest sufficient project-generated public
XM fixture and a deterministic automated regression. An ft2-clone WAV rendered
from that same fixture is the primary FT2-style comparison; a secondary
renderer may triangulate, and focused diagnostics may confirm the root cause.
Optional anonymized maintainer-local corpus evidence may discover or prioritize
a suspected gap, but the gap must be reproduced independently with public or
synthetic evidence before it becomes committed regression coverage. The private
corpus is never a CI or release dependency.

Match sample rate, channels, bounds, and renderer settings before comparing.
Keep generated WAVs, JSON, Markdown, and traces only under `/private/tmp` (or `/tmp` on macOS), and treat reference renders as evidence rather than automatic proof
of semantic correctness. Historical retired-backend behavior may inform an
investigation, but the current CoreAudio/C-mixer architecture remains
authoritative. See `docs/design/synthetic-xm-reference-fixture-pack.md` and
`docs/audio-comparison.md` for the fixture and comparison contracts.

### Ordinary EEx pattern delay

G35 is **CLOSED, bounded ordinary timing/dispatch**, for the submitted post-merge
contract. Effective speed remains S and the winning EEx value adds x cycles.
Only elapsed tick zero reads cells and performs entry/fine effects; every later
tick uses nonzero dispatch at local phase `elapsed % S`. This includes speed-1
held-zero effects, speed-5 arpeggio countdown, T11, sustained/envelope/release
clocks and once-per-actual-tick G32 composition. ED0/ED1, including instrument-only
held ED0, and E9/R create real source generations rather than synthetic row reads.

[PatternDelayTests](../tests/vtx_render_bounded_xm/PatternDelayTests.swift) and
app `PatternDelayRuntimeTests` pin both frequency modes/rates, exact frames,
cursor-zero children, source identity and whole/split/stream/window delivery.
The existing 256/4096/8 MiB admission limits and visible real-capacity failures
remain unchanged. Delayed-row JSON adds cycle count, actual ticks and phase/entry
policies; no-EEx JSON/WAV/event identities retain their existing bytes.
EE0/cancelled rows retain historical diagnostic labels for receipt compatibility;
those labels do not indicate missing ordinary timing.

G38A implements the bounded local B/D/E6 pending-position contract below.
G38B closes its bounded composition and safe traversal policy below.
#516's bounded live-entry/Loop and G21 offline E9/Rxy retirement contracts are
closed. Interpolation/onset residuals and broader host/offline qualification
retain their scope. The qualified musical-study numerical difference has its
own narrow policy.

### Bounded G38A traversal precedence

G38A is **CLOSED for bounded local precedence**. Channel-ordered Bxx/Dxx/E6x
pending-row writes follow channel order: the last B selects the order and resets
the row to zero, a later D supplies its row, and
every taken local E6 writes its anchor in channel order. All E6 counters execute,
including alongside an order jump; local counters belong to the channel rather
than each endpoint and rearm after exhaustion. Valid D00...D63 destinations past
a short pattern reset to zero. Existing finite traversal guards remain.

With EE1/EE2 the transition commits during the held row. Cells still enter only
once; nonzero dispatch continues through held zero. Before fresh cells resume,
the pending position advances once, so E61+EE1 at row 2 with anchor 0 reads
`0,1,2,1,2,3`. B/D destinations likewise resume at target+1, potentially skipping
a last-row destination. EE0 cancels the hold. Effective same-row Fxx still owns
every actual tick. [TraversalPrecedenceTests](../tests/vtx_render_bounded_xm/TraversalPrecedenceTests.swift)
and app `TraversalPrecedenceRuntimeTests` pin both modes/rates and delivery.
Pinned-reference chronology/source proofs, optimized actual-host frames/PCM,
protected byte identities and paired Release performance/RSS checks qualify the slice.
Traversal diagnostics record command requests and counter decisions; row mappings
and row timing identify actual fresh visits after later writers and held transitions.

### Bounded G38B pattern-local loop and traversal policy

G38 is **CLOSED for this bounded post-merge composition/safety contract**.
Patterns own their per-channel E60 anchors and repeat counters. Without an
executed E60 in the current pattern, E6x uses row-array index 0, including after
another pattern actually executed E60. Natural advancement enters row 0;
explicit B/D transitions retain all G38A channel-order and held-row rules above.

These are approved intentional FT2 differences. Pinned FT2 retains numeric row
anchors and unfinished counters between patterns; it stores no prior pattern
address. A completed loop can also leave a pending row that skips the next
pattern's first notes. VTX keeps reusable patterns independent of that history.
Cold FT2 entry at order 7, row 1 on E64 visits
`1,0,1,0,1,0,1,0,1,2`: five visits to row 1, four to row 0, then row 2.
An unplayed E60 has no effect; an earlier row's E60 changes the anchor only
when execution reaches it. No lookahead or prewarming is needed for this state.

The FT2-qualified break domain is BCD D00...D63, including short-destination
row-0 fallback. Existing VTX behavior outside that domain stays explicit:
non-BCD Dxx is diagnosed and targets 0; decimal D64...D99 retains its represented
long-pattern target or clamps to the short destination's last row. FT2 instead
uses 0 above 63. This retained extension is not FT2 parity, and long-pattern
support is preserved. Out-of-range B stops visibly; position cycles and E6
cycles retain existing finite analysis guards. Ordinary live playback executes
valid authored Bxx returns through bounded successors without a natural-ending
tail; see the [ordinary playback contract](design/ordinary-cold-start-continuation.md).
Pinned-clone overflow/short-destination
security fixes are not original FT2 evidence for unsafe accesses.

Bounded adapter/offline traversal stops after one selected pass, including with
a nonzero XM header restart position. The song model's explicit restart behavior
remains separate from finite rendering, GUI RST and cold selected-order planning.
No parser, persistence, capacity, runtime-host or callback contract changes.
[ImplicitPatternLoopTests](../tests/vtx_render_bounded_xm/ImplicitPatternLoopTests.swift),
[TraversalPrecedenceTests](../tests/vtx_render_bounded_xm/TraversalPrecedenceTests.swift)
and app runtime controls pin the policy and existing safety boundaries.
Bounded G37 cold live entry is **CLOSED** under the merged
[#516 contract](design/user-pattern-loop-continuation.md).
Explicit user Loop
retains E6 state across batch splits and starts a new pattern-local occurrence at
natural wrap; E64 never selects a preceding pattern. Wider release gates remain open.

### E3x glissando control

G36 is accepted through merged [PR #521](https://github.com/syncomm/voodootrackerx/pull/521),
including Gregory's qualified eight-WAV listening acceptance.

G36 is **CLOSED, bounded tone-output quantization**, under the
[tone-output contract](design/xm-final-pitch-publication.md#g36-e3x-tone-output-glissando). E30 disables and E31...E3F enable one
persistent channel control; fresh playback starts disabled. The control itself
publishes no pitch. Ordinary note/instrument resets, release and completion
preserve it. 3xx/300, 5xy and volume-column Fx retain continuous period, target,
direction and speed while projecting each actual audible tone invocation onto
the existing bounded note/finetune grid after target clamping, in both modes.
E30 therefore holds the last snapped output until a later pitch writer.
Direct selected-range adapter/prepared-runtime plans start cold and ignore earlier
E31 controls. Product cold live starts now resolve that same selected origin before
preparation under the [#516 contract](design/user-pattern-loop-continuation.md).

[GlissandoTests](../tests/vtx_render_bounded_xm/GlissandoTests.swift), the original
public fixture and matched reference/actual-host controls pin both rates,
source lifetime, toggles, grid ties, E5, Fxx/EEx and G32 composition. The bounded
parent closure leaves broader G40/G41 integration and the post-G41
planning/memory/UI/CI and cross-family audit OPEN.

### Instrument-only cells

Ordinary valid instrument-only cells restore cached defaults from the last
selected declared header and reuse the shared semantic and 5 ms audible reset.
They update carried instrument memory without selecting or retriggering a sample.
Declared empty routes retain header defaults/tuning and channel envelope/release
state without creating a voice. Instrument-only resets also work during this
silent interval. Cold channels stay silent and completed voices stay stopped.
Same-cell volume/pan
overrides and K00 release ordering are covered by the public fixture; see
[volume ownership](design/xm-volume-ownership.md#instrument-only-cached-defaults-and-reset).
Song gain consumes restored channel output once (G01); preview remains a
separate header/headroom policy. G06 pan-envelope targets reuse the existing
reset; G04 ECx uses that output authority with retained source/cursor and a 5 ms
quick target, bounded by the public controls below.

G23 nonzero instrument-only `ED1...EDF` is a different dispatch: valid carried
instrument selection occurs at row entry; tick x resolves the retained note
through that instrument's exact map and starts one new cursor-zero source.
Header/default and instrument resets wait until that tick. Empty routes retire
without a new voice; no retained note creates none. Out-of-row delays keep the
row-entry owner but perform no delayed reset/start. Instrument-only ED0 retains
immediate cached-default/reset behavior without a source restart on fresh entry.
Under EEx, its held local-zero dispatch restarts the retained note through the
same exact-map authority.

Ordinary explicit notes with an exact present keymap to a declared zero-payload
header cut the old source generation at dispatch: ED0 at row entry, ED1...EDF
only at tick x below the effective same-row speed. Header defaults, tuning and
semantic reset follow that frame without creating PCM or a fallback voice.
`OrdinaryMappedEmptyDispatchTests` pins both modes/rates and neighboring paths.

#### Absent-keymap compatibility gap

Ordinary explicit-note sources (including ED0/in-row EDx) and tone targets
now use the adapter's strict `.fail` default, matching note-only, E90,
retained-source restart and the exact empty-ED classifier. A nil map admits no
first-playable PCM, including reachable short/partial loaded XM headers. It
creates no mapped-empty cut of a prior source and does not normalize loaded
headers. Existing ignored-cell fields retain absent-map versus mapped-unavailable
attribution; no fallback success is reported. Ordinary instrument-only cached
state and nonzero instrument-only EDx retain their separate dispatch contracts.

The bounded ordinary correction is **CLOSED** through merged
[#559](https://github.com/syncomm/voodootrackerx/pull/559).
[Accepted Policy B](decisions/012-from-scratch-instrument-sample-composition-model.md#accepted-superseding-routing-clarification-policy-b)
requires strict routing. Any future read-only exception requires independent
reference evidence and explicit approval.
The earlier ft2-clone LUT inference establishes no independent playback exception.

Absent routing, a missing mapped identity, declared zero-payload header metadata,
represented volume-zero PCM and refused pitch remain distinct. Exact mapped
routes retain their source/cut/reset contracts and G23/G30/G31 closure. Represented
ED note+instrument dispatch restores the selected header volume once: ED0 at row
entry and in-row EDx at its trigger, before an explicit column volume setter.
Quiet/zero headers remain represented; note-only volume carry and out-of-row
admission are unchanged. [OrdinaryAbsentKeymapTests](../tests/vtx_render_bounded_xm/OrdinaryAbsentKeymapTests.swift),
[OrdinaryMappedEmptyDispatchTests](../tests/vtx_render_bounded_xm/OrdinaryMappedEmptyDispatchTests.swift)
and existing ordinary gain/runtime controls pin these boundaries.
The bounded Clear Song Data bridge admission is CLOSED through merged
[#560](https://github.com/syncomm/voodootrackerx/pull/560). Availability,
confirmation and the factory refuse the entire retained nil-map/PCM palette.
The independent [XM writer preflight](design/editable-document-save-export-model.md#export-xm)
is CLOSED through merged [#561](https://github.com/syncomm/voodootrackerx/pull/561).
It refuses represented PCM with nil routing before serialization, while
supporting neutral sampleless instruments and exact dense/sparse maps. C3
qualified the composition and export workflow, and C4 verified bounded
routing and packaged edit, export and reopen on the admitted candidate.

The C1 closeout's static source trace identifies the remaining explicit
`.firstPlayableSample` request in
[`PlaybackEngine.triggerAudio`](../app/VoodooTrackerX/VoodooTrackerX/PlaybackEngine.swift).
`enter` uses it only in the legacy timer branch without adapter-plan consumption.
The application factory selects `RuntimeCMixerAudioEngine` for every supported
backend selection, including the retired `av_audio` compatibility value.
`hasRuntimeAdapterEventPlan` is true for either a generated full plan or an
installed native continuation. Full-plan Play and autoplay seek require current
generated-plan admission. Native finite/Loop starts require the current ready
session and successful configuration. An unavailable generation aborts Play or
stops seek after the bounded preparation retry. Pending Play rejects cancelled or
stale preparation. Transport reset clears consumption without invalidating a
compatible generated plan, while source/origin changes revoke stale preparation.
Native playback follows the C head and admission/host/continuation failures take
the existing explicit Stop paths through
[`RuntimeCMixerBackend`](../app/VoodooTrackerX/VoodooTrackerX/RuntimeCMixerBackend.swift).

The legacy branch remains reachable with injected non-adapter outputs, and the
explicit shared resolver policy and direct backend trigger API remain available
to tests. Existing [resolver](../app/VoodooTrackerX/VoodooTrackerXTests/PlaybackModelTests.swift),
[preparation and admission](../app/VoodooTrackerX/VoodooTrackerXTests/PlaybackEngineTests.swift)
and [native lifecycle](../app/VoodooTrackerX/VoodooTrackerXTests/LoopEngineLifecycleTests.swift)
tests cover those distinct boundaries. The legacy first-playable branch must
never become a supported song route. The bounded static trace establishes its
non-product scope at the audited source. Policy B grants no fallback exception.

### Note-only routing

Ordinary notes with no instrument field use the carried instrument and resolve
the new note through its exact 96-entry keymap. A represented route restarts a
source at the canonical frame; a declared empty route consumes source-only
header defaults/tuning and retires the old source without creating a voice.
Tracker volume/static pan, envelope segment/release/fadeout and modulation
state carry. A silent instrument-only reset can restore an empty header's
cached volume 40; the next playable note-only retains 40 and the progressed
envelope. No owner or absent keymap yields no fallback trigger.

`3xx`, `5xy` and volume-column `Fx` retain their no-retrigger target paths.
Supported same-cell note+instrument forms additionally reset instrument semantics
on the retained source: cached volume/pan, enabled envelope segments/clocks,
key-on and full fadeout precede explicit writers. The retained sounding header owns defaults
and active sample metadata; the row instrument may independently become carried
and supply target pitch. Song volume consumes the header once, without another
sample multiplier. This covers 3xx/5xy/volume Fx in both modes. G28 Amiga
consumers reuse the existing ownership paths. Note-only/empty continuation does
not acquire this reset.
With no retained source/header owner, supported same-cell tone admission instead
restores cold volume 0/pan 128 and key/fadeout, carries instrument/neutral target/
speed, and starts no source. Explicit writers and shared 5xy slides still execute.
Later ordinary note-only starts the exact mapped source while carrying tracker
state; header-cache refresh is separate. Declared empty headers keep their own
defaults/clocks. `cold-tone-portamento-initialization.xm` pins this distinction.
K00 suppresses a normal note-only trigger; ED0 carries ordinary state, valid
nonzero EDx resets at its delayed tick, and out-of-row EDx does not trigger.
E9x retains repeat resets; Rxy uses its persistent counter and sample restarts
that preserve instrument semantic state (G21). G02's bounded 5 ms new-source
onset and G03's bounded old-side retirement are closed; G21 separately closes
bounded offline E9/Rxy retirement through the same native policy. See
[volume ownership](design/xm-volume-ownership.md#note-only-routing-and-state-carry).

### Zero forms and reference boundaries

Pinned FT2 [fine-pitch handlers](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L620-L648),
[fine-volume handlers](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L685-L713)
and [extra-fine handlers](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L1182-L1219)
establish independent up/down memories within each family. E10/E20, EA0/EB0
and X10/X20 continue their respective directional amounts at tick zero.
VTX implements G16 EA0/EB0, G17 Linear E10/E20 and G18 Linear X10/X20
directional replay. Fine-volume memory is separate
from A/5/6 and volume-column 8x/9x; extra-fine memory is separate from fine/regular
pitch. G29 reuses those same memories for the bounded Amiga paths below;
Linear nonzero units and restoration stay unchanged.

E1x/E2x retain separate channel-local amount/origin memories, independent of
1/2/3, X1/X2 and shared vibrato state. Nonzero and seeded zero commands execute
once at tick zero, with G30B native-word arithmetic and same-cell trigger
folding. Cold E10/E20 perform zero arithmetic on meaningful canonical real pitch
and restore held output from it, publishing only when the current source is
eligible and its held step differs. A later fine publication subsumes a preceding
vibrato exit at the same frame; converged cold commands keep the existing exit.
Cold forms create no memory provenance and preserve vibrato speed/depth/phase,
E4 control and later continuation. Completed/empty
routes may restore retained semantic pitch but cannot resurrect a C voice;
uninitialized pitch remains absent. Pinned FT2's source-less cold-E10 0→1 clamp
mutation and redundant refresh flags are intentionally not emulated. This is a
bounded Linear contract; G29 extends its existing stores and scheduler to Amiga.
Amiga fine deltas are ±16 times the nibble in VTX units; target/direction/speed
remain independent channel state. G30B supplies the native-word extreme policy below.

X1x/X2x have separate channel-local directional extra-fine memories. Seeded
X10/X20 replay their own amount; cold forms restore held output from meaningful
canonical realPeriod at tick zero with zero arithmetic and no memory provenance.
Only a differing held step on an eligible generation receives a C write. Empty
and completed routes may restore semantic pitch without fabricating a source;
uninitialized pitch stays absent. FT2's cold-X10 0→1 clamp and redundant refreshes
are intentionally omitted. Vibrato speed/depth/phase, E4 controls and later
column-vibrato continuation survive. Same-cell forms fold into one trigger;
existing nonzero units and period bounds are protected. G29 adds Amiga deltas
of ±4 times the resolved nibble, preserving the 4:1 fine/extra-fine ratio and
latent tone state without another memory family.

EAx and EBx use independent directional per-channel memories. Seeded EA0/EB0
replay their own amount once at tick zero. Cold EA0/EB0 execute implicit zero
fine-volume operations, assign local output from base and declare local
publication intent without creating memory provenance. A differing composed
target refreshes the active generation; equal held targets deduplicate. This is
A seeded memory plus B bounded cold compatibility behavior. Cold H00 remains
intentionally inert; cold A00/500/600 retain their nonzero-tick local writes.
`FineVolumeMemoryTests` and `fine-volume-directional-memory.xm` cover both rates,
clamps, source lifetimes, independent families, speed/Fxx and window carry.
Envelope/fadeout composition and existing ramp policy remain unchanged.

The pinned [E dispatch](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L733-L750)
and [nonzero-tick dispatch](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L2209-L2227)
leave E0/E8/EF inert. The [note dispatch](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L1394-L1460)
handles E90 at tick zero; the nonzero E9 handler does not replay an interval.
G19 treats this as intended FT2/XM behavior (A). Empty-note E90 uses the retained
note; a row note replaces it. The carried or explicit instrument's exact keymap
selects the source, starting at cursor zero without consuming 9xx memory.
Instrumentless E90 carries base/output volume, pan, envelope clocks/segments,
release/fadeout and modulation/effect memory. An explicit instrument resets once
before same-cell volume/pan overrides. NOTE_OFF releases without a source start;
cold and unavailable routes invent neither a note nor a fallback sample.
Completed sources can restart from retained identity. E93 followed by E90
produces one row-entry start, with no tick-3 replay. Existing nonzero E9 offsets
and resets, Rxy behavior and mixer ramps remain protected. The public
`e90-row-entry-retrigger.xm` and both-rate routing/runtime/window tests pin this
bounded contract; complete FT2 PCM parity remains outside it.

G20 implements Rxy memory resolution (A intended behavior), independently of E9/E90.
Each channel owns zero-initialized speed and mode bytes; a nonzero nibble updates
only its byte, and zero preserves/reuses it. Nonzero-origin provenance is
metadata, never an availability gate. Cold R90→R03→R00 resolves 9/0→9/3→9/3;
cold R03→R90→R00 resolves 0/3→9/3→9/3, including without a source. Note,
instrument, completion, release, order and loop transitions retain the bytes.
Same-cell routing or counter-dispatch gates cannot suppress memory mutation.
`RxyNibbleMemoryTests` and runtime controls close G20 memory at both rates:
positive-interval replay matches explicit-equivalent event plans and PCM in
whole/window offline and runtime paths. G21 separately closes offline E9/Rxy
outgoing-source retirement through G03's existing native 5 ms policy; G20's
memory semantics remain unchanged.

G21 closes the persistent R counter, tick-zero dispatch and semantic carry.
Every eligible invocation increments the channel counter, then executes and
resets it when it reaches the resolved interval. Zero executes every eligible
invocation, including tick zero. R93 at speed 6 fires at ticks 2,5; cross-row
carry can fire at tick 0 or 1. Same-row Fxx governs the invocation count.

Tick zero is eligible with no volume column, set-volume 10, fine-volume 8x/9x
when the resulting base is zero, A0 and C0. Other column values gate it;
nonzero ticks invoke R after their column writer. Set-volume and Cx are
reasserted after R arithmetic. G20 nibble resolution always runs.

Note+instrument and instrument-only trigger boundaries, valid delayed triggers
and dispatched nonzero E9 reset the counter, including without a source. Note-only starts, E90, blanks, release,
completion and order/E6 transitions preserve it. None erase nibble memory.
Ordinary same-cell semantics precede R; simultaneous trigger requests coalesce
into one mixer source. R restarts the retained note through the selected
instrument's exact map at cursor zero, preserving envelope clocks, key/release,
fadeout and effect memory. Completed sources can restart; unavailable routes
never acquire a fallback source. Initialized source-less channels execute
semantic volume changes that survive a later note-only trigger.

The fully uninitialized case, with no selected/carried instrument or note, is
an explicitly excluded C bookkeeping artifact: the first note+instrument resets
it and matches the blank-control PCM. This exclusion does not cover initialized
source-less, empty, completed or released channels. Public
`rxy-counter-timing-carry.xm`, focused tests and both-rate runtime/window controls
cover G21 semantics. Its separate bounded offline retirement contract preserves
that closure while retiring each exact old generation through the same native
5 ms policy as runtime. Whole/window/checkpoint and actual CoreAudio comparisons
cover both modes/rates, including overlapping tails and unchanged no-E9/R controls.
The [accepted C4 PCM16 policy](design/xm-reset-output-ramp.md#bounded-musical-study-numerical-difference)
pins exact signed words for the named host/offline musical-study comparisons
at both rates. The original Linear 48 kHz regression keeps its exact domain.
See the
[G21 retirement contract](design/xm-reset-output-ramp.md#g21-offline-e9r-outgoing-source-retirement).
G22 closes integer volume arithmetic independently.

P00 and T00 use their own whole-byte memories in the
[pinned handlers](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L2106-L2161).
These are source-confirmed obligations, not claims of complete render-tested
P/T counters, cold initialization or writer precedence.

External descriptions disagree at some boundaries.
[OpenMPT's XM reference](https://wiki.openmpt.org/Manual:_Effect_Reference#XM_Effect_Commands)
lists an audible E8 panning alias and EF macro behavior, while pinned FT2 leaves
both inert. [MilkyTracker](https://milkytracker.org/docs/manual/MilkyTracker.html)
says E8 does not work in FT2 and describes F00 as stopping; OpenMPT describes
65535 ticks. Pinned FT2's
[Fxx handler](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L801-L814)
writes zero speed/tick state. VTX deliberately keeps positive timing under the
[accepted safe policy](#intentional-f00-safe-zero-speed-policy). Neither external
description changes the closed XM F20/BPM-32 boundary.

Current implementation evidence is in the
[adapter pitch handlers](../app/VoodooTrackerX/VoodooTrackerX/PlaybackSongAdapter+PitchEffects.swift),
[volume handlers](../app/VoodooTrackerX/VoodooTrackerX/PlaybackSongAdapter+VolumeEffects.swift)
and [retrigger dispatch](../app/VoodooTrackerX/VoodooTrackerX/PlaybackSongAdapter+SampleEffects.swift).
[PortamentoScalingTests](../tests/vtx_render_bounded_xm/PortamentoScalingTests.swift),
[VolumeSlideMemoryTests](../tests/vtx_render_bounded_xm/VolumeSlideMemoryTests.swift),
[TremoloTests](../tests/vtx_render_bounded_xm/TremoloTests.swift) and the
[adapter tests](../app/VoodooTrackerX/VoodooTrackerXTests/PlaybackSongAdapterTests.swift)
pin existing units, replay, modulation and zero-command contracts; E90 row-entry
tests additionally pin exact source routing, carry, reset and release metadata.
The matrix retains the distinguishing reference controls and remaining gaps.

### Intentional F00 safe zero-speed policy

F00 is a timing no-op under the accepted safe musical policy. It preserves the
positive effective speed and BPM and continues ordinary finite or bounded
traversal. It does not request Stop, pause, zero-duration rows, F01 or a default
speed reset. Multiple F00 commands do not change timing; an F00 after a valid
nonzero speed or BPM writer cannot supersede it. Each last nonzero speed and BPM
writer still governs its own row from tick zero, in existing channel order.
Raw F00 remains represented and exportable within the existing supported subset;
execution does not normalize the cell. Invalid header handling stays separate.

The pinned modern clone's `setSpeed` writes zero to its unsigned 16-bit speed/tick
state. A bounded executable observation of its unchanged tick dispatcher records
F00 at tick 0, then tick 65535, with song-playing still true. At the external
cap after 100 calls at 125 BPM it remains on the same row; the blank control
reaches the song-end flag after 24 calls. A final F03 restores ordinary progression, whereas
a final F00 supersedes it in that reference. This is bounded tick-dispatch
evidence, without reference PCM/host delivery or a claim of exact Stop, indefinite
hang, or DOS-original equivalence. VTX intentionally retains positive musical
progress instead of reproducing that zero-speed state.

[F00SafeTimingPolicyTests](../tests/vtx_render_bounded_xm/F00SafeTimingPolicyTests.swift)
pins inherited and competing timing, held/delayed/released sources, traversal,
cold origins and exact whole/split/window/stream/shared-C output in both modes
and rates, including fractional BPM. Raw `ignoredF00` diagnostics are unapplied;
executed timing, ticks, frames, source births/releases and cursors match blank
controls. The bounded contract is **CLOSED** through merged #572. The
[roadmap](roadmap.md) owns the separate tail, physical-host, and release boundaries.

### Frequency Table Support

- Linear frequency table: primary v1 target and currently supported by the
  runtime/offline C mixer adapter path.
- Amiga frequency table: narrow implemented foundation for note
  period/frequency/sample-step calculation using the FT2-compatible quantized
  period lookup, sample finetune metadata, G26 `0xy`, G27 `1xx`, `2xx`,
  `3xx`, `4xy`, the vibrato half of `6xy`, and G28 `5xy`/volume-column Fx
  in the runtime/offline C mixer adapter path. Amiga 5xy composes existing
  3xx progression with the shared A/5/6 writer; Fx uses that same tone authority.
- G29 Amiga `E1x`/`E2x` and `X1x`/`X2x` share existing directional memory
  and tick-zero scheduling. Same-cell `E5x` uses the ordinary mapped trigger
  and Amiga lookup; no-note E5 stays inert. Pitch writers preserve latent tone
  target/direction/speed. G30B closes the bounded range/extremes below; broader
  interactions remain separate, without universal Amiga parity.
- Private Amiga-table coverage is tracked locally; do not publish private
  filenames, local paths, or corpus details.

#### G30A bounded pitch conversion

For already-valid effective notes 1...119, Linear periods are
`7680 - 64*(effectiveNote-1) - 4*floor(finetune/8)`. Arithmetic right shift by
three supplies the signed floor. Same-cell E5 and tone targets use the same
helper; G30B separately decides out-of-domain admission and effect state.

Both pitch modes publish a shared project-authored Q16 sample step divided by
65536 into the existing Double event payload. Linear conversion rounds Q24
source/output and octave-fraction coefficients, truncates their UInt64 product,
and applies the reference UInt32 delta and masked shift domain. Amiga rounds
`1712 * 65536 * sourceHz / outputHz`, then divides by the native period using
integer truncation. VTX's Amiga period is divided by four at this boundary.
The output conversion truncates/masks its native period word without changing
canonical period, target, direction, memory or scheduling. There is no new table,
pass, callback work or C DSP change.

The public bounded-pitch fixture pair, exhaustive UInt16 reference fingerprints,
source rates 4000/8363/16726, and 0.25/1/5-second cursor controls cover both
44.1/48 kHz outputs. Bounded sustained drift is closed. Remaining waveform
residuals are the existing onset and interpolation fraction/PCM rounding;
song retirement follows the separate G03 contract. Stored sample-import tuning
and PCM are unchanged;
its existing derived playback-rate/error diagnostics now observe quantization.

#### G30B extreme pitch state and independent instrument reset

Raw note + instrument resolves the exact keymap before transposition. UInt8
addition of raw note and signed relative note gives three ordinary outcomes:
1...119 starts the selected source with lookup pitch; 0 starts it with retained
current/base pitch; 120...255 refuses the source. This authority covers explicit
and carried instruments, same-cell E5 and actual ED dispatch. Effective zero owns
new defaults/reset without replacing latent tone target/direction/speed. A cold
zero-period source is held through an existing explicit step-zero event after
creation and before rendering; generic initial-step sanitization is unchanged.

Refusal preserves sounding source/header, generation, cursor/fraction, current
pitch, cached volume/pan, cached finetune and latent tone state. Control-instrument
selection is independent. An explicit instrument restores the old sounding
cache, key-on, integer fadeout and enabled volume/pan clocks under the selected
control instrument's curves/rate; existing E4/E7 phase-reset gates still apply.
Later explicit volume/pan writers win. Immediate note-only refusal does not
reset; delayed note-only refusal resets clocks/key/fadeout at dispatch without
restoring cached defaults. Completed/empty owners gain no live source; a valid
cold explicit instrument can establish semantic ownership. G32 automatic
composition follows its separate VTX policy without changing this G30 contract.

Ordinary Amiga native lookup spans 22...29024 (VTX 88...116096). Effects use
native UInt16 storage, with Linear scale 1 and Amiga VTX scale 4. Upward 1xx/E1/X1
wrap the subtraction, then replace Int16 results below 1 with 1. Downward 2xx/E2/X2
wrap addition, then replace Int16 results at/above 32000 with 31999; negative
signed results continue. Regular/fine native deltas remain four times the
parameter/nibble, extra-fine one. Zero-amount source-less artifacts remain excluded.

Cold Amiga E10/X10 still execute the upward signed minimum on owned current
pitch: reachable VTX 136156 becomes 4 at tick zero with amount zero and absent
memory provenance. Completed/empty owners retain that semantic clamp while
fine-pitch source eligibility suppresses PCM publication. Cold Amiga 100 applies
the same minimum at its first nonzero tick only for the owned signed-negative
state; it does not seed memory. Linear and downward zero-form behavior is unchanged.

Tone target admission uses its own UInt16 lookup-index boundary and unsigned
direction latch. Lower-period execution compares wrapped result/target as Int16;
higher-period execution compares UInt16. A crossed target clamps even at zero
speed, leaving the higher-period latch. The reachable Amiga 2FF→301 control
clamps 156556 to 480 on its first nonzero tick. 3xx/5xy/Fx share this authority;
their memories, writer order and timing remain unchanged.

Arpeggio uses a bounded inverse-period projection over the existing lookup,
independent of ordinary admission. G25/G26 phase order stays unchanged: base
phase is unprojected, X/Y phases project even a zero nibble. B-7 `037` gives
Linear 1540 and Amiga 428 for both raised phases. Amiga vibrato retains its
separate UInt16 wrap, including period/step-zero hold and resume.

The public extreme-pitch fixture pair and reference fingerprints pin these
bounded contracts. G30A remains the unchanged downstream step authority.
G30 is closed for:

- valid Linear nongrid finetune quantization;
- reference-compatible period-to-step conversion;
- mode-independent extreme note admission/refusal/retained-pitch semantics;
- exact Amiga ordinary lookup range;
- reference-compatible UInt16/signed extreme arithmetic;
- extreme tone-portamento target/direction/clamp;
- bounded arpeggio extreme projection;
- preservation of the distinct Amiga vibrato wrap policy.

Combined verification covers both rates, whole/window/runtime-core/canonical-host
delivery, matched reference audio and paired Release guardrails. Remaining
broader pan/G41 integration and callback real-time safety stay open;
G32/G33/G34/G36 are closed under their separate bounded contracts.

#### Retained-source arpeggio row handoff

G32A-0R preserves canonical pitch separately from held effect output. Pure
volume-column Bx output survives the first `0xy` tick zero; ordinary starts and
effect-column 4xy/6xy exits retain base pitch. Later phases keep G25/G26 ordering.
Leaving nonzero arpeggio restores the canonical G30A-converted step, including
blank/000 rows. A later same-frame arpeggio or fine/extra-fine writer subsumes
that outgoing restoration in the shared delivery list; its original period,
step and frame remain diagnostic evidence. Source generation/cursor and
strict-before history/continuation semantics are preserved. This bounded
correction is separate from the subsequently authorized instrument composition.

#### Instrument autovibrato composition

G32 now applies an independent instrument phase/sweep delta to every retained
ordinary native pitch intent, preserving ordered Bx/4xy/6xy intermediates.
Positive births fold the composed step; zero births use the existing placeholder
and exactly-once after-trigger hold. Eligible blank ticks use causal generation
requests through the existing physical C step protocol, including histories and
whole/window/indexed/scan scheduling. Source conversion inputs remain independent
of semantic instrument ownership. The [approved VTX arithmetic and bounds](design/xm-final-pitch-publication.md)
intentionally omit signed negative-only bias, sweep overshoot, release-amplitude
collapse and rate-zero-square detuning. Metadata bytes remain unchanged.
`InstrumentAutovibratoCompositionTests`, `InstrumentAutovibratoPublicationTests`
and runtime controls verify focused both-mode/rate behavior. G32 is **CLOSED,
bounded VTX composition policy** after maintainer acceptance and merged
[PR #507](https://github.com/syncomm/voodootrackerx/pull/507); issue #488 is closed.
Bounded G39 interactions are closed under the
[six-family acceptance ledger](ft2-xm-closure-matrix.md#g39-phase-consumption-and-remaining-range).
Approved reference differences and eventual backend freeze remain separate boundaries.

### Shared Volume-Slide Memory Contract

The pinned FT2 [combined handlers](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L1971-L1985)
and [volume-slide handler](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L2041-L2067)
use one channel-local `volSlideSpeed` byte for `Axy`, `5xy`, and `6xy`.
Nonzero parameters replace the whole byte; zero parameters replay it. Thus
`Axy`/`5xy`/`6xy` can seed `600`, and `6xy` can seed `A00`/`500`.
Mixed nibbles remain stored intact; a nonzero upper nibble wins during application.
Intervening rows/effects and note/instrument triggers preserve the memory.
Channel initialization starts it at zero, so unseeded `600` supplies no slide
amount; FT2 still copies base volume to output. Vibrato state is independent.

Seeded `Axy`/`5xy` scheduling and memory are unchanged. Cold `A00` is a
compatibility-supported zero-slide execution on ticks `1..<effectiveSpeed`:
base stays unchanged, output is restored from current base, and a causal local
publication refreshes a differing held target. It creates no seeded provenance,
preserves tremolo/E7 state, and works on silent channel semantics without a
fabricated voice. The manuals do not specify the cold boundary; this is a bounded
B compatibility convention, distinct from the excluded cold-H00 refresh artifact.
`cold-a00-output-restoration.xm` and `ColdA00Tests` pin both rates and window carry.
G15 cold Linear `500` executes an implicit zero slide on ticks `1..<speed`
independently of tone target/speed availability: restore output from base and
compare the composed target with the active generation's held target. It restores
63→32 after 748 and refreshes stale held 1→.25 with unchanged base/output 64.
Speed 1 is inert; no memory is created and repeated equal targets deduplicate.
Tone target/speed, no-retrigger routing, tremolo/E7 and envelope clocks are
unchanged. `Cold500Tests` and `cold-500-local-publication.xm` cover both rates.
This is A independent composition plus B cold restoration; redundant reference
period-refresh flags (C) are not required. G28 Amiga 500 reuses this exact
shared writer, including independent execution and absent cold provenance.
Cold `600` retains its existing zero-slide restoration;
that slide half is a real local writer on every nonzero tick. Publication
compares the composed target with the active generation's held target, so
base/output 64 with global 16 refreshes stale held gain 1 to .25 at tick 1.
Equal targets deduplicate and absent shared memory stays absent. `Cold600Tests`
and `cold-600-local-publication.xm` pin this completion independently of G14.

`6xy`/`600` follow FT2's
[nonzero-tick dispatch](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L2234-L2287): vibrato then the shared slide on ticks `1..<speed`.
[Tick-zero dispatch](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L985-L1031) does not slide; speed 1 has no slide, output restoration, or memory write/replay.
Each slide clamps base volume to `0...64` then copies it to output; unseeded
`600` restores base to output with zero slide amount. Trigger, gain/scaling,
and vibrato phase/value/frame contracts remain unchanged. Runtime and offline
apply their independent gain and pitch updates before rendering the shared frame.
`effect-memory.xm` pins speeds 1/3/6; this closes only the `6xy` row-level timing gap.

### Shared Vibrato Contract

On ticks `1...(speed - 1)`, `4xy` samples the current unsigned-byte phase,
computes the integer FT2 waveform magnitude, applies
`signedDelta = sign * ((magnitude * depth) >> 5)`, then advances phase by
`4 * speedNibble` modulo 256. Sine uses the 32-entry FT2 table; ramp uses
`8 * ((phase >> 2) & 31)`, complemented in the negative half; both square
aliases use magnitude 255. Phase bit 7 selects the negative half.

Nonzero speed/depth nibbles replace independent, initially zero memories on
nonzero ticks. `400` retains both, `40y` changes depth, `4x0` changes speed;
`6xy` consumes the same state. A speed-1 row does not write those memories.
Explicit instrument triggers, including instrument-only rows, reset phase
unless the previously stored control suppresses it. Note-only continuation
does not reset phase; a same-cell `E4x` write occurs after the trigger reset.

FT2 and VTX Linear periods have the same coordinates: C-4 is 4608 and an
octave is 768 units. Bounded G39B projects only temporary vibrato output into
the native UInt16 word: truncate base storage, add the signed integer delta,
then wrap modulo 65536. Nonfinite input is rejected by the unchanged converter.
G30A converts that output through its existing Q16 calculation, including zero
step/cursor hold. Modulation never changes the canonical base or portamento state.
Consecutive `4xy`/`6xy` rows hold output through tick 0; leaving the family restores
the base. The public `vibrato-semantics.xm` fixture and
`VibratoFoundationTests` pin this contract against the
[pinned FT2 replayer](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L1836-L1866).

Note-only triggers restore the mapped note's pitch at tick zero without
resetting modulation phase. G39B is CLOSED for bounded Linear output: base
7744 + 119 emits 7863; base 68 - 119 emits native word 65485. The existing
row-exit path restores the canonical base when the corrected output requires it.
[LinearVibratoNativeWordTests](../tests/vtx_render_bounded_xm/LinearVibratoNativeWordTests.swift)
and both-rate native/host proofs pin periods, Q16 steps, exact frames, source
identity/cursor, memory and partitioned delivery. All 96 G38B and 504 other
unaffected inherited pairs remain byte-exact. Only eight named Linear low/upper
Float32/PCM16 target pairs have independently qualified historical-byte changes;
no frozen snapshot, tolerance or broad exception changes. Generic pitch bounds,
G30 conversion, G32 composition and Amiga vibrato remain unchanged.
G39A closes ramp-tremolo consumption of Bx-driven canonical phase, including
mixed ordered executions and per-tick projection through held rows. See
[the bounded G39 acceptance ledger](ft2-xm-closure-matrix.md#g39-phase-consumption-and-remaining-range).
The closed integer waveform, G10 dispatch and 6xy timing contracts remain protected.

Exact empty/unavailable sample routes still dispatch `4xy`/`400` and the
vibrato half of `6xy`/`600`: nonzero nibbles write channel memory and nonzero
ticks advance phase without creating a source or pitch event. Established
speed/depth/control survive routing; explicit instrument selections retain the
normal prior-E4 phase-reset policy, while note-only carries phase. The
`vibrato-empty-route-state.xm` regression pins later playable `400`/`600`
targets in both frequency modes at 44.1/48 kHz. This fixes skipped empty-route
effect execution; Ax/Bx use this same semantic state and source boundary.

G10 volume-column Ax/Bx reuse the existing vibrato handler, waveform, phase,
and frequency-mode conversion. Nonzero Ax writes shared speed at tick zero;
A0 preserves it, and Ax alone holds phase. Bx writes nonzero depth immediately
before each nonzero-tick execution; B0 preserves depth and still executes.
Mixed Bx plus 4xy/6xy retains two ordered executions and two existing pitch
updates at the same frame. A later 400/600 consumes the shared state. Leaving
pure Bx holds its output; the established restoration on leaving effect-column
4xy/6xy remains unchanged. The public `volume-column-vibrato.xm` fixture and
[VolumeColumnVibratoTests](../tests/vtx_render_bounded_xm/VolumeColumnVibratoTests.swift)
pin both modes, rates, silent routes, reset policy and whole/window/runtime carry.

Bounded G39D closes Bx combined with effect-column 3xx/300 and 5xy/500:
Bx advances memory/phase before each actual tone invocation, including a
note-bearing target row. Separate Bx then tone physical requests preserve E3
output and the G32 ordinary-intent latch across runtime/offline continuations.
No-target/direction-none Bx retains its own output; source-less routes create no
voice. Other 5xy volume arithmetic, G32 semantic policy and G39A/B stay unchanged.
The bounded parent G39 in-song interaction contract is CLOSED under merged-source
six-family acceptance; the causal and physical publication policies are preserved.

Merged bounded G39E Bx + nonzero E9 retains its ordering: Bx precedes
each actual retrigger/reset, and subsequent children follow the new generation.
Native spans preserve the raw superseded birth child and its E9 cause without
physical delivery or a changed frozen diagnostic shape. E90, no-dispatch rows,
held output volume, memory, E4 suppression and G32 retain their contracts.
The [G39E-only planning exception](ft2-xm-closure-matrix.md#g39e-bxe9-and-scoped-planning-exception)
retains the failed original gate and tail evidence; it is not inherited by G39C.
Merged G39F preserves release-row Bx and per-tick ramp-tremolo projection.

G39C separates event assembly from adaptation, removing the registered Bx+303
and held-traversal Debug prewarm stack-guard failure without changing worker
stack policy, effect output or delivery order. Measured x86_64 Debug headroom
and strict real host controls qualify that boundary; native arm64 CI also passes
the actual canonical Debug prewarm regression. The 608 accepted protected output
pairs stay exact and the original
planning / First Play / heavy p50 gates pass with a thin planning margin and
retained high-tail samples. See the [G39C stack contract](ft2-xm-closure-matrix.md#g39c-debug-prewarm-stack-lifetime).
The bounded G39 in-song acceptance ledger is CLOSED. Bounded #516 live entry,
G40's opt-in static law and G41's sample lifecycle have their own closed scopes.
The [roadmap](roadmap.md) owns broader host/offline, resource and release qualification.

Ordinary note-bearing EDx/Bx executes Bx on the incoming channel/source through
the delay tick, then on the admitted source after the existing trigger reset
(or prior E4 suppression). The trigger supersedes the raw birth-tick Bx write
before mixing; its diagnostic remains observable. Out-of-row delays execute Bx
without a trigger/reset. Inactive generations retain semantic evidence without
C step delivery. `OrdinaryDelayedVibratoTests` pins this bounded contract;
G23 instrument-only dispatch, absent-map fallback and the ordinary ED
header-volume contract remain separate.

Amiga `4xy` and the vibrato half of `6xy` apply the same signed delta using
`resultFT2 = (baseFT2 + signedDelta) mod 65536`, then
`resultVTX = 4 * resultFT2`. C-4 at finetune 0 is FT2 1712 / VTX 6848.
This operation does not use the separate note/portamento clamp or alter the
unmodulated base. G30A converts the resulting native period through the shared
reference-compatible Q16 calculation; period zero produces an explicit step-zero
update. The existing C mixer holds the active source cursor while rendered-frame time and playback follow advance;
a later nonzero update resumes that same voice. Underflow and upper overflow
wrap, including 118 - 119 = 65535 and 65417 + 119 = 0.

`amiga-vibrato.xm`, `AmigaVibratoTests`, and `RuntimeCMixerTests` pin periods,
memory/controls, zero hold/resume, and exact runtime/offline event frames.
G30B separately closes ordinary lookup and supported slide/tone extremes;
G30A owns fixed-point step conversion. Neither policy replaces vibrato wrap.
Bounded G39 in-song interactions are closed under the acceptance ledger;
the shared slide schedule is specified above.

### Portamento Units

Linear periods use 64 units per semitone: a decrease of `d` units multiplies
ideal frequency by `2^(d/768)`; G30A quantizes the published step. Regular/tone
and fine commands use `4 * parameter` units; extra-fine remains `parameter`, preserving the 4:1 ratio
with fine slides. Fine and extra-fine apply once at tick 0; regular/tone slides
apply on ticks `1...(speed - 1)`. Volume-column `Fx` stores `x << 4` in the same
raw-parameter speed memory as `3xx`, then uses that shared period conversion.

Amiga state uses **four times FT2's table period**, including quantized targets
and the frequency numerator: C-4 is 6848 in VTX versus 1712 in FT2. Its existing
`16 * xx` delta for supported `2xx`/`3xx` equals FT2's `4 * xx`; reducing it to
4 would introduce a regression. The historical VTX-CS-002 audit omitted that
additional representation scale. For `210`, FT2's 1712 → 1776 and VTX's
6848 → 7104 both give `8363 * 1712 / 1776` Hz before mixer quantization.

These units follow the pinned ft2-clone
[regular/tone handlers](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L1891-L1949),
[fine handlers](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L620-L648),
[extra-fine handlers](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L1182-L1219),
and [volume-column decoding](https://github.com/8bitbubsy/ft2-clone/blob/87be42543dac82cf802b5bddad917bda62ace131/src/ft2_replayer.c#L1397-L1415).
The public `portamento-scaling-linear.xm` and `portamento-scaling-amiga.xm`
fixtures pin these supported paths; no deferred effect family is promoted.

### Cross-cutting FT2 closure obligations

The matrix owns IDs, reference controls, prevalence and dependencies. Command
support alone does not close these domains:

- **Volume and transitions:** G01 song gain consumes channel/output volume
  once while the header initializes/restores defaults. Exact mapped represented
  PCM remains a valid source at header volume 0; later Cxx reveals the continuing
  source, while canonical empty/unrepresented routes remain source-less.
  Preview availability and safety gain are unchanged. G02 bounded 5 ms onset and
  G03 bounded 5 ms song retirement are closed after CI and Gregory's listening
  acceptance ([PR #510](https://github.com/syncomm/voodootrackerx/pull/510) for G03).
  G05 represented-XM final-output admission is closed after merged
  [PR #512](https://github.com/syncomm/voodootrackerx/pull/512), green native arm64
  CI and Gregory's October 27, 2026 bounded musical-listening acceptance. Valid
  sources, including zero gain, join the single C-owned final mono/L/R authority
  at birth; sparse changed targets retain ordinary tick-length/quick 5 ms policies.
  Generic non-XM/editor-preview ramps are unchanged. G21's bounded offline
  E9/Rxy retirement is CLOSED through that existing native policy. The
  [C4 musical-study PCM16 policy](design/xm-reset-output-ramp.md#bounded-musical-study-numerical-difference)
  pins the exact signed host/offline comparisons for Linear and loaded Amiga
  at 44.1 and 48 kHz. The strict Float32 gate retains its scope.
  G04 closes bounded ECx retained-source/cursor and quick-output behavior. Existing
  cached defaults and shared final-L/R reset targets are established foundations.
- **Panning:** exact header/8xx state, the bounded opt-in FT2 static law (G40),
  semantic pan clocks, audible pan-envelope factor (G06), and Lxx positioning (G07)
  are distinct. Merged G40 is CLOSED for the bounded law with all-byte native Q16
  coefficients, the accepted 360 exact VTX / 248 accounted FT2 partition and
  unchanged VTX runtime/audition/export defaults. The supported full Debug Xcode
  and Debug/Release SwiftPM suites, optimized app build and original paired
  performance gates pass. Ordinary Release Xcode fault-injection testing remains
  independent future infrastructure debt, not a failed G40 audio gate.
  G06 now composes the carried pan value into the existing final-L/R
  target, preserving neutral/static baselines and silent routes. Existing
  normal-domain Q8 uses playback endpoint 63 while preserving raw point 64.
  G06 remains bounded in both profiles; the intentional extreme reference-wrap
  difference remains distinct from the [logical pan release policy](design/xm-reset-output-ramp.md#intentional-logical-pan-sustain-release)
  accepted through merged #563.
  Lxx now positions the existing pan clock under the sounding instrument's raw
  volume-sustain flag, independent of volume enable/loop flags. Command-frame
  position/value controls match the pinned reference at both rates. The bounded
  G07 positioning contract is closed with automated controls and external
  maintainer Xcode/listening acceptance. The merged volume-Lxx and cold-initialization slices do not
  close overall panning-envelope parity.
- **Envelopes and instrument modulation:** volume/pan clocks, sustain/loop,
  release and integer fadeout foundations exist. Bounded G31 volume arithmetic
  is closed: direct and carried segments share signed Q8 slope truncation and
  exact point reassignment through the existing final stereo targets. Both-rate
  whole/window/core/actual-host, reference-audio and Release gates pass. Merged #538 closes bounded volume-Lxx
  loop/end positioning, and merged #539 closes fresh cold-before-first initialization.
  The bounded [warm-reset policy](design/xm-reset-output-ramp.md#intentional-warm-volume-reset)
  intentionally adopts the first represented value instead of the pinned clone's
  stale accumulator/slope and is CLOSED through merged #564. The independently
  accepted [before-first Lxx policy](design/xm-reset-output-ramp.md#intentional-before-first-volume-lxx)
  holds the first value and reaches the authored point/slope. Its bounded
  codification is CLOSED through merged #565. Broader pan-output qualification
  remains open. Logical pan release intentionally resumes the tail.
  #539's scoped performance exception does not close global Release gates. See the
  [owned volume policy](design/xm-reset-output-ramp.md#g31-bounded-volume-envelope-q8-arithmetic).
  Instrument autovibrato (G32) is closed under its accepted bounded VTX
  composition policy, preserving its intentional reference differences. Later
  editable Instrument Editor controls are a separate roadmap milestone.
- **Volume writers and memory:** H00 replay (G13) is closed; its cold FT2
  zero-memory target-refresh artifact is an intentional known difference.
  Cold A00 restoration (G14) is closed under the bounded B convention above.
  Cold 600 held-target refresh, G15 cold Linear 500 and G16 fine-volume memory
  and G17/G18 Linear fine/extra-fine memory/restoration are closed.
  G28 Amiga 5xy composes the same writer and existing tone authority; Amiga
  fine/extra-fine shares the existing directional stores under G29.
  Rxy nibble memory, persistent counter, interval-zero/tick-zero dispatch and
  semantic carry and exact integer volume arithmetic are closed under G20–G22.
  G23 delayed instrument-only retained-note dispatch is closed separately;
  G24 note97/Kxx/default/writer precedence and both-rate host delivery are closed without broadening continuation effects. The overall product startup target remains separate.
- **Traversal:** G37A initial/default-start E6 looping is qualified in both
  modes/rates, including later orders in the actual traversal without prior
  channel E60 history. Direct selected-range adapter/offline tests start with
  fresh history and remain valid. Direct construction also accepts an explicit
  cold order/row, with fresh musical state and same-pattern/channel structural
  E60 lookup. The [#516 contract](design/user-pattern-loop-continuation.md)
  implements that cold origin in live preparation and explicit user Loop, with
  bounded executed-state/source continuation and protected full-plan controls.
  The bounded contract is closed. Broader resource and release gates remain open.
  G38B closes the bounded pattern-local and safety policy above: prior-pattern
  E60 cannot suppress the current implicit origin; counters and natural entry
  stay local. FT2 inherited numeric offsets and stale entry are intentional
  differences. Explicit user Loop has its own scope. The merged
  [ordinary continuation contract](design/ordinary-cold-start-continuation.md)
  separately documents valid module-authored Bxx cycles.
- **Pitch and mode:** Linear in-range arpeggio ordering is closed under G25;
  Amiga quantized arpeggio reuses it under G26; G27 upward slides and G28
  5xy/Fx consumers close their bounded mode paths. G29 closes in-range Amiga
  E1/E2/X1/X2 and same-cell E5 through existing memory/trigger authorities;
  G30B closes bounded range/state behavior; G30A conversion is closed above.
  Supported Amiga vibrato's unsigned wrap/zero hold remains a separate policy.
  Combined bounded G30 verification and the six-family G39 in-song
  4xy/6xy/7xy/Bx interactions are closed. Their integer engines and 6xy timing
  retain their qualified contracts; full-tail and reference exclusions remain.
- **Sources and loops:** integrated G41 is CLOSED for bounded in-song offset,
  loop/end, natural completion and retrigger composition without production changes.
  Merged G41B retains 9xx/900 admission, memory and refused-source retirement.
  G41C retains shared C period-`2L` geometry with
  ordinary continuation, caps upper reads at `loopEnd-1` and admits valid `L=1`.
  [Historical-input and release limits](ft2-xm-closure-matrix.md#g41-integrated-sample-lifecycle)
  remain explicit. Sample/instrument
  changes must preserve exact routing, defaults, silent clocks and note-only
  carry. Bare note97+ED0...EDF (zero instrument and volume bytes) now releases at
  each eligible local ED tick, including held ED0 zero phases, without reset or
  a new source. Out-of-speed delays never release. This approved musical policy
  intentionally differs from the pinned modern clone's release-then-reset/re-key.
  [PureDelayedKeyOffTests](../tests/vtx_render_bounded_xm/PureDelayedKeyOffTests.swift)
  pins timing, Q8/fadeout, routes and C output. Ordinary note97 without EDx now
  publishes its accepted G24 scalar on the retained sounding event; the
  [bounded publication contract](design/xm-volume-ownership.md#ordinary-key-off-retained-scalar-publication)
  is CLOSED and accepted through merged #568. The bounded
  [decorated ED composition](design/xm-volume-ownership.md#decorated-delayed-key-off)
  is also CLOSED and accepted through merged #570: release, sounding cached defaults,
  dispatch-owned setters; fine volume is skipped and legal slides/memory retain
  their eligibility. No reset/re-key occurs. Masked-zero Kxx
  Policy A is accepted through merged #571. The separate [F00 safe policy](#intentional-f00-safe-zero-speed-policy)
  is CLOSED through merged #572. The precedence parent remains PARTIAL for unavailable
  historical EE2 input provenance and integrated cross-family qualification, owned
  by Gregory with Codex execution under a separate contract. G23/G24/G35/G38 retain
  their bounded authorities.

See [volume ownership](design/xm-volume-ownership.md) and
[reset/output targets](design/xm-reset-output-ramp.md) for retained policies and
bounded foundation tests. Current differences require a focused policy change
or explicit accepted rationale; aggregate audio correlation is not closure.

### Pending FT2 targets and exclusions

- G36 E3x is closed under its bounded tone-output contract; G38A/G38B close
  bounded local combined EEx traversal and pattern-local/safe traversal policy.
  Bounded G33 Pxy and G34 Txy are closed through accepted PRs #514/#515;
  G40's bounded opt-in law and #538/#539 volume slices are closed;
  warm reset is CLOSED through #564; before-first Lxx is an accepted intentional
  policy with codification submission/merge gates. Retained pan boundaries stay separate.
  G32 instrument autovibrato is closed under its bounded VTX policy above.
  Remaining memory/mode interactions stay in v1 scope; merged fine/extra-fine
  and Amiga foundations are not missing implementations.
- E0x/E8x/EFx are FT2-inert. Adding an audible filter, E8 panning alias, MOD
  destructive funk or XM macro behavior would change the target.
- X5/X6/X9/XA, Y/Z and other OpenMPT/ModPlug hacks are extensions outside v1.
  V/W remain classification-only unknowns, not inferred extensions.
- F00 intentionally preserves positive timing under the [bounded safe policy](#intentional-f00-safe-zero-speed-policy).
  Its codification is CLOSED; the completed nonzero Fxx contract remains separate.

### Maintenance Note

Update this page whenever an XM effect PR lands. Corpus coverage reports are
private/local evidence; public docs and PR summaries should use anonymized
labels only and should never include private module filenames or local paths.

The synthetic XM reference-fixture plan supplies the incremental public-fixture
contract for effect-family parity work; reference renders and generated metrics
remain local unless a separately reviewed change explicitly approves them.
