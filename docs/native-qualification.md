# Manual physical native admission

Full native E/F qualification uses the approved external foreground executor
on a physical arm64 Mac. E/F requires ordinary hosted checks and ROWSTACK1
default-worker ASan. The [workload policy](design/native-ci-workload-recommendation.md)
owns lighter PR scopes, eligibility for reuse of sealed physical evidence and
the full weekly/manual hosted runs. The maintainer enforces admission in merge
review.

## Scope and approval

Use `.github/scripts/native-workload-policy.py` for the complete PR scope.
Retain the head/base, complete paginated file list, immutable comparison and
decision receipt. Renames check both paths. Deletes retain their path.
Uncertain scope requires E. An unbound source blocks admission.

The maintainer approves one immutable campaign packet before preparation. The
approval identifies the exact packet SHA-256 and covers both phases under the
same deadline. Bind all of the following.

- Same-repository PR identity, exact head SHA/tree, base SHA, actual merge base,
  synthetic integration SHA/tree and successful ordinary CI and ROWSTACK1.
  If the event checkout and live integration differ, include both exact
  identities, matching trees and ordered parents, and explicit review of their
  equivalence in the packet.
- Qualified source: the head only when its tree equals the integration tree;
  otherwise qualify the actual integration or stop for integration review.
- Independently pinned external executor/verifier, helper, exact named rosters,
  environment, supported SwiftPM adapter and both XCTest runner aliases.
- Privately supplied verified-host SSH identity, existing trusted shared login,
  approved persistent ledger and checkpoint, one execution authority, two
  fresh phase nonces and output locations.
- The qualification scope receipt, exact named roster deltas and their basis,
  absolute deadline and measured allowance for preparation, execution, evidence
  return, independent replay and sealing. Set a minimum remaining time for each
  phase and stop before starting a phase that cannot finish in that time.

Keep private operational inputs and artifacts outside Git and hosted CI. The
approved external tooling supplies execution and replay; this runbook does not
install a runner, daemon, signing service, account or network configuration.

## Execution and evidence

1. Re-read live PR/base/head/integration and ordinary CI. Re-evaluate changed
   identities; never silently transfer a receipt to a different source. Check
   effective required checks/rulesets and stop on a policy conflict without
   changing repository settings.
2. Verify strict SSH host identity and BatchMode with forwarding disabled. Match
   physical hardware, non-VM/non-Rosetta execution, toolchain/device/session,
   adapter and XCTest aliases to the approved pins. Use a clean stable workspace
   and its canonical `build/` and `.build` locations.
3. Use the approved durable ledger outside worktrees and exclusive single-use
   admission. Verify a clear lease and exact owned-process quiescence. Missing
   state, duplicate nonce, unknown ownership and interrupted execution fail closed;
   no automatic recreation, lease stealing or retry. Preserve any recorded
   history discontinuity. The 5,400-second ceiling covers transfers, independent
   replay and sealing. The independent controller verifies the first preparation
   return, including source, actual discovery images and zero executed methods.
   Exact roster agreement advances the approved campaign to execution. Changed
   bindings, any roster difference or unavailable proof stops it.
4. Execute all required gates below. Preserve exact source maps before/after,
   compiler/response/object/image bindings, actual process identity, ASan options,
   initializer and Loop proofs, commands, timings, raw results and shutdown state.
5. Pin the first intact return and manifest, including red or partial results.
   Replay in a separate controller process with the preapproved verifier and seal
   on both hosts within the deadline. Preserve the original tools, pins, results
   and adverse dispositions. Publish no synthetic success or fallback run.

| Required gate | Current baseline |
| --- | --- |
| Selected app / package Debug ASan | 103 / 69 exact named cases |
| Full optimized app with existing DEBUG test hooks | 1,942 exact named cases |
| Full optimized package, DEBUG off and testable | 1,020 exact named cases |
| Optimized guard controls | Four actual SIGTRAP outcomes |
| Ordinary optimized product | DEBUG off, non-ASan, XCTest-free |
| Applicable physical Debug actual-host gate | Both exact [actual-host cases](design/native-ci-workload-recommendation.md#actual-host-checks), non-ASan with independent replay |

Preparation discovers 1,942 app and 1,035 package Debug cases without executing
test methods. The three added app selectors in both configurations cover the
tracker protected chord, physical preview release and loaded/active Loop
routes in `AppDocumentEditTests`. The existing tracker effect-display case remains.
The two empty-cell storage regressions run in both package configurations.
The selected ASan roster remains 103/69. Earlier release-policy
and F00 additions retain their accepted selectors.

No failure, skip or expected failure is accepted. Update counts only with a
legitimate reviewed selector delta; counts alone never replace exact rosters.
Physical failure or missing provenance blocks admission. Preserve and assess any
hosted red; a physical pass neither relabels it nor proves an environmental cause.
New or unexplained failure families require explicit regression disposition.
Never retry until green. Historical failed artifacts remain evidence.

Musical acceptance where applicable and maintainer review/merge remain required.
Strict global idle/cold and VTX-D1-001 retain their own gates. #566 tracks
nonblocking hosted reliability within the qualified physical scope.
The [Phase 2 exit gate](roadmap.md#current-target--exit-gate) records the v0.5
publication and backend freeze status.

## Reusing sealed physical evidence

For an eligible [mechanical evidence-checker correction](design/native-ci-workload-recommendation.md#mechanical-evidence-checker-corrections),
bind the same-repository PR, base, head, integration tree and exact diff digest
to the successful hosted ordinary and ROWSTACK1 receipts. Identify the prior
qualified tree, seal and manifest digests, and each physical gate being credited.
Independently verify the seal and show equivalence for each credited gate across
product sources and dependencies, build inputs and options, fixture identities,
protected test sources and rosters, toolchain and physical device/session profile,
and applicable execution infrastructure. Match the relevant executor, runner
and capture/replay inputs. Record the unchanged inputs and raw result for each
credited gate alongside its original independent replay. Earlier evidence
must come from an accepted sealed qualification, satisfy the current
requirements and support the same claim under the corrected verifier.

Run each affected selector fresh from the submitted integration tree on an
approved native arm64 execution path through the corrected verifier. Use the
trusted base's selectors, invocation requirements, configuration, profile and
expected results. Include positive and negative tests that exercise the
corrected behavior and rejection of invalid evidence. Use independently pinned
verification to bind the fresh execution to exact source, command, toolchain,
test plan and images with pre- and post-execution identity checks. Replay the
raw result and verify its exact executed roster and applicable assertions.
Preserve the corrected verifier identity, raw evidence and independent replay
receipt in the approved evidence custody.

A bounded hosted arm64 diagnostic can supply the fresh result for a selector
whose proof is independent of a physical device or desktop session. Pin the
reviewed workflow and verifier invocation outside the candidate checkout. The
trusted base governs the selector, settings, architecture and assertions.
Bind the hosted job, workflow revision and exact source to the raw XCTest
result, application launcher and code image, XCTest image and executed test
plan. Independently replay the raw artifacts against those bindings. Selectors
that exercise physical host or device behavior retain the physical path.

Record Gregory's explicit approval of the exact diff, equivalence and evidence
digests with the admission record for that integration tree. Recheck all
bindings after any change. For future tooling-only corrections with missing
approval or proof for a required gate, use the full physical path. Where fresh
evidence requires physical execution, the applicable executor, packet approval
and custody rules still govern that run.

### PR #592 adoption evidence

Apply the [one-time adoption transition](design/native-ci-workload-recommendation.md#one-time-adoption-transition-for-592)
only with Gregory's explicit approval bound to the final base, head,
integration tree and diff. Authenticate the passing ordinary and ROWSTACK1
receipts for that exact integration tree and execution configuration. Record
the positive and negative verifier results, the accepted #589 seal and raw
manifest, the equivalence bindings for every credited physical gate, and the
fresh arm64 Debug ASan PCM result and its independent replay. Keep the two
adverse #592 returns in custody with zero credited gates. Hold admission if
any proof is missing or any binding changes.

Resolve any held physical lease separately under this runbook before the next
required use of that physical lane. Hosted verification and ordinary
composition development continue under their applicable qualification scopes.

## Controller phase binding

Independently review and pin a copy of
`.github/scripts/native-campaign-approval.py` outside the candidate checkout.
Use it from the approved controller before handing each request to the existing
executor. It emits the existing request and its digest. Execution, exclusive
nonce admission, first-return pinning, replay and terminal sealing stay with
the established tools.

- The private `campaign` JSON uses schema 1 and scope `full-physical`. Supply the
  exact existing `prepare_request`, the `native` nonce, evidence and rosters
  destinations, `expected_named_rosters` for all six groups, and
  `minimum_remaining_seconds` for `prepare` and `native`. Its `proofs` bind the
  reviewed classification, hosted evidence, checkpoint, controller pins and
  roster delta digests and the single execution authority. Bind the checkpoint's
  `consumed_nonces` and held or retired `unavailable_nonces`.
- Supply `live` from fresh independent source, tool, physical profile and
  ledger checks, including the request fields listed in `LIVE_FIELDS`, verified
  proofs, ordinary and ROWSTACK1 verdicts, exact consumed nonces, clear lease and
  owned process quiescence. Repeat these checks at the native transition.
- For `native`, supply `--preparation` with the controller-verified
  `first_return`, discovery `review`, exact `discovered_named_rosters` and
  existing native `rosters` input. Bind the durable preparation manifest in
  `live`. Verify the source, raw discovery evidence and roster artifact with
  the existing tools before passing them to the binder.

Run `python3 -I -B native-campaign-approval.py PHASE CAMPAIGN APPROVED_SHA256 LIVE`
with the phase-specific proof and the maintainer's approved packet digest.
Retain the packet, proofs and per-request pins in private custody.

## Policy-change bootstrap and cutover

C16-02 uses the incumbent gate on its own integration through maintainer merge.
Bind the submitted head and integration, executed full ordinary CI and ROWSTACK1,
and one physical campaign with the two unchanged non-ASan Debug actual-host
methods inside its native phase. Retain their raw result and image separately in
the first intact return. Recheck the original assertions and deadlines using
independently pinned replay. Keep incumbent placement if that proof is unavailable.
Preserve all hosted attempts and qualify the actual integration once.

After maintainer merge, inspect the default-branch trigger configuration and
ordinary CI. Preserve the weekly cron and explicit-SHA manual workload; do not
dispatch a hosted run merely to demonstrate scheduling. Any future GitHub status
integration, settings change or broader exemption requires a separate decision.
