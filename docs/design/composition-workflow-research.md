# Composition workflow research and design discovery

**Status:** PROPOSED — research brief; not an accepted interaction contract or implementation mandate.\
**Suggested repository path:** `docs/design/composition-workflow-research.md`\
**Scope:** Phase 3 and Phase 4, with selected pre-v1 composition and performance usability.\
**Authority:** Live `AGENTS.md`, `docs/agent-current-state.md`, `docs/roadmap.md`, accepted ADRs and domain contracts govern. This document does not supersede them.

## Purpose

The [proposed tracker editing design](tracker-editing-interaction-design.md) applies this research to selection, clipboard safety and musical controls.

VoodooTracker X is an expressive musical instrument, not just an XM player or a recreation of any particular tracker. The qualified playback foundation and backend freeze allow us to focus on how composers create, modify, arrange and refine music.

Our objective is to combine three strengths:

1. **Classic tracker efficiency:** fast, predictable keyboard-first editing for experienced musicians.
2. **Modern discoverability:** visible, understandable actions and approachable workflows for new composers. The hexadecimal representation remains useful without being the only way to understand an operation.
3. **Expressive editing:** musical transformations and repetition that turn ideas into compositions without repetitive data entry.

XM interoperability is a foundation, not a ceiling for product design. Evaluate the best ideas from existing tools, then create a coherent, visually distinct VTX interaction model. Preserve compatibility and musical intent; do not reproduce proprietary interfaces, artwork or other assets.

## Research approach

Research is a bounded discovery step immediately before the relevant milestone, not a new multi-month audit. Verify current project names and capabilities from official documentation, manuals, maintained repositories and, where useful, direct hands-on examples. Record version/date and links for material findings. Distinguish verified behavior from inference, proposals and open questions. No claim below that a particular product implements a feature is itself a research finding.

Candidate comparison set:

| Environment | Research emphasis |
| --- | --- |
| FastTracker II / FT2 Clone | Traditional keyboard flow, Advanced Edit, block/track/pattern scopes and selective operations |
| MilkyTracker | XM-oriented editing, clipboard, block operations and interaction discoverability |
| OpenMPT | Selection, pattern transformations, arrangement, interpolation and preservation of other fields |
| Renoise | Modern tracker interaction, pattern matrix, selection and advanced composition operations |
| Schism Tracker / Impulse Tracker | Keyboard-driven note/effect manipulation, efficient channel and pattern operations |
| Furnace and Polyend Tracker | Contemporary tracker approaches; compare only transferable workflows |
| Zhootracker (name/identity to verify) and other relevant newer XM trackers | Discover relevant alternatives rather than assume their features |
| Modern DAWs (e.g. Ableton Live and Logic Pro) | Musical repetition, selection, editing transformations, discoverability and non-destructive workflows |

Study only the relevant functions; no comprehensive product review is required. Use original synthetic examples for comparisons and test fixtures.

## Reconcile the shipped foundation first

The live roadmap identifies shipped note entry and audition, field clearing, cursor navigation, explicit pattern-bank/order assignment, pattern New/Duplicate/Clear, order insertion/deletion/duplication/movement, transport and active-loop refresh. Direct instrument/volume/effect editing is implemented on main through merged [#590](https://github.com/syncomm/voodootrackerx/pull/590), including draft entry, canonical Undo and live Loop refresh; it is not yet part of the published v0.5.0-alpha.1 DMG. Do not reimplement existing capabilities or assume unreleased work is published.

After the Phase 3 entry follow-ups and separate Space replay/Play-from-cursor design, the next major editing milestones are structured selection and clipboard, then existing-pattern length adjustment. Research may shape these milestones and separately proposed enhancements; it does not authorize changing their order or enlarging a PR without owner approval.

## Phase 3 discovery areas

### A. Editing ergonomics and transport

- How do keyboard-first trackers distinguish complete effect command entry (e.g. `F06`, `F05`, `F04` on successive rows) from editing parameters only? Proposed VTX goal: advance to the next command when completing a command-plus-parameter entry; retain parameter focus when editing only a parameter. Confirm last-row, cancellation and Undo behavior.
- Investigate rapid note-entry viewport behavior separately in stopped EDIT and live Loop. Stopped input must remain responsive independent of BPM/speed; preserve the static highlight and one accepted edit per intended action. Compare against the released baseline before declaring a regression.
- Design consistent Space replay and Play-from-cursor behavior across loaded/editable documents and transport states. Preserve existing ownership, source-generation and loop/continuation semantics.

### B. Selection and structured clipboard (next major design milestone)

Compare cursor, row, channel/track, rectangular block and whole-pattern selection. Establish a visible selection model with explicit field boundaries and keyboard/mouse access. Explore how users discover and exit selection without accidental content changes.

Evaluate the following, not as commitments to implement all at once:

| Operation | Discovery question |
| --- | --- |
| Copy/Cut/Paste/Select All | What is the smallest useful, unambiguous structural selection and clipboard contract? |
| Field masks/selective paste | Can a composer copy notes while preserving instruments, volume and effects, or copy effects alone? |
| Repeat/fill/tile | Can a selected sequence populate a target region across a pattern with a predictable partial-final-repeat policy? |
| Replace vs merge paste | How do blank cells interact with destination data; how are overwrite/destructive results made explicit? |
| Transpose | Can users transpose only valid notes without changing key-offs, empty cells or effects? |
| Interpolate/ramp | Can supported numeric fields (e.g. appropriate volume or pan values) interpolate with defined rounding and semantic boundaries? Do not blindly interpolate packed effect bytes. |
| Row/block insertion, deletion and spacing | How do edits affect pattern length, boundaries, selected channels, and arrangement references? |
| Pattern variation/duplication | How can a composer reuse a phrase or pattern while preserving intentional sharing versus making an independent variation? |
| Later optional transformations | Evaluate scale-aware assistance, quantization and humanization only if they solve a concrete problem and fit the product model. |

Repeat and transformation research should cover overlapping source/destination selections, partial targets, different widths, field masks, empty cells, instrument references, key-offs, read-only content and cancellation. Define exact boundary behavior; don't silently wrap, overwrite or invent values. Keep structured musical data separate from display text. A single command must commit atomically through the document coordinator, producing at most one Undo action.

Illustrative user story: select a four-row drum/effect motif, repeat it across a 64-row pattern, then selectively vary the note or volume fields without replacing unrelated effects. Another: select endpoints of a valid numeric volume ramp and fill intervening values as one undoable transformation. These are functional examples, not approved interaction designs.

### C. Pattern and song structure

Preserve the distinction between editing a pattern and editing its order-table references. Evaluate explicit pattern resizing, shortening with loss review where necessary, safe Undo/Redo and predictable cursor/selection behavior. Reuse shipped arrangement functions rather than duplicating them. Research additional phrase/order duplication or arrangement operations only for demonstrated workflow gaps.

## Phase 4 discovery areas

- Contextual instrument creation (right-click actions and appropriate double-click behavior), rename, duplicate, confirmed Clear in place and reference-preserving reorder. Define action names and identity consequences before implementing deletion or compaction; no silent instrument renumbering or destruction of referenced content. Preserve existing valid references to unpopulated instrument slots and XM export behavior.
- Prioritize graphical keymap assignment and ownership-boundary resizing, using the visible piano's actual geometry and canonical exact 96-note map. Preserve nil/no-route policy, shared selection and direct sample audition versus mapped instrument/song audition.
- Evaluate accessible envelope, autovibrato, waveform, loop and PCM editing interactions over the existing canonical sample/instrument model. Shipped sample lifecycle, import, metadata and MAP RANGE functionality remain authoritative.
- Discover new-composer onboarding through meaningful action names, keyboard shortcut discoverability, effect/parameter explanations and visible feedback. Add help in the appropriate user-manual/wiki milestone, not excessive permanent UI text.

## Architectural and qualification constraints

- The v0.5 playback foundation remains frozen through v1.0, except an explicitly approved reproducible critical fix. This discovery does not authorize DSP, effect-semantics, host-runtime, mixer, parser or timing-engine changes.
- All editable content uses `EditableDocumentEditCoordinator.applyEdit`; at most one Undo per action; no Undo for navigation, cancelled, stale, failed or no-op actions. Preserve canonical document ownership, loaded read-only behavior, source generations, instrument/sample identities, existing persistence/export scope and protected playback semantics.
- Retain existing feature scope and accepted compatibility policy. Native editable Amiga, project persistence/XM3 decision, MIDI, manual/wiki, live mute/solo output-boundary design, AUv3 and iPadOS follow their separate roadmap milestones. Research does not silently promote deferred work.
- Use the **live approved risk-proportionate qualification policy**. Focused deterministic tests cover the real action, display, canonical state and Undo; add reached planner/PCM checks where appropriate. Human acceptance is primarily on the desktop for meaningful interaction or musical questions. Preserve rigorous native and RT/PCM proof where actually required. No new qualification rules or gate waivers are established by this document.

## Discovery deliverable and decision gate

For each upcoming implementation milestone, produce a short outcome rather than a large research archive:

1. The composer problem and already-shipped VTX behavior.
2. A small comparison matrix citing verified references and relevant observed workflows.
3. Recommended VTX interaction and reasons, including keyboard, mouse and novice discoverability, concrete examples and edge cases.
4. The smallest implementable slice, explicit deferrals, canonical ownership and Undo rules, and applicable focused acceptance criteria.
5. Owner decision on material interaction/architecture choices before implementation; record accepted results in the appropriate domain design document or roadmap.

Judge proposed features by practical musical value, editing speed, teachability, predictable data preservation and implementation cost. Prefer coherent incremental delivery over feature-count competition or exact parity with any existing tracker.

## Adoption and ongoing use

Review and adopt this proposed discovery brief through a narrowly scoped documentation change. Keep the canonical roadmap and accepted domain contracts authoritative. For each relevant milestone, use this brief to obtain practical comparative evidence immediately before design, then deliver the smallest approved feature with a working composer-facing acceptance path. The brief alone does not approve new product work or change qualification policy.
