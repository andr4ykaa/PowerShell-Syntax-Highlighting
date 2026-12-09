# V0.5 development acceptance checks

V0.4.0-alpha is the published fallback. V0.5 is a development candidate.

## Build and regression tests (Windows)

Install PowerShell 7.2+ (a supported PowerShell 7 release is recommended), Git, .NET 8 SDK and InvokeBuild in PowerShell 7. Build in a fresh root. Both test processes must exit 0.

```powershell
$root=Join-Path $env:TEMP ('pshl-v05-'+[guid]::NewGuid().ToString('N')); pwsh -NoProfile -File .\Build.ps1 -Root $root
```

```powershell
powershell.exe -NoProfile -NonInteractive -File .\tests\Test-Semantic.ps1 -Root $root; if ($LASTEXITCODE -eq 0) { pwsh -NoProfile -NonInteractive -File .\tests\Test-Semantic.ps1 -Root $root }
```

V0.5.1 passed 45 checks per edition and V0.5.2 passed 65. V0.5.3 CI fix expects 98 semantic checks plus six real-discovery integration checks per edition. The three executable-probe assertions moved to the discovery suite, and three additional integration assertions were added. These cover the cache, actual parser tokens, module version and the actual GetTokenColor method, but not terminal pixels or the full upstream test suite.

## Interactive smoke tests

Open both shells independently (exit each before starting the next):

```powershell
powershell.exe -NoProfile -File (Join-Path $root 'Start.ps1')
```

```powershell
pwsh -NoProfile -File (Join-Path $root 'Start.ps1')
```

| Test | Expected |
| --- | --- |
| `$PSVersionTable.PSVersion` | Correct shell edition/version |
| `(Get-Module PSReadLine).Version` | 2.4.5 |
| `[Microsoft.PowerShell.PSConsoleReadLine].Assembly.Location` | Patched build directory |
| `whoami`, `Get-Process`, `ls` | Green |
| `whoamiaaaaa`, `zznotacommand918273` | Red before Enter |
| `Get-Process \| Select-Object` | Both command tokens green |
| `Get-Process \| zznotacommand918273` | Second command red |
| `WHOAMI` | Green |
| Define a function then run `Update-SemanticCommandCache` | New function recognized |
| Tab, Ctrl+R, history predictions | Remain functional |
| Quoted, relative and module-qualified commands | No semantic verdict required |
| New terminal tab | No debug banner |
| Rapid typing | No noticeable typing stalls |

No profile or installed system module should be modified. Do not tag V0.5 until both editions pass CI and manual checks. Core interactive launch requires 7.3+.

## Installer acceptance (v0.4 package format)

Use the already verified fresh build root and a new package directory.

```powershell
$out=Join-Path $env:TEMP ('pshl-package-'+[guid]::NewGuid().ToString('N')); & .\scripts\New-Package.ps1 -BuildRoot $root -Output $out
```

```powershell
powershell.exe -NoProfile -NonInteractive -File .\tests\Test-Installer.ps1 -Package $out
```

```powershell
pwsh.exe -NoProfile -NonInteractive -File .\tests\Test-Installer.ps1 -Package $out
```

Expected: eight checks per edition, covering checksum rejection, package layout, existing installation protection, WhatIf and uninstall. Then manually launch the installed package in each edition and verify colors, Tab, Ctrl+R and history; the tests do not simulate terminal interaction.

## V0.5 parameter and settings acceptance

In both isolated shells type these examples without executing them: `Get-Process -Name`, `Get-Process -Na`, `Get-Process -NoSuchParameter`, `Get-Process | Select-Object -NoSuchProperty`, `git -NoSuchParameter`. Unknown parameters of the supported cmdlets should be red, valid/prefix/native parameters should retain normal parameter color. Use Ctrl+C to clear the line. Check `[Microsoft.PowerShell.PSConsoleReadLine]::SemanticParameterCommandCount()` is nonzero. Use `Update-SemanticCommandCache` after redefining a command. Test an edited config file and restart, then restore the original config. Verify the installed helper script is present. The metadata tests cover eligible imported built-in cmdlets and alias chains; they do not claim a full PowerShell binder or exhaustive rendering coverage.


## V0.5.2 metadata and benchmark acceptance

Type `gps -Name`, `gps -NoSuchParameter`, `Get-Service -Name`, `Get-Process -In`, and `git -NoSuchParameter` without executing them. Verify exact names, aliases, ambiguous prefixes and neutral native flags. `Get-Content` and provider-sensitive aliases remain neutral when dynamic metadata is unsupported. Check the coverage count before and after importing a standard module. Test a shadowed alias or cmdlet and refresh the cache.

Run `pwsh -NoProfile -NonInteractive -File .\tests\Measure-Semantic.ps1 -Root $root` and repeat in Windows PowerShell 5.1. The benchmark reports metadata collection, snapshot construction, and AST classification (including reflection overhead, excluding parsing and console rendering). Values are observations, not hard CI latency gates.


## V0.5.3 cache acceptance

Run the usual semantic and installer suites on both editions. The semantic suite adds cache initialization, bypass, stable inventory, alias retarget, shadowing, function addition/removal, PATH changes, periodic executable discovery/removal, forced refresh, validation toggling, configuration and diagnostics. The temporary `.cmd` probe is never executed.

Run `tests/Measure-Semantic.ps1 -Root $root` on both editions. Defaults: 10 full-refresh samples, 10,000 AST analyses and prompt gate measurements, and 1,000 AST warm-up iterations. Previous V0.5.2 component timings are retained for comparison. `initialRefresh_ms` includes the first complete cache helper call after the component benchmark (not a cold shell startup); `forcedRefresh_ms` measures the real forced update; `unchangedDueCheck_ms` measures inventory discovery and the no-rebuild branch; `promptGate_us` measures the same deadline/counter logic used before invoking the helper, not the full host rendering of the prompt. The benchmark fails if the supposedly unchanged environment actually invalidates either snapshot. With only 10 refresh samples, P95 is effectively the maximum sample; do not overinterpret it.

Inside each isolated interactive shell, run `Get-SemanticCacheStatus`, issue several commands, and inspect the status again after at least `refreshSeconds` seconds. `skipped` and `unchangedChecks` should increase; `fullRefreshes` should not increase until a genuine invalidation or periodic full scan. Run `Update-SemanticCommandCache` to verify forced refresh. To measure a due prompt including host output, set `$global:PshlCacheState.NextCheckUtc=[datetime]::MinValue` and run `Measure-Command { $null=prompt }` in the same input line. Repeat after warming up; compare a not-due prompt, and report any visible stalls. Do not equate this synthetic invocation with keystroke latency.

Default fast check: 15 s, full scan: 120 s. A file added to an unchanged PATH is discovered on the next periodic scan (or manual refresh), not immediately. V0.5.3 baseline uses the active runspace for full scans. Targets (not verified): unchanged due check P95 <= 10 ms, AST classification P95 <= 25 us; prompt gate P95 <= 5 ms. If targets fail, report the measured results rather than claiming success.

## V0.5.3 CI discovery isolation

Run `tests/Test-Semantic.ps1` and `tests/Test-Discovery.ps1` with `-Root $root` in both editions. The semantic suite injects a bounded name-discovery provider for cache invalidation tests; real imported inventory, metadata and C# snapshots remain exercised. This is a deterministic logic test, not a full-host latency test. The discovery suite uses the default production provider for exactly three full scans with a temporary PATH and the edition's built-in module path. The probe is not executed. Environment variables are restored in finally blocks. Full host-environment discovery performance is still measured separately by `Measure-Semantic.ps1`. Assertion timings are elapsed time since the prior assertion, not individual function timings. BEGIN/END refresh markers expose slow calls. CI limits each semantic step to three minutes and each integration step to four minutes (overall job timeout remains 20 minutes). These bounds are safety limits, not benchmark goals.

## V0.5.4.1 discovery hardening acceptance

Run `tests/Test-AsyncDiscovery.ps1 -Root $root` in both editions. It uses a real isolated executable/script and module fixture with explicit exports, and checks binder behavior, initial partial colors, absolute-root cd invariance, relative-root invalidation keys, main-runspace updates, stale result rejection, active child cancellation, independent CLR timeout while no prompt is polled, same-key catalog retention, retry backoff, manual recovery, and process cleanup. No discovered command is executed. The timeout fixture deliberately delays a separate test child; it is not evidence that a real module scan is slow or fast. Package installation must include the worker script as a required file. Run all existing semantic, synchronous discovery and installer suites.

`tests/Measure-DiscoveryEnvironment.ps1 -Root $root -SystemModulesOnly` uses the real `$PSHOME\Modules` directory and the original PATH, not the synthetic fixture. CI runs this as a required Windows PowerShell 5.1 step. A failure is not suppressed. Without `-SystemModulesOnly`, the script preserves the actual PSModulePath and PATH; run both editions locally for full-environment acceptance. It reports the last observed stage and timings, and exits nonzero on timeout or failure. A passing run on one environment does not establish a universal bound on `Get-Module -ListAvailable`.

Manually launch both editions using the staged Start.ps1. Check real colors while the worker is pending, then after publication. Run `cd` with absolute search roots, check that workerStarts and catalogReady do not change, then change PATH and verify only unresolved names go neutral. Test normal shell exit during an active scan. Capture `Get-SemanticCacheStatus` (including workerTimeouts, workerCancels, lastWorkerPhase, retryAfterUtc), prompt latency and publication timing. The old Measure-Semantic script measures the synchronous baseline. Abrupt parent-process termination, wildcard export completeness, full interactive rendering and other audit items remain open. No Windows execution was performed in the patch authoring environment.

## V0.5.4.2 catalog protocol acceptance

Run `tests/Test-DiscoveryProtocol.ps1 -Root $root` in both editions (also required in CI). The production PowerShell writer and C# reader roundtrip 40,001 records in a binary file larger than 2 MiB, including Unicode, an empty module name and an embedded separator. Invalid headers, versions, timings, counts, truncated records and trailing data must fail closed; an empty valid catalog is accepted. Timings are observational, not a production latency claim. The async suite additionally requests a nonexistent working directory with absolute search roots, and uses a worker filename containing spaces and an apostrophe. The semantic classification tests now use the actual GetTokenColor hook instead of the removed legacy predicate. The real system-module diagnostic remains required.

## V0.5.5 AST scope and binder acceptance

Run `tests/Test-AstScope.ps1 -Root $root` on both editions; CI includes both. The existing 346 baseline assertions must still pass (multi-statement parameter expectation is intentionally updated to red). The new suite exercises the real parser and GetTokenColor method, distinct token offsets, compound constructs, deferred blocks, declarations and scope mutations, alias chains and arbitrary functions, and real cache publication after alias retargeting. The binder differential executes only fixed safe advanced-function calls defined in the test itself, comparing successful binding, ambiguous prefixes and unknown names with renderer verdicts. Production function metadata remains excluded. No input under test is evaluated by the classifier.

The suite prints median/P95/max timings for pre-parsed simple, compound and scope-barrier ASTs (reflection included, parsing, console output and cache refresh excluded). These are observations, not a hard latency gate. Compare against the V0.5.3 baseline cautiously. Perform interactive checks on both shells for assignment, multi-statement, nested expression, conditional, and mutation/deferred cases. This does not establish full interpreter correctness or real keystroke latency.

## V0.5.5.1 AST UX regression acceptance

The AST suite now expects 111 assertions per edition (568 total with the 346 baseline checks, excluding environment probes). Verify that inert blocks do not poison outer commands, direct callbacks with explicit mutations still suppress uncertain verdicts, the narrow ToString cases retain validation, and known command names stay green while uncertain misses stay neutral. Literal file operations in FileSystem must not suppress unrelated parameters or unknown-command errors; provider-qualified/dynamic paths, non-filesystem contexts, relative search roots and pipeline-fed paths remain barriers. The real-inventory checks verify the compiled Remove-Item marker and stock mkdir, replace mkdir only within the isolated test process, restore it, and verify provider context changes even on the fast gate. No destructive sample commands are executed. The nine real binder comparisons and pre-parsed AST benchmarks remain. Full Windows execution remains required.

## V0.5.5.2 prompt context acceptance

The staged launcher always calls Update-PshlCache before displaying the prompt. Its internal gate still skips discovery when not due; provider and cached absolute-root context are refreshed first. Test-AstScope extracts and invokes the real staged prompt body with a future deadline and checks FileSystem -> Alias: -> FileSystem and absolute -> relative -> absolute PATH changes, without entering discovery. It reports a 500-call average for the not-due helper (no host output); this is not a full prompt or keystroke benchmark. Expected 121 AST assertions per edition, 588 total excluding environment probes. Windows execution pending. Other snapshot changes still follow the ordinary refresh policy.

### V0.5.6 metadata acceptance

Run `Test-MetadataCoverage.ps1 -Root $root` in clean Windows PowerShell 5.1 and PowerShell 7 processes, followed by every existing suite and installer checks. The original V0.5.6 suite had 66 assertions per edition (720 total); V0.5.6.1 expects 102 assertions per edition (792 total, not counting separate real-environment probes). One existing dynamic-alias assertion changes from exclusion to partial coverage; its no-false-error renderer regression remains unchanged. The new suite checks marker order and replacement, production AST function metadata, literal aliases, real advanced binder results, ordinary-function unbound arguments, a dynamicparam execution counter, real filesystem Get-Content -Raw, imported script-module functions, synthetic non-stock compiled CmdletInfo reflection, same-name function replacement, alias inheritance, memo pruning, and diagnostics. Dynamicparam may run only in the explicit binder fixture call, never in discovery or rendering. This is not a real third-party compiled-module integration test.

Re-run `Measure-DiscoveryEnvironment.ps1` for the system-only PS 5.1 and full user environments in both editions, comparing `lastInventoryMs`, `lastMetadataMs`, `parameterCommandNames`, `completeParameterCommandNames`, and `partialParameterCommandNames` against the previous iteration. Re-run the AST benchmark in `Test-AstScope.ps1`; expanded inventory and metadata costs may increase. No new runtime or performance results are asserted before the Windows run.

### V0.5.6.1 audit regression

Re-run the complete suite in both editions. The metadata suite adds rich advanced-function binder comparisons, partial fallback for unsupported validation/remaining arguments, stable compact identity checks, and a 64-function stress test (about 1 MiB of function source). The stress test checks key size, same-length replacement and removal; it prints inventory timings without a CI latency threshold.

For a comparable A/B run, use `tests/Measure-FunctionInventory.ps1 -Root $oldRoot` and `tests/Measure-FunctionInventory.ps1 -Root $root` in separate clean processes of the same edition, with identical fixture count and body size. It uses actual unchanged-due cache updates with a bounded full-discovery provider, measures key length (UTF-16 payload only), median/P95/max, GC collection deltas and current-thread allocation if the runtime exposes that API. PS 5.1 may report null allocated bytes. These measurements do not measure total process RAM or full console rendering. Repeat on the same host and compare distributions rather than imposing a flaky CI gate. AST P95 debt is separate and remains open.


### V0.5.7 profile integration acceptance

Run `Test-ProfileIntegration.ps1 -Root $root` in clean Windows PowerShell 5.1 and PowerShell 7 processes. Expected 38 profile assertions per edition, 10 installer assertions per edition, and 872 total local assertions including the unchanged V0.5.6.1 regression suites (excluding separate environment probes). The test checks the staged scripts and actual ReadLine hook order, Windows path deduplication, bundled-assembly refusal in a child (or an alternate copy of the staged module when no bundled PSReadLine exists; the latter tests path conflict only), Core startup configuration import in a separate child, user helper conflict refusal, real custom prompt/key/history/color preservation, idempotent activation, global function discovery through the module hook, provider changes, LASTEXITCODE, worker/event cleanup, syntax-only fallback, reactivation and selective color restoration. It does not modify real profile files; hashes before/after are compared. The Desktop child startup selection and actual native-profile execution still need interactive verification; CI avoids invoking arbitrary runner profiles. No performance guarantee is inferred from this suite.

Manually run `& "$root\Start.ps1" -UseProfile` from each edition with a real profile (e.g. Oh My Posh / Starship). Confirm the original prompt and bindings are preserved, exact staged DLL path, profile functions visible to semantic discovery, and the same valid/invalid command/parameter colors. Check `Get-SemanticCacheStatus`, switch to Alias: then back to FileSystem, check status again, and invoke `Disable-SemanticHighlighting`; verify the worker is stopped, colors revert selectively and the prompt remains unchanged. Repeat with `-PreserveColors` and with the original isolated launch. Test an optional direct Core terminal configuration if desired. Verify the parent PSModulePath is restored on child exit and no real profile file has changed. Close all test sessions before uninstalling.

V0.5.7.2 test-only correction: the intentional Get-SemanticCacheStatus name collision runs in a disposable child with the exact staged module. The child checks refusal, preservation of the user function and absence of profile registration. The parent checks its name is clear before positive activation. No test is skipped and the assertion count remains 38 per edition. Windows runtime validation pending.

V0.5.7.3 test-only correction: run the isolated name-collision fixture before narrowing the parent process environment for cache tests. Print the actual caught error, user function result, and registration state; preserve terminating child exception diagnostics. No assertion removed; Windows re-test required.

V0.5.7.4: Desktop passed all 38 profile assertions using the alternate DLL conflict fixture. Core passed assertions 1–9, then configuration generation rejected ModulesToImport. Use an explicit string[] in both launcher and test. Re-run both editions; keep the exact staged DLL assertion. A script-only staged Start.ps1 replacement is sufficient for this patch; no DLL changes. Native profile startup remains unverified.
