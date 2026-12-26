# Native CI workload policy

Full native PR admission uses the [manual physical runbook](../native-qualification.md).
Ordinary hosted `basic-checks`, `macos-checks` and ROWSTACK1 remain mandatory;
retired R1 stays inactive. The `issue516-loop-native` hosted workflow retains only
weekly and explicit-SHA manual runs. Its job remains named **Loop continuation
arm64 ASan and Release**, and both events always execute the complete workload.
Manual admission is maintainer-enforced, not a GitHub required status. No branch
protection or ruleset is changed.

| Change or event | Native workload |
| --- | --- |
| PR with only `README.md` or canonical `docs/**/*.md` paths | Manual full native may be omitted only after `NATIVE_NOT_REQUIRED` from the strict Markdown rule. Record native tests as unrun. |
| Independently reviewed evidence decoder correction | Apply the exact scope and proof requirements below. The classifier's path match alone retains full qualification. |
| App, core/parser/mixer, product tests/fixtures, packages, workflows, classifier/tests, admission tools, artwork, configuration or any other path | Full qualification outside the two bounded scopes above. Markdown outside the explicit allowlist also requires full qualification. |
| Mixed changes or rename crossing the allowlist | Full qualification; both old and new names are checked. Deletes retain their original path. |
| Missing, partial, duplicate, malformed, raced or unavailable change-list data | Full physical qualification; uncertainty grants no exemption or passing status. |
| Weekly Monday 07:23 UTC schedule | Full qualification of the event's exact default-branch SHA, regardless of changed paths. |
| Manual dispatch / release candidate | Full qualification of the required explicit 40-character lowercase `candidate_sha`. A branch or tag name is refused. |

The dependency-free classifier is retained for manual PR-scope review and its
historical harness compatibility. It requests every page of the PR files, not the last
commit's diff. It requires the API's independent file count and unchanged head,
base and count before/after acquisition. More than the API's 3,000-file limit is
full qualification. Before skipping, the file records must also match an immutable
base/head comparison, closing a live-head-away-and-back race. Its 300-file or
commit-list truncation limits require full qualification. Unknowns never expand
the allowlist. JSON records event, source SHA, reason, completeness, count and paths.

## Evidence decoder review

The candidate must modify both `.github/scripts/issue516-loop-native-ci.py`
and `tools/issue516_native_ci_tests.py`. The only optional edits are focused
decoder notes in `docs/native-qualification.md` and
`docs/design/native-ci-workload-recommendation.md`. Require a complete,
immutable diff of regular-file modifications. Review the exact integration
diff and pins independently. The executable change is limited to interpreting
already emitted Xcode result text inside `app_case_attribution_text`. Tests
must cover that decoding. Assertions on case identity, result, count, actual
runner, ASan evidence, source, custody, and all execution and admission
predicates retain their meaning. Policy edits in either documentation path
require full qualification.

A decoder correction requires green ordinary hosted and ROWSTACK1 evidence,
the full applicable Python suite, and real preserved-output positive and
adversarial replay. Preserve original raw results and prior red dispositions.
Require exact rosters and execution evidence wherever the decoder supplies
them. Run targeted physical proof if the review identifies a gap that
preserved output cannot answer. If the existing tools cannot prove that
targeted case, require full physical admission. Record the maintainer-approved
scope, exact evidence bindings and every unrun native gate. Missing review,
mixed scope or uncertain semantics require full admission.

## Physical workload and ordinary Debug coverage

The native helper requires 103 app ASan / 69 package ASan /
1,942 optimized app / 1,020 optimized package cases and four expected traps. The app
count includes the five Clear Song Data admission regressions and two additional
writer/export keymap tests, two pan-Q8 runtime/writer cases and one logical pan
release runtime guard and one warm volume-reset runtime guard; the package count
includes the four ordinary absent-keymap, three pan-Q8, two logical pan release
and three warm volume-reset regressions plus the single
`XMColdVolumeEnvelopeTests/testBeforeFirstLxxHoldsFirstValueAndReachesAuthoredPointWithoutRetrigger`
policy regression, plus the six `PureDelayedKeyOffTests` methods for the bounded
bare note97+EDx release policy and the six `OrdinaryKeyOffScalarTests` methods
for retained-source scalar publication, plus the seven `DecoratedDelayedKeyOffTests`
methods, the five unconditional `MaskedZeroKxxPolicyTests` methods and the five
unconditional `F00SafeTimingPolicyTests` methods. Post-song-tail coverage adds one
app native-boundary regression and one unconditional package PCM regression.
Two unconditional empty-cell storage tests cover control sharing and diagnostic lookup.
Song callback coverage replaces two stale-output contention cases with two
admission cases and adds one inspection stress case, two prepared-storage
cases and four registration lifecycle cases. Editor preview adds three cases
covering release/replacement PCM, natural completion and hard invalidation,
and dense retrigger bounds. Live Speed/BPM adds four app cases for stopped
transactions, exact native display, replay/export and reentrant publication.
The tracker effect-label regression adds one app case for decoded XM display.
Three additional app cases exercise protected tracker chords, admitted physical
key and preview generation release, and loaded/active editable Loop routing.
Debug discovery is 1,942 app / 1,035 package without method execution. The
selected ASan rosters remain 103 app and 69 package cases.
Missing/replaced new selectors and stale 994-/1,000-/1,007-/1,012-case summaries are negative
controls alongside existing roster failures. The G31
pan assertion is renamed, without adding a case. Count controls reject stale,
missing, duplicate, extra and non-passing cases, inconsistent summaries and
non-native app execution. The same
source, sanitizer, process/image/options, progress/retirement and trap assertions
remain required. `pipefail` preserves native failures while retaining `native.log`.
Evidence upload uses `always()`, including source and classification receipts.
Physical admission preserves the same full workload and independently pinned
verification. Strict global idle/cold qualification and VTX-D1-001 remain separate;
#566 remains OPEN. A relevant failure is never converted to a Markdown exemption.
Preserve and assess hosted red evidence without claiming sole environmental
cause, automatic fallback or retry-until-green. The
[Phase 2 exit gate](../roadmap.md#current-target--exit-gate) records the v0.5
publication and backend freeze status.

Ordinary hosted Debug retains both actual DefaultOutput checks in
`LoopEngineLifecycleTests`. The same named methods run in physical Debug ASan
and the full optimized app. Physical Debug discovery executes zero methods.
A future placement change requires actual physical, non-ASan Debug execution
and independent replay of the exact relocated cases.

| Method | Existing actual-host coverage |
| --- | --- |
| `testActualHostCoalescesEditsWithoutMainActorAcknowledgementThenColdSeeksAndReturnsToNormal` | 44.1 and 48 kHz with the ten-second progress deadline |
| `testBlockedActualProducerStopsAfterNativeRetirementAndRejectsLateWork` | 48 kHz with the ten-second native retirement deadline |

Physical PR admission binds head/tree/base/merge-base/synthetic integration and
ordinary CI as the runbook requires. Hosted schedule uses `github.sha`, and dispatch
uses `candidate_sha`. An independent workflow step verifies the full SHA against
the real event/input and actual Git HEAD before executing repository Python.
The legacy helper accepts only `pull_request.head.sha`; a clearly marked derived
`helper-event.json` supplies that same verified SHA without changing its assertion.
`source.json` retains the actual event kind, event/workflow SHAs and original event
hash. The compatibility envelope does not represent manual/scheduled runs as PRs.

Manual and scheduled hosted runs each have a unique run-ID concurrency group with
`cancel-in-progress: false`. No PR event or PR-only classification branch remains
in this hosted workflow. These runs do not replace exact-source physical PR
admission or ordinary PR checks; their green or red evidence retains its own scope.

For an explicitly approved hosted release-candidate run, resolve the reviewed
commit or tag locally and dispatch the workflow definition from main after merge:

```sh
vtx_rc_ref='example-release-candidate'
vtx_rc_sha="$(git rev-parse --verify "${vtx_rc_ref}^{commit}")"
gh workflow run issue516-loop-native.yml --ref main -f "candidate_sha=$vtx_rc_sha"
```

Require the run to succeed, download its `issue516-native-evidence-<run>-<attempt>`
artifact to an explicit `/private/tmp/vtx-.../` destination, and verify
`source.json.source_sha` and the `ISSUE516_NATIVE_PASS` record's `head` in
`native.log` both equal the candidate SHA, with all expected counts and no
failures/skips. Do not use the dispatch run's `headSha` as candidate attestation:
it identifies the workflow ref, which can differ from the tested candidate.
Scheduled main qualification is never a substitute for this exact-candidate gate.

See GitHub's [required-check behavior](https://docs.github.com/en/pull-requests/how-tos/merge-and-close-pull-requests/troubleshooting-required-status-checks),
[event/source semantics](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows),
and [PR file pagination](https://docs.github.com/en/rest/pulls/pulls#list-pull-requests-files).
