# Tracker editing and musical interaction

**PROPOSED — research-informed design. Implementation contracts require separate approval.**

A composer should be able to repeat a drum phrase without disturbing the next
channel, or read `F20` as “Tempo 32 BPM” without looking up a command table.
Keep the hexadecimal grid precise, the highlight fixed and the keyboard path
short. Every other input should address the same cells in the same document.

## Starting point and sequence

[Current state](../agent-current-state.md#editor-and-transport-boundaries) and
static inspection of `PatternTextView`, `AppDelegate` and
`EditableDocumentEditCoordinator` show how the editor works today.

- The published `v0.5.0-alpha.1` includes note entry, key-off, clearing,
  audition, pattern and order operations, Undo and editable Loop refresh.
  [Direct field entry](https://github.com/syncomm/voodootrackerx/pull/590)
  is on main but absent from that release. An effect command commits
  immediately with the old parameter. Two-digit fields use a draft.
  Cancelling digits leaves the command in history.
- A field cursor, selected display text and instrument/sample focus serve
  different purposes. Rendered text covers visible slots and can lose detail.
  For example, `?AB` cannot identify the original command byte. Structured
  clipboard commands and existing-pattern resizing remain future work.
- Browsing a pattern leaves the selected order intact. Normal Play follows
  that order. Play Current Pattern loops the viewed pattern. Playback follow
  can move the displayed cursor without editing the song.

The [roadmap](../roadmap.md#phase-3--pattern-and-song-editing) sets the order.
First address [complete versus parameter-only entry](https://github.com/syncomm/voodootrackerx/issues/593),
then [rapid entry](https://github.com/syncomm/voodootrackerx/issues/594) at
125 BPM and speed 6. Distinguish stopped EDIT from editable Loop by comparing
step, intended keys, committed rows, cursor, highlight and follow. Resolve
Space Stop/replay and Play from Cursor separately across loaded and editable
songs. Then address structured selection and clipboard, existing-pattern
length and Phase 4. The experiments below add no milestones or prerequisites.

## What other editors teach

The middle column summarizes primary sources consulted **31 December 2026**.
The last column gives design inferences. Manuals and source establish
precedents. No hands-on trials or usability measurements were performed.
Confidence is higher in the byte and ownership constraints than in predictions
about speed, discoverability or live gestures.

| Source and section | Documented behavior | Inference for VTX |
|---|---|---|
| FT2 2.08 [Add and length](https://milkytracker.org/docs/FT2.pdf#page=16), [Advanced Edit](https://milkytracker.org/docs/FT2.pdf#page=20), [block keys](https://milkytracker.org/docs/FT2.pdf#page=22) · Clone v2.33 [entry](https://github.com/8bitbubsy/ft2-clone/blob/v2.33/src/ft2_edit.c#L217-L268), [paste](https://github.com/8bitbubsy/ft2-clone/blob/v2.33/src/ft2_edit.c#L1535-L1655) | FT2 separates track, pattern and block. Masked copy can retain earlier fields. The clone can wrap entry and clip paste. | Show scope, take a fresh snapshot and preserve VTX’s entry clamp. |
| MilkyTracker 1.05.1 [Keyboard shortcuts](https://milkytracker.org/docs/manual/MilkyTracker.html) · [Impulse Tracker §2.2](https://github.com/jthlim/impulse-tracker/blob/main/ReleaseDocumentation/IT.TXT) · [Schism 20261217, Pattern Edit Keys](https://github.com/schismtracker/schismtracker/blob/20261217/helptext/pattern-editor#L122-L245) | MilkyTracker mode uses Shift+arrows and step repeat. IT can move down or across after a command. Schism distinguishes row and field mixing. | Keep selection, step and completion focus independent. |
| OpenMPT [Paste Modes](https://wiki.openmpt.org/Manual:_Patterns#Paste_Modes) (2026), [Note Properties](https://wiki.openmpt.org/Manual:_Note_Properties#Effect) (2020), [Parameter Editor](https://wiki.openmpt.org/Manual:_Parameter_Editor) (2025) | Mix protects occupied destinations with a zero-parameter exception. Cell help explains effects. Drawing into blanks can change a different effect’s parameter. | Borrow contextual explanations. Avoid implicit parameter replacement. |
| Renoise [Advanced Edit](https://tutorials.renoise.com/advanced-edit/), [Matrix aliases](https://tutorials.renoise.com/pattern-matrix/), [step and live entry](https://tutorials.renoise.com/recording-and-editing-notes/) · Furnace v0.6.8.3 [Pattern](https://github.com/tildearrow/furnace/blob/v0.6.8.3/doc/3-pattern/README.md), [Edit](https://github.com/tildearrow/furnace/blob/v0.6.8.3/doc/2-interface/menu-bar.md#edit), [masks](https://github.com/tildearrow/furnace/blob/v0.6.8.3/doc/8-advanced/opmask.md) | Renoise Mix skips source blanks, aliases share changes and Follow affects recording. Furnace separates flood from overflow and masks effect parts independently. | Name the blank rule. Keep shared references explicit and effect pairs together. |
| [Live 12 §20.3.4](https://www.ableton.com/en/live-manual/12/recording-new-clips/), [velocity ramps](https://www.ableton.com/en/live-manual/12/editing-midi/) · [Push 3 §§6.5, 7.4, 9.3.2, 13.2](https://www.ableton.com/en/push/manual/) | Held MIDI notes can be entered by advancing a marker. Push separates pads, steps, encoder edits and recording. | Choosing a sound need not write a step. Velocity ramps over notes differ from channel setters on rows. |
| Logic Pro [Mac 12.3 step entry](https://support.apple.com/guide/logicpro/step-record-step-sequencer-patterns-lgcp3c340e11/12.3/mac/15.6) · iPad [3.3 edit modes](https://support.apple.com/en-mt/guide/logicpro-ipad/lpip92c1e9a1/3.3/ipados/26), [Live Record](https://support.apple.com/guide/logicpro-ipad/record-step-sequencer-patterns-live-lpipbdcc1160/ipados), [plug-in sizing](https://support.apple.com/en-in/guide/logicpro-ipad/lpip10a08756/ipados) | Step entry can advance on release while running. Touch ramps use a selected attribute. Live capture has quantization options. Host space varies. | Distinguish a chosen cell from a recorded time. Offer numeric input alongside gestures. |
| [Ableton Note §7.5](https://www.ableton.com/en/note/manual/) · [XM Zhootracker 1.4.5, Controls](https://apps.apple.com/us/app/xm-zhootracker/id6757368800) | Note distinguishes pending automation from capture. Zhootracker’s developer describes tap and virtual directional controls. | Show drafts clearly. The listing suggests compact alternatives but establishes no usability or compatibility result. |

## Proposed desktop slices

### Select, then copy

Start with an inclusive rectangle of **whole cells** in one stopped pattern.
A possible binding uses Shift+arrows to extend from the cursor by row or
channel, reversing through the anchor without wrapping. A visible block action
could allow drag selection while plain drag keeps display-text selection.
Offer Cell, Row, Channel and Select All (viewed pattern) as presets.

Outline every affected field, mark offscreen edges and announce pattern,
channels, row span and shared order uses. Hit-test real rows in the shared
gutter/body geometry. Preserve the static highlight, normal navigation wrap,
Tab movement and entry step. Escape cancels drafts or gestures before clearing
a block. Avoid turning an ordinary Delete or note key into a bulk edit.
Text responders retain normal shortcuts. Offer explicit Copy Display Text
for inspection, including read-only XM. MOD remains metadata-only.

Copy an immutable rectangle of note, instrument, volume, effect command and
parameter bytes with dimensions and origin. Preserve key-offs, unknown bytes,
sparse references and missing instrument numbers, including their empty XM
headers on export. Never substitute the selected instrument. After navigation,
retain the snapshot but validate a fresh destination. Invalidate or explicitly
resolve changed instrument identities, including reorder and its reversal.

**OPEN before clipboard implementation — owner choice of storage and keys.**
Familiar grid-focused Cut/Copy/Paste could use a typed system payload. Validate
type, shape, session, document and references on paste. Make sharing deliberate.
[Apple’s Edit menus](https://developer.apple.com/design/human-interface-guidelines/edit-menus) give Cut system semantics and the
[general pasteboard](https://developer.apple.com/documentation/appkit/nspasteboard) participates in Universal Clipboard. A custom type
alone gives no privacy guarantee. A visible song-local buffer with distinct
commands could simplify the first slice but costs familiarity and interchange.
Show its origin, size and lifetime. Never silently paste a hidden buffer after
another copy. Define expiry on document replacement and preserve recovery on
cancelled or failed replacement. Cross-song transfer would need deliberate
mapping or refusal. Equal numbers can name different sounds.

### Paste while stopped, then protect Cut

Recommend stopped EDIT and **Replace including blanks**. Show the destination
footprint and which occupied cells will clear. Anchor at the cursor cell or
require an exactly matching rectangle. Reject overflow and width mismatch
as a whole. Avoid clipping, wrapping, horizontal tiling and cross-pattern spill.
Select the result with grid focus at its top left. Overlap reads the snapshot.

**OPEN before Paste and Cut — owner choice of loss and recovery behavior.**
Prefer visible replacement intent and one Undo over a modal prompt on every
occupied target. Reserve extra review for consequential loss such as clearing
a shared phrase. Cut would clear the rectangle without shifting. Publish the snapshot
and deletion together or leave both document and prior clipboard intact.
`DocumentReplacementCoordinator` compares authored content with File New.
Cutting the only phrase can leave a pristine song, so New/Open could discard
both Undo and a local buffer without prompting. Require a recoverable handoff
or withhold that Cut. A warning alone leaves the gap open.

### Change the length of an existing pattern

For a stopped resize within the current 1–256 row export range, show the
pattern, every linked order, old and new lengths, removed rows and
nonempty cells, including effect-only cells. Review shortening explicitly.
Keep the prefix, index, order references and restart position. Extend with
empty rows, clamp a removed cursor and clear invalid selections. Undo restores
the entire tail. Decide the review and focus rules before implementation.
For one independent variation, duplicate the pattern and assign it explicitly.
Duplicating an order shares the original. Resize never implies row spacing,
time compression or rewriting breaks.

## Optional interactions for separate decisions

**Transformations.** These are candidates for separate approval after the
basic operations. Consider one-use field masks. A notes-only paste
preserves instrument bytes even on blanks and key-offs, unlike ordinary note
clear. Keep effects paired. Treating a zero command as transparent could
turn `037` pasted over `F06` into `F37`. `C00` and `400` are populated.
For repeat/fill, show the partial final prefix and require equal width.
Transpose pitches 1–96 only, skip blanks and key-offs, reject overflow and
flag possible sample changes. A ramp needs matching units, valid endpoints
and an explicit policy for occupied interiors and interacting commands.

**Explain Cell.** A separately approved read-only trial could show a name,
unit, raw value and support status without moving focus. A shortcut sheet
costs less space but cannot explain the current operand. Inline text can
obscure digits, a panel takes grid width and fixed controls add modes.
Placement, activation, priority and any later setters remain open. Keep basic
explanations accessible regardless of future commercial choices.

| [XM field](../xm-effect-support.md#effect-column-commands) | Meaning to show beside the original bytes |
|---|---|
| `Fxx` | `F01–F1F` sets ticks per row (`F06` means 6). `F20–FFF` sets BPM (`F20` means 32, `F7D` means 125). Last nonzero writer of each kind wins independently on that row. [`F00`](../xm-effect-support.md#intentional-f00-safe-zero-speed-policy) preserves both. |
| Channel volume | `C00–C40` sets 0–64. [Volume column](../xm-effect-support.md#more-about-the-volume-column) `10–50` encodes 0–64 with a hex `10` offset. `10` sets zero, `..` is empty. Preserve raw `C41–CFF` despite playback clamping. |
| Pan | `800–8FF` sets 0–255. Volume `C0–CF` gives 16 positions in steps of 16, ending at 240. An ordinary same-row effect setter can override the column. |
| [Vibrato](../xm-effect-support.md#shared-vibrato-contract) | `4xy` stores rate and depth separately. Zero retains that nibble’s memory, initially zero. `447 → 449` changes depth only. At speed 1 there is no nonzero tick to update either. Volume `Ax` sets rate, `Bx` applies depth and modulation. `6xy` uses shared vibrato with a volume slide. |
| Unsupported data | Retain raw values. `X1x/X2x` have support within X. Avoid offering a setter for `X50`, unknown commands or reserved volume `01–0F` and `51–5F`. |

**Audition and writing.** Optional keys or pads could identify instrument,
pitch and route. Audition uses [isolated preview](editor-note-audition-preview.md).
Offer a distinct Write Step action for a visible stopped EDIT target.
Releasing a key ends preview without inserting a key-off. A named effect selector,
dial or slider could preview exact bytes locally. Keep the target, unit and
mode stable. Offer keyboard and accessible numeric alternatives. Cancel on
focus loss or stale context, suppress duplicate completions and release only
the matching preview generation. Never infer recording from Loop or switch
controls under a gesture. Before approving a setter, decide how to show the
target and commit once. For example, a single named command could write both
bytes atomically while keyboard entry keeps its two existing edits.

[ADR 010](../decisions/010-whole-document-edit-undo.md) governs every change.
Revalidate identity, revision, original values, selection and transport before
one `EditableDocumentEditCoordinator.applyEdit`. One effective action earns
one labeled Undo. Navigation, preview, failure, cancellation, stale targets
and no-ops leave content and history untouched. Undo/Redo and ordinary edits
require stopped transport with no pending Play. Only supported EDIT cell
operations on the installed editable Loop pattern qualify live. History updates
immediately. Revisions coalesce for admission at a safe natural boundary.
Stop cancels pending refresh and retains edits. No live structural editing.

## Five candidate acceptance examples

These paper examples use hexadecimal rows and bytes, decimal counts, step 1
and grid focus. They have not been executed.

1. **Enter speed.** On blank effects at 00–02, `F06F05F04` under #593
   would end at 03 command with six separate field edits. Today completion
   retains parameter focus. Revisiting 01 parameter and typing `07` leaves
   `F07` and advances to 02 parameter with one Undo. Clamp at the last row.
2. **Vary a beat.** Copy four cells on one channel, `C-4 01 40 880`, blank,
   `D-4 01 30 8A0`, blank. Repeat to 00–3F for 16 cycles in one edit.
   Overlapping 02–0B instead yields two cycles plus the original first two
   cells. Select the result. In the full pattern paste just note and volume
   from 00 at 0E to get `C-4 01 40 8A0` with one further Undo.
3. **Fade.** With empty effects, fill volume `10 .. .. .. 50` as
   `10 20 30 40 50` in one edit with the span retained. Reject `41F → 420`
   (packed memory) and `F1F → F20` (different units). Even changing blank
   volume to `20` beside `R93` suppresses a tick-zero retrigger counter increment
   (`rxyTickZeroGated`). Preserving effect bytes cannot guarantee the same sound.
4. **Hear then place.** At 08, C-4 maps through I01 to S03 despite selected
   S01. Audition leaves `... .. 30 880` untouched. Explicit entry writes
   `C-4 01 30 880` and steps to 09 in one edit. Returning to 08, a proposed
   stopped Pan 160 action yields `8A0` once. Alternatively, starting from
   `880` in the installed editable Loop, typing parameter `A0` with EDIT on
   requests refresh. A future gesture would cancel if follow moved the
   target, even away and back.
5. **Shorten.** Orders 0 and 2 share a 64-row pattern. Reducing to 32 removes
   20–3F from both uses. An incoming [`D48`](../xm-effect-support.md#bounded-g38a-traversal-precedence)
   targets decimal 48 (row 30) and now falls back to 00 even with a blank tail.
   Cancel preserves everything. Undo after confirmation restores all rows and sharing.

## Boundaries for later work

[Policy B](../decisions/012-from-scratch-instrument-sample-composition-model.md#accepted-superseding-routing-clarification-policy-b)
requires an exact 96-note map. Preserve sparse identities, nil and empty routes
without fallback. Only Sample Editor audition directly uses sample selection.
[ADR 013](../decisions/013-visible-keymap-ownership-projection.md) keeps the
visible strip display-only. Phase 4 owns graphical assignment and
[instrument lifecycle](https://github.com/syncomm/voodootrackerx/issues/595).
[ADR 014](../decisions/014-loaded-xm-editable-copy-planning.md) governs editable
copies. Loaded sources, Save, export and the playback freeze remain unchanged.

Standalone MIDI comes later before v1, with separate input and velocity choices.
Timed recording needs explicit arming, quantization, collision rules and Undo.
Transient modulation leaves cells untouched.
[ADR 011](../decisions/011-post-v1-auv3-tracker-instrument-direction.md)
puts a compact macOS Player AU after v1 with host transport, MIDI triggering
and recall, without broad automation or live pattern recording. Deeper Tracker
AU editing and touch-first iPad layouts remain separate possibilities after
the macOS foundation. Consider reachable touch targets and alternatives to
host-reserved keys. Advanced performance features, Pro and pricing remain
open. This proposal authorizes no framework, adapter, platform, automation or
audio API work.
