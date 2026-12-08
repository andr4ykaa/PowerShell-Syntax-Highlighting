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

## Follow-up audit / V0.5.4.1 (base main fa854c8)

- Confirmed: absolute search roots must not include CWD in the discovery key. Relative search roots still depend on the filesystem location.
- Confirmed: clearing the name snapshot was not a partial-state design. Publish main-runspace commands with a completeness bit in the immutable C# snapshot; unknown names are neutral until full publication.
- Confirmed: unbounded in-process runspace cancellation was a lifecycle risk. Replace it with a same-edition child process and a CLR deadline guard independent of prompt polling. Superseded children are terminated; result publication remains generation-checked and main-runspace-only. Normal engine exit attempts cleanup; forced parent termination is not guaranteed.
- Added real-system-module diagnostic in CI and full-environment local diagnostic. The original 5.1 timeout was not attributed to a specific call, and no claim is made that module enumeration itself is faster. A timeout is a visible failure with phase information and retry backoff, not a passing diagnostic.
- Unresolved: completeness of wildcard exports, scope-aware AST, function and dynamic metadata, profile integration, build staging, JSON policy, and real interactive acceptance. The independent timer and process implementation need Windows validation before merge.

## V0.5.4.2 follow-up (cumulative hardening patch)

- Replace large result JSON with a versioned binary UTF-8 catalog. Small environment requests still use JSON. The writer publishes by rename after close; the reader checks header, finite nonnegative timings, feasible count, complete records and EOF. This avoids the Windows PowerShell 5.1 JSON serializer size limit on catalog results.
- Share the relative-root predicate between the discovery key and request; use a stable worker working directory and skip Set-Location for absolute roots.
- Capture the helper directory when loaded; use ProcessStartInfo.ArgumentList on modern .NET and quoted absolute file arguments on .NET Framework. Remove the obsolete private predicate; test the actual renderer hook. Count installer assertions dynamically.
- Add >2 MiB protocol and malformed-file checks in both editions, a missing-cwd test and a path with spaces/apostrophe. Keep real system-module diagnostic and watchdog tests. Windows build/runtime and full user-environment performance remain unverified. Wildcard export completeness, AST, metadata coverage, profile integration, build staging and configuration policy remain open.

## V0.5.5 (base 4804a6c, merged PR #8)

- V0.5.4.2 acceptance evidence: 346 local checks, three real-environment probes, both CI runs, PS 5.1 visual checks and both editions' cd/lifecycle checks. PS 7.7 visual checks were not independently recorded for that build.
- Replace single-pipeline gate with AST traversal of the current script block's execution context. Deferred scriptblock bodies are not validated against the interactive scope. Guard explicit declarations, provider writes, member invocations, parser error nodes, and compound inputs with recognized mutators, dynamic invocation or arbitrary known functions/filters; withhold semantic verdicts on uncertain input. Alias chains are taken from the imported inventory, including metadata-ineligible aliases. This is a conservative syntactic policy, not full scope/dataflow analysis.
- Retain all baseline suites, update the formerly skipped multi-statement expectation, add AST/renderer regressions, actual binder comparison and pre-parsed benchmark. Windows execution pending.
- Still open: arbitrary runtime effects/unknown commands, deferred scopes, wildcard exports, dynamic/function/third-party metadata, profile integration, build staging, configuration and security review. No worker/IPC/launcher redesign in this iteration.

## V0.5.5.1 (AST UX review)

- Filter nested AST nodes by nearest ScriptBlockAst before accumulating resolution effects. Inert scriptblock values do not poison the outer input; directly supplied callbacks retain explicit mutation barriers. Narrow parameterless ToString exceptions address the reported routine use cases without exempting arbitrary member calls.
- Keep known names green when parameter validation is withheld; keep uncertain misses neutral. The partial-catalog policy from V0.5.4.2 is unchanged.
- Recognize simple literal-path filesystem operations only with verified stock cmdlets/stock mkdir, absolute search roots and current FileSystem provider. Follow alias targets from inventory; include mkdir definition in fingerprint. No blanket trust of arbitrary functions. Dynamic paths, provider-qualified paths, relative search roots, pipeline input and Pop-Location remain conservative. This does not model filesystem mutation or custom method side effects.
- Extend the AST suite by 35 assertions per edition, including real inventory and provider-gate checks. All runtime results are pending; no scanner, IPC, launcher or build redesign in this patch.

## V0.5.5.2 (prompt context review)

- Remove the redundant outer prompt deadline gate. Update-PshlCache refreshes provider and search-root context before its own gate; ordinary prompts do not rescan. The staged prompt body is exercised on both provider and PATH transitions with discovery not due. Ten net additional assertions per edition. Windows runtime validation pending. No claim that all alias/function mutations are visible immediately.
