# Review of v0.5.3 and v0.5.4 scope

Baseline: main ae1d914, PR #6. All items below are review findings, not claims that Windows runtime tests have passed for v0.5.4.

| Finding | Disposition |
| --- | --- |
| PrefixMatch formal/common precedence | Do not remove blindly. PowerShell's MergedCommandParameterMetadata.GetMatchingParameter has exact matching and a sole declared-formal preference when tryExactMatching is true. The real Get-Process -In can also match IncludeUserName. Added safe actual binder probe in both editions; any mismatch must be investigated. |
| Complex AST | Confirmed coverage limit. Do not blanket-validate nested scriptblocks: local declarations, aliases, runtime scope, invocation order and parameter binding can invalidate the snapshot. Next iteration: scope-aware conservative traversal, explicit regression cases. |
| Synchronous broad discovery and duplicate inventory | Confirmed. v0.5.4 launcher schedules discovery in a separate runspace and publishes merged results only on main runspace. Old synchronous path remains for baseline tests. Due inventory and metadata are still synchronous. |
| Metadata coverage | Confirmed intentional conservative limit. Add partial knowledge for dynamic commands (unknown stays neutral), then eligible functions and third-party cmdlets with scope invalidation. Do not assume arbitrary metadata discovery is side-effect-free. |
| Failure clears snapshots | Improved worker-specific transient failure handling for unchanged key. Key changes invalidate old catalog; unexpected main-runspace failures still fail open. |
| Daily driver | Confirmed launcher is explicitly isolated; add opt-in profile/prompt/keybinding integration as separate compatibility work. Do not replace default installed shell silently. |
| Static snapshots | Immutable dictionary publication is not inherently a data race, but process-wide state is not runspace isolation. Worker must never publish; multi-host/runspace ownership remains open. |
| Regex build patches/staging | Confirmed maintenance issue. Pinned upstream plus match counts limit drift; plan git apply and explicit build lifecycle. |
| JSON | Confirmed strict parser; introduce field-local validation and forward compatibility, document JSON comments separately. |
| Tests and benchmarks | Reflection tests cover classifier and color method, not the full interactive rendering cycle. Added parser smoke check and async integration. Need real console acceptance and direct classifier benchmark. CI isolation intentionally does not prove broad-environment latency. |
| Documentation | Consolidate current specification and move history into CHANGELOG before release. |

## Release gates

- Both PowerShell editions: build, semantic, discovery, async, installer and interactive acceptance.
- Real environment measurements: startup, due inventory, worker scheduling and result publication, prompt latency and coverage.
- Differential binder tests before changing ambiguous parameter semantics.
- Security review of actual release artifact and documented sandbox attribution; no detector suppression.

## CI follow-up (PR #7)

Both Windows PowerShell 5.1 async integration jobs timed out waiting for the first worker. The exact blocking operation was not observed. Split native discovery from available-module export inspection, use an explicit manifest fixture instead of the full engine module tree, and add worker phase diagnostics. The runtime still uses the real background discovery path; no mocked worker or relaxed timeout. Broad user-environment performance and hard cancellation remain open.
