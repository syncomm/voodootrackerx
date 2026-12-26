# Native CI workload policy

Run the lightest admitted workload for the full change. The highest risk in a
mixed change governs, and the selected roster covers every reached behavior.
Unknown change scope requires E. An unverified checkout blocks execution.
Maintainer merge review enforces admission and the
[manual physical runbook](../native-qualification.md). C16-02 uses the incumbent
gates on its own PR. Its replacement gates take effect on maintainer merge.

| Class | Hosted PR work | Admission |
| --- | --- | --- |
| A · Documentation and hygiene | Linux file, link, anchor, status and tracked privacy checks | Exact regular Markdown scope |
| B · Presentation | Debug app build and named UI, navigation, geometry and accessibility cases | Review the real window and changed symbols. Use Intel desktop acceptance when design or input requires it. |
| C · Document and history | Debug app build and named real-action, display, canonical model, Undo/Redo, invalid/stale/read-only and relevant round-trip cases | Confirm one mutation authority and prove the reached storage and ownership boundaries |
| D · Qualified audio API consumer | Native arm64 Debug app with focused PCM, frame, semantic, preview, export or Loop checks as reached. Use the named ASan subset when worker or lifetime risk warrants it. | Prove the existing implementation and ownership. New engine behavior or actual host/lifetime uncertainty raises the class to E. |
| E · Engine, compatibility and qualification | Complete ordinary suite, standalone ROWSTACK1 | Full physical native and applicable real-host Debug gates. Frozen-contract changes require Gregory’s explicit approval. |
| F · Integrated milestone or release | Exact-candidate full ordinary and standalone ROWSTACK1, plus the existing exact-SHA hosted native lane | Physical gates, relevant architectures, integrated workflow and applicable musician acceptance. Release uses the existing signed distribution pipeline. |

## Binding a change to its checks

`.github/scripts/native-workload-policy.py` verifies the event source and
PR head/base/integration identity. It requires ordered integration parents and
a unique Git merge base. The complete paginated file records must match both
the immutable authored diff and the diff entering integration. Modes, deletes
and both rename paths are checked. Live identity is read on both sides of
pagination. Scanning uses the event checkout. The PR classifier and mandatory
rosters come from the trusted base. Missing replacement files on the adoption
base select incumbent execution on the exact submitted integration.

A permits only non-executable regular `README.md` and canonical
`docs/**/*.md` outside product and test inputs. Linux checks include
`git diff --check`, `scripts/check-files.sh`, the tracked privacy scan and
local link/anchor regression detection. A maintainer-approved status-only
edit to an authority document can use A. The owner posts the exact
`VTX-STATUS-ONLY <base> <head> <integration-tree> <diff-digest>` receipt.
Actual policy or decoder changes take E.

B–D declarations are a single `vtx-qualification` JSON block in an HTML
comment in the PR description. Supply `base`, `head`, `tree`, approved
`groups`, `symbols` (changed source paths mapped to changed symbols),
`reachability` (callers, reached behavior and qualified implementation
inputs), and `cases` (exact new leaf XCTest methods). The base
[`qualification-selectors.json`](../../.github/qualification-selectors.json)
defines mandatory selectors and approved sources. Use exact new real-action
tests for C/D. Changes to shared test support, fixtures, formats, CI or
qualification infrastructure take E. Gregory verifies the declaration against
the full diff in ordinary merge review. The hosted check alone supplies
execution evidence.

Build focused tests once per configuration and run those images with
`test-without-building`. Verify exact name membership, result counts, image,
command and toolchain. Missing, extra, repeated, skipped and failed cases are
rejected. Run targeted SwiftPM dependency cases only for reached behavior.
The baseline parser and render suites stay in full ordinary CI.

## Events and receipts

- `basic-checks` always requests Linux scope and a `qualification` summary
  on supported PR and main-push events, without path filters. The summary
  requires the scope decision and the expected executed receipts or valid
  credit. Skipped required work, cancelled runners and executed red have
  distinct dispositions. Absent workflows block maintainer admission.
- On a uniquely matched, maintainer-merged PR, main can credit an authenticated
  successful PR run and attempt for the exact approved integration tree and
  unchanged qualification inputs and profile. Verified docs-only merges run
  hygiene. Direct or forced pushes, unadmitted inputs, drift and unverifiable
  comparisons require full execution. A changed SHA on an identical integration
  tree does not require duplicate qualification.
- `issue516-loop-native` retains weekly Monday 07:23 UTC exact-main surveillance
  and explicit lowercase 40-hex candidate-SHA dispatch from main. It runs the
  original **Loop continuation arm64 ASan and Release** job and calls ordinary
  full and standalone ROWSTACK1 with the exact same source. The compatibility
  envelope supplied to the older helper preserves original event evidence.
  Inspect `source.json` and the helper’s verdict to identify the tested
  candidate. The dispatch workflow ref identifies the workflow definition.

## Protected regression placement

Full ordinary keeps the Python suite, Debug app, `ModuleCoreTests` and
`VTXRenderBoundedXMTests`. Its baseline is 1,940 app cases after the
two actual-host Debug selectors move to physical qualification. The
incumbent adoption run includes all 1,942 app cases. The [physical gate](../native-qualification.md)
keeps the named 103/69 ASan, 1,942/1,020 optimized, four SIGTRAP and ordinary
optimized product gates. Roster changes require reviewed named deltas.
Retired R1 regression selectors continue in the native workloads and its
optimized guards retain their original checks.

Standalone ROWSTACK1 keeps the original default worker, native arm64, Debug
ASan and exact single selector. It runs on E/F, on worker/stack/lifetime,
planner, native or build-affecting changes and in scheduled/manual full
qualification. Admission requires actual execution of its exact case.

### Actual-host checks

Both `LoopEngineLifecycleTests` actual-host methods remain in physical
Debug ASan and optimized app. Run both additionally in physical non-ASan
Debug on the C16-02 integration, for changes that reach DefaultOutput,
Loop progress/retirement or their relevant build or device profile, and
at playback integration milestones. Require independent replay of the
exact bound result.

| Method | Original actual-host proof |
| --- | --- |
| `testActualHostCoalescesEditsWithoutMainActorAcknowledgementThenColdSeeksAndReturnsToNormal` | 44.1 and 48 kHz, ten-second progress deadline |
| `testBlockedActualProducerStopsAfterNativeRetirementAndRejectsLateWork` | 48 kHz, ten-second retirement deadline and 240-frame fade |

[#566](https://github.com/syncomm/voodootrackerx/issues/566) tracks nonblocking
hosted CoreAudio reliability. The original hosted native job retains the
cases for scheduled/manual surveillance. A known hosted-only #566 signature
can be treated as monitoring when the required exact-source evidence is
complete. Preserve the hosted red, distinguish runner acquisition and mark
downstream cases that did not execute. The policy cutover mitigates the
placement problem. The underlying environmental cause remains unresolved.
See the [Phase 2 exit gate](../roadmap.md#current-target--exit-gate) for the
closed product qualification and backend freeze through v1.0.
