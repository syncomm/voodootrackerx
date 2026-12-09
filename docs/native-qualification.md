# Manual physical native admission

Full native PR qualification uses the approved external foreground executor on a
physical arm64 Mac. Ordinary hosted `basic-checks`, `macos-checks` and ROWSTACK1
default-worker ASan remain mandatory. This is a maintainer-enforced admission
rule, not a GitHub required status or an attestation against a compromised host.
The [workload policy](design/native-ci-workload-recommendation.md) owns scope and
the retained weekly/manual hosted runs. Retired R1 remains inactive.

## Scope and approval

Use the unchanged `.github/scripts/native-workload-policy.py` classifier for the
complete PR scope. Only its verified `README.md` / canonical `docs/**/*.md`
Markdown-only result can avoid full native qualification. Retain its head/base,
complete paginated file list, immutable comparison and decision receipt. Renames
check both paths; deletes retain their path. Missing or uncertain evidence means
full qualification. CI policy, workflow, test and tool changes require their own
reviewed full admission. There are no broader risk-based exemptions.

Before execution, the maintainer approves a concrete immutable request containing:

- Same-repository PR identity, exact head SHA/tree, base SHA, actual merge base,
  synthetic integration SHA/tree and valid ordinary-CI result.
- Qualified source: the head only when its tree equals the integration tree;
  otherwise qualify the actual integration or stop for integration review.
- Independently pinned external executor/verifier, helper, exact named rosters,
  environment, supported SwiftPM adapter and both XCTest runner aliases.
- Privately supplied verified-host SSH identity, existing trusted shared login,
  approved persistent ledger identity/path, fresh nonce and output locations.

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
   no automatic recreation, lease stealing or retry. Preserve any recorded history
   discontinuity. Preparation and execution share the original 5,400-second
   ceiling, including transfer. Use separate fresh preparation and native nonces
   under that same deadline. Approve discovered rosters before running methods.
4. Execute all required gates below. Preserve exact source maps before/after,
   compiler/response/object/image bindings, actual process identity, ASan options,
   initializer and Loop proofs, commands, timings, raw results and shutdown state.
5. Pin the first intact evidence return and manifest, including red/partial
   results. Replay with the independently preapproved verifier in a separate
   controller process. Do not repair parsers/pins after the run or replace failed
   evidence with a later attempt. Record human disposition; publish no synthetic
   GitHub success and introduce no automatic hosted fallback, retry or dispatch.

| Required gate | Current baseline |
| --- | --- |
| Selected app / package Debug ASan | 103 / 69 exact named cases |
| Full optimized app with existing DEBUG test hooks | 1,920 exact named cases |
| Full optimized package, DEBUG off and testable | 1,018 exact named cases |
| Optimized guard controls | Four actual SIGTRAP outcomes |
| Ordinary optimized product | DEBUG off, non-ASan, XCTest-free |

Preparation discovers 1,920 app and 1,033 package Debug cases without executing
test methods. The post-song-tail regressions add one exact named app case and one
unconditional package case; selected ASan remains 103/69. Earlier release-policy
and F00 additions retain their accepted selectors.

No failure, skip or expected failure is accepted. Update counts only with a
legitimate reviewed selector delta; counts alone never replace exact rosters.
Physical failure or missing provenance blocks admission. Preserve and assess any
hosted red; a physical pass neither relabels it nor proves an environmental cause.
New or unexplained failure families require explicit regression disposition.
Never retry until green. The existing incident-specific manual admission rule
applies until the policy cutover; historical failed artifacts remain evidence.

Human approval, musical acceptance where applicable, and maintainer review/merge
remain required. Ordinary physical runs do not satisfy strict global idle/cold
qualification or VTX-D1-001. #566 remains OPEN; backend freeze and v0.5 remain HOLD.

## Policy-change bootstrap and cutover

The adoption PR itself uses the currently adopted admission rule and live-main
workflow semantics until merge. Its YAML change cannot certify itself or prove
that the existing PR event will not run. After submission authorization, bind the
actual submitted head/integration, require ordinary CI and one complete physical
candidate qualification with the pinned external tools, and preserve any automatic
hosted attempt without retry. No extra shadow-main workload is needed for this
trigger change. Independently review changed tool behavior before execution.

After maintainer merge, inspect the default-branch trigger configuration and
ordinary CI. Preserve the weekly cron and explicit-SHA manual workload; do not
dispatch a hosted run merely to demonstrate scheduling. Any future GitHub status
integration, settings change or broader exemption requires a separate decision.
