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

Expected: seven checks per edition, covering checksum rejection, package layout, existing installation protection, WhatIf and uninstall. Then manually launch the installed package in each edition and verify colors, Tab, Ctrl+R and history; the tests do not simulate terminal interaction.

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

## V0.5.4 asynchronous discovery acceptance

Run `tests/Test-AsyncDiscovery.ps1 -Root $root` in both editions. This suite exercises the same asynchronous path selected by Start.ps1, with controlled PATH and a dedicated PSModulePath containing a real module manifest with explicit exports. It checks launcher syntax, actual binder behavior for a single formal parameter versus a common-parameter prefix, initial scheduling, neutral incomplete catalog, actual external command discovery, preservation of main-runspace commands, function changes without a new full scan, stale worker rejection after PATH change, and completed-worker disposal. Additional checks cover a real external PowerShell script, discovery and retention of an available module export, and absence of module import side effects. The probe scripts are not executed. The worker emits phase markers and native/module timings, including the last observed stage on timeout. The 35-second worker wait is unchanged. The async suite now has 23 assertions per edition (268 checks total across all suites). The timeout in the test bounds the wait; CI also has a step timeout. The existing 98 semantic, six synchronous discovery and seven installer checks per edition remain required.

Manually launch both editions using the staged Start.ps1. Run `Get-SemanticCacheStatus` and then another command after the background scan completes; confirm `catalogReady`, `workerPending`, `workerDiscards`, `workerFailures`, `lastInventoryMs`, and actual command/parameter colors. Measure prompt latency both with and without a due refresh, and report worker scheduling and publication times separately. Initial or changed-environment name validation is temporarily neutral. Worker completion is observed at a prompt, not while typing. The original Measure-Semantic script measures the synchronous baseline, not this new path.
