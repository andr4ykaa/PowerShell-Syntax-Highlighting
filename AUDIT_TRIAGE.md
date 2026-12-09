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

## V0.5.6 (base ecb8d13, merged PR #9)

- V0.5.5.2 acceptance evidence: 588 local automated checks, both CI runs, and six PS 7.7 visual checks. Separate PS 5.1 visual checks were not recorded. AST P95 target in PS 7 was exceeded; keep this technical debt visible.
- Introduce completeness markers for parameter metadata. Partial records retain normal syntax colors instead of red/yellow conclusions; exact names are retained without building unused prefix tables. Existing API rows remain compatible. The Get-Date ToString heuristic requires complete metadata as well as an unshadowed name.
- Inspect declared compiled parameters via CustomAttributeData for dynamic and non-stock cmdlets, and inspect imported function ASTs without executing DynamicParam or querying function Parameters. Complete function coverage is intentionally limited to a supported explicit CmdletBinding() grammar with actual common parameter rows; all other signatures are partial or omitted. The old trusted static cmdlet path is retained with an engine/GAC assembly-location check. No claim that this is a security boundary or full binder.
- Memoize function metadata by source fingerprint plus common parameter rows. Detect same-name function replacement and remove stale metadata; preserve alias-chain/shadowing rules. Add separate complete/partial coverage diagnostics and test real function binder against production metadata. The compiled non-stock branch is tested with a synthetic module-less CmdletInfo using a stock implementing type, not a separately compiled third-party DLL.
- Still open: safe provider-specific dynamic parameter enumeration, complete third-party binary metadata, wildcard/unloaded-module exports, richer AST attribute/parameter grammar and scope/type resolution, profiles, build staging, configuration and security review. New runtime tests, performance measurements and CI are pending.

## V0.5.6.1 metadata inventory review

- Replace function source strings in inventory and memo keys with process-local monotonic AST identities held by a ConditionalWeakTable. No source text extraction, hashing or strong AST keys on the due-check path. A newly allocated AST may invalidate even identical source, intentionally. This is an identity, not a portable content fingerprint.
- Expand the explicit CmdletBinding grammar for literal Mandatory, Position, ParameterSetName, pipeline flags, HelpMessage, ValidateSet, ValidateNotNull/OrEmpty, PositionalBinding and DefaultParameterSetName. SupportsShouldProcess uses the actual WhatIf/Confirm names and aliases from a complete trusted Stop-Process record; otherwise it stays partial. Unknown attributes, ValueFromRemainingArguments, dynamicparam, unsupported types and nonliteral options remain partial. Short type names are still syntactic heuristics. Name validation does not validate values or parameter-set combinations.
- Add rich binder differential tests and real imported inventory stress with 64 large function bodies; add an optional A/B due-check benchmark against the prior build. No Windows execution or measured speedup yet.
- AST renderer P95 debt remains open: no traversal/buffer changes here. The existing FindAll predicate is noncapturing; its enumeration and result allocation still warrant profiling. Do not mix AST algorithm changes into the metadata fix before establishing a comparable baseline.


## V0.5.7 profile integration (base 8fe0cfc, merged PR #10)

- V0.5.6.1 acceptance: 792 local assertions, both CI runs, repeat independent audit, interactive rich advanced function examples in PS 7.7. A/B inventory stress reduced measured allocations by 92.0% (PS 5.1) / 90.5% (PS 7.7); not a total-RAM measurement.
- Keep isolated launcher and add opt-in native-profile startup. Core preloads the absolute manifest with a default session configuration; Desktop relies on startup discovery priority and may refuse a conflicting loaded DLL. Never attempt to unload/replace the assembly or edit user profiles/system modules. Direct attach is only possible if the expected DLL is already loaded or no PSReadLine DLL is loaded. A plain ConsoleHost startup cannot universally activate a patched DLL from $PROFILE.
- Patch the pinned upstream module's PSConsoleHostReadLine after its status capture; no prompt wrapping, no profile replay. Refresh before input only in profile mode, preserving LASTEXITCODE and suppressing callback success output. The original isolated prompt remains unchanged except for module-path deduplication.
- Opt-in semantic colors, idempotent attachment, owned worker/exit-event cleanup and syntax-only fallback after disable. Owned global helper functions remain until process exit. Do not promise arbitrary third-party profiles, hostile/redefined helper commands, multiple runspaces or forced CLR unload. User profile changes to module path after startup are not continually rewritten.
- New profile lifecycle tests use real staged module and synthetic profile settings, a bundled-DLL conflict child (or, if the bundled module is absent, a separately copied staged module to verify path-conflict refusal without claiming a stock-DLL test), and a Core configuration-file child. These do not replace interactive native-profile startup tests. Windows builds and runtime tests pending. Build staging/cleanup, JSON config hardening, AST P95, dynamic provider parameters and wildcard exports remain separate tasks.

- V0.5.7.2: local Windows build succeeded; profile assertions 1–11 passed on Desktop, but the intentional global helper fixture remained visible after cleanup and blocked subsequent positive activation. Move the collision probe to a separate process, preserving production conflict refusal. Runtime re-test pending; no production files changed.

- V0.5.7.3: the isolated name-collision child returned exit 1 without a diagnostic. Move it before the positive fixture restricts module roots and add explicit failure diagnostics. The cause of the original exit 1 has not been established. Production code unchanged.

- V0.5.7.4: Desktop lifecycle suite passed 38/38; Core failed generating the startup PSSC after 9 passes. The upstream CombineHashTableOrStringArray directly casts object-array elements to string or Hashtable without unwrapping PSObject. The observed error is consistent with a wrapped manifest path; exact runtime element type was not measured. Explicit string[] conversion in both launcher and test avoids relying on untyped object-array conversion. The same fix is documented for direct startup. Windows re-test required; no semantic DLL changes.
