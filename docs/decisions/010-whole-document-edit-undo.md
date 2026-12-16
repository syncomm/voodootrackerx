# ADR 010 — Whole-document edit and Undo authority

Status: Accepted for editable app documents.

## Decision

`EditableDocumentEditCoordinator.applyEdit` owns authored document changes.
Tracker note entry, explicit key-off and field clearing, pattern and order
operations, Clear Current Pattern, Clear Song Data, and instrument and sample
edits share one history. Apply validates the current editable value and target.
Async editors revalidate the captured identity, revision and selection before
requesting the transaction. Loaded modules remain read-only.

Each effective gesture commits one value snapshot and registers one labeled,
reciprocal Undo group. The history retains 20 levels. Rejected and unchanged
requests leave the content revision and history intact. A valid tracker entry
may advance the cursor even when the cell value stays the same. Navigation
and editor focus stay independent of the content revision and prepared audio.
Undo and Redo restore authored values and carry forward later navigation and
focus where their targets still exist.

## Transport admission

Undo, Redo and ordinary content edits require stopped transport with no pending
Play. The active editable Loop exception admits tracker cell entry, key-off
and field clearing in the installed Loop's pattern while Edit mode is on.
These edits enter the same history immediately. Each effective edit projects
that pattern into the existing Loop refresh channel, which admits the latest
eligible revision at a natural boundary. The running pass retains its admitted
source until that boundary. Stop cancels pending playback work and retains
the document and Undo history. Arrangement, palette, sample and timing changes
require stopped transport.

File New, successful module Open and Make Editable Copy discard prior history
at the document identity boundary. Cancellation and failed replacement preserve
the current document and history. Save and Save As remain disabled.
