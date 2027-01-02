# VoodooTracker X — Tracker Behavior Specification

This document defines the canonical behavior of the VoodooTracker X Track Editor.

All UI and navigation logic must follow this specification.  
If behavior is ambiguous, implementations should match the legacy VoodooTracker behavior where possible.

Reference image:

assets/screencapture/voodootracker-classic.jpg

---

# Core Principle

The **track editor is the central component of the application**.

Composition speed, visual rhythm clarity, and keyboard workflow take priority over UI novelty.

---

# Static Cursor Row

The track editor uses a **static highlight row**.

The highlight row does **not move vertically** during navigation or playback.

Instead, pattern content scrolls behind it.

Purpose:

- allow the composer to see upcoming notes
- provide rhythmic focus while editing
- match classic tracker workflow

---

# Anchor Position

The static highlight row should appear approximately **midway down the visible tracker viewport**.

Example layout:

(blank rows)  
(blank rows)  
Row 00 ← static highlight row  
Row 01  
Row 02  
Row 03  

Blank rows above Row 00 are normal when a pattern first loads.

---

# Initial Pattern Load

When a pattern loads:

- Row 00 is positioned at the static highlight row.
- Empty background appears above it.
- No fake rows should be generated.

---

# Navigation

## Down Arrow

Down arrow increments the active row.

Behavior:

- Highlight row remains fixed.
- Pattern content scrolls upward behind the highlight row.

Example:

Before:

Row 00 ← highlight  
Row 01  
Row 02  

After pressing Down:

Row 01 ← highlight  
Row 02  
Row 03  

---

## Up Arrow

Up arrow decrements the active row.

Behavior:

- Highlight row remains fixed.
- Pattern content scrolls downward behind the highlight row.

---

# Pattern Wraparound

Navigation wraps at pattern boundaries.

Last Row + Down → Row 00  
Row 00 + Up → Last Row

The highlight row remains fixed during wraparound.

---

# Pattern Length

Only real rows from the pattern should be rendered.

Extra viewport space should appear as **empty background**, not numbered rows.

Incorrect behavior:
62
63
64
65 <-- fake rows
66

Correct behavior:
62
63
(blank)
(blank)


---

# Row Number Gutter

Row numbers appear in a **fixed left gutter**.

Rules:

- gutter must not scroll horizontally
- gutter must remain vertically aligned with pattern rows
- gutter uses hexadecimal row numbering (00–FF)

Example:
00 | C-4 01 .. ...
01 | --- .. .. ...
02 | D#4 02 .. ...


---

# Channel Columns

Each channel contains:

NOTE | INSTR | VOL | EFFECT

Example:
C-4 01 .. A01


Column widths must be constant.

---

# Beat Highlighting

Every **4 rows** should be visually emphasized to help track rhythm.

Example:

Row 00 ← strong highlight  
Row 01  
Row 02  
Row 03  
Row 04 ← strong highlight  

---

# Cursor Behavior

The cursor highlights the active field within the row.

Fields:

NOTE  
INSTRUMENT  
VOLUME  
EFFECT TYPE  
EFFECT PARAMETER

The active field is displayed with a **red rectangle**.

Cursor must never be clipped at viewport edges.

---

# Effect column display

Each XM effect field has one command character and two uppercase hexadecimal
parameter digits. The empty `00/00` cell displays `...`. Classic commands use
`0`–`9` and `A`–`F`. The recognized higher raw effect bytes are `10` → `G`,
`11` → `H`, `14` → `K`, `15` → `L`, `19` → `P`, `1B` → `R`, `1D` → `T`,
and `21` → `X`, with byte values written here in hexadecimal. Other high bytes
display `?` and their unchanged parameter, such as `?AB` for raw `12/AB`.

Loaded XM and editable patterns share the same formatter. Zero forms such as
`K00` and `T00` and the original `E`/`X` parameter nibbles remain visible. An
`X` label identifies raw byte `21`. The [playback support table](xm-effect-support.md#effect-column-commands)
limits extra-fine portamento to `X1x` and `X2x`. Unsupported subcommands such as
`X50` display their raw family and parameter.

---

# Horizontal Scrolling

Horizontal scrolling moves channel columns only.

Row numbers and pattern row alignment must remain stable.

Channel headers must stay aligned with channel columns.

---

# Mouse Scrolling

Mouse wheel scrolling should behave the same as keyboard navigation.

The highlight row must remain static.

Incorrect behavior:

- highlight row moving vertically

Correct behavior:

- pattern rows scrolling behind highlight row

---

# Tracker UI Invariants

These invariants define the expected rendered behavior of the tracker viewport.

## Static Highlight Row

The highlight row remains fixed in the viewport while pattern rows scroll behind it.

## Shared Row Mapping

Gutter numbers and pattern body must be rendered from the same slot-to-row mapping.

## Geometry Invariant

The rendered Y position for a row must be identical between:
- gutter label
- pattern body row
- highlight bar

## Initial Load Behavior

- Row 00 appears on the highlight row.
- Blank rows may appear above Row 00.
- Rows below the highlight row are real pattern rows until the end of the pattern is reached.

## Wrap Behavior

Cursor navigation wraps from the last row to the first row and from the first row to the last row.

---

# Editing Modes

Track editor supports multiple interaction modes.

Navigation Mode
- movement only
- no data mutation

Edit Mode
- Supported note entry, explicit key-off and field clearing use the canonical
  editable-document edit authority.
- Direct entry for instrument numbers, volume bytes, effect commands and
  effect parameters is available on `main` in stopped editable patterns and
  the installed editable Loop pattern. The published `v0.5.0-alpha.1` DMG
  predates direct field entry.
- An effect command commits immediately and retains the existing parameter.
  Two-digit fields display a draft until the second digit completes the byte.
  Completing an uninterrupted effect command and parameter advances by the
  edit step to the effect command field in the same channel. A parameter-only
  edit advances with parameter focus. Both clamp at the last row. A valid
  unchanged entry still moves the cursor. Each changed command and parameter
  has its own Undo action. Escape cancels a draft or incomplete sequence and
  preserves the committed command.

Tracker musical text input admits keys without Command, Control, Option or
Function modifiers. Modified shortcuts retain AppKit menu and responder routing.
Ordinary Delete and forward Delete clear the focused field, and Command, Control
or Option combinations of those keys retain normal responder routing. Navigation,
Tab/Shift-Tab and Space transport retain their existing behavior. A rejected
shortcut creates no note, field edit, history entry or preview request.
An admitted note audition releases by its physical key and exact preview
generation, including when modifiers change before key-up. Rejected and stale
key-up events leave unrelated previews alone.

Play Mode
- future playback state

Record Mode
- future live note entry

---

# Transport Pattern Playback

Normal Play starts song playback from the selected POS/order.

Play Current Pattern starts the displayed/selected pattern from row 0 as an
isolated loop. It must not assign that pattern into the order table, reset the
selected POS/order, or change pattern data.

## Space replay and explicit starts

The bounded C17-05 Space replay contract is **CLOSED**.

With the tracker focused, Space starts a selected order at row `00` in loaded
and editable XM. During playback or preparation, Space stops or cancels once.
Held Space key repeats are consumed. After an explicit Stop of an admitted run,
Space cold-starts the exact captured native order occurrence, pattern and row
at tick zero when the coordinate remains valid. The Play options control
shows the origin and scope, with a hexadecimal row. Stopped navigation and
cell edits preserve the destination. A new admitted start supersedes it.
Successful document replacement clears the destination. An arrangement change
that invalidates the destination requires an explicit start.

An in-range Stop coordinate identifies a musical row. Observable playback
failure, unavailable or terminal manual capture, and stale or unmappable
targets require an explicit start. After a clean natural ending, Space starts
the selected order at `00` again. Stop reconciliation and replay create no
authored edit or Undo entry.

Play options offers **Play from Cursor** when the viewed pattern matches the
selected order's reference, **Restart Selected Order** at `00`, and
**Restart Song** at order `00`, row `00`. Song starts use the LOOP setting
at request time. An assigned-order Loop plays the selected suffix before
wrapping to `00`.

Space can replay an isolated Stop at row `00` when the captured anchor and
pattern are valid. A later isolated row requires the explicit **Play Current
Pattern at 00** action.

## Speed and BPM

Speed is ticks per row. BPM is beats per minute. In a stopped editable song,
click either value and press Return to commit. Tab also commits and Escape
cancels. Each changed value creates one shared document Undo action. The
authoring ranges are Speed 1–31 and BPM 32–255. Empty, invalid, and unchanged
input leaves the authored value and history intact. Existing positive XM
header values display as authored, including values outside these ranges.

Loaded MOD/XM values are read-only. Pending Play shows starting timing, as does
playback before its first coherent timing observation. During Play and Loop,
the fields display current effective timing from the playback head. A held row
still displays its effective Speed. Stop, natural completion and playback
failure restore starting timing. Command-row timing follows the
[Fxx effect support](xm-effect-support.md), with no document edit during playback.

---

# Rendering Performance

The pattern editor must remain smooth even with:

- 64+ channels
- long patterns
- large modules

Rendering should avoid excessive per-cell UI elements.

Preferred approach:

- custom view drawing
- minimal layout recalculation
