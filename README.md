# PowerShell Syntax Highlighting

[![Build and tests](https://github.com/andr4ykaa/PowerShell-Syntax-Highlighting/actions/workflows/ci.yml/badge.svg)](https://github.com/andr4ykaa/PowerShell-Syntax-Highlighting/actions/workflows/ci.yml) [![VirusTotal](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fandr4ykaa%2FPowerShell-Syntax-Highlighting%2Fbadges%2Fvirustotal.json)](https://github.com/andr4ykaa/PowerShell-Syntax-Highlighting/blob/badges/virustotal.md) [![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207.3%2B-5391FE?logo=powershell&logoColor=white)](https://learn.microsoft.com/powershell/) [![License](https://img.shields.io/badge/License-BSD--2--Clause-blue)](LICENSE) [![Release](https://img.shields.io/github/v/release/andr4ykaa/PowerShell-Syntax-Highlighting?include_prereleases)](https://github.com/andr4ykaa/PowerShell-Syntax-Highlighting/releases)

**Latest published release: v0.4.0-alpha. V0.5.7 profile integration is under development.**

Zsh-style command validation for Windows PowerShell. A small source patch for PSReadLine that highlights unknown command names in red while you type, before pressing Enter.

```powershell
whoami                   # known command: green
whoamiaaaaa              # unknown command: red
Get-Process              # known cmdlet: green
```

## Features

- Case-insensitive command-name lookup using a cached C# HashSet.
- Detects simple names of cmdlets, aliases, functions and external applications discovered by PowerShell.
- Preserves PSReadLine's normal syntax highlighting, completion and history predictions.
- Checks imported command and alias changes between commands (every 15 seconds by default), with a separate 120-second full-discovery interval and manual refresh.
- Isolated build and launcher, plus opt-in native profile startup: neither replaces the system PSReadLine nor edits your existing profile.

## Install from a release (v0.4 package format)

Download `Install.ps1`, `PSReadLine.zip`, and `SHA256SUMS.txt` from the same tagged release into one directory. The old v0.3 module-only ZIP is not compatible. Inspect the installer source before running it; the checksum checks the archive against the published checksum, not the authenticity of the installer or release.

```powershell
Unblock-File .\Install.ps1; & .\Install.ps1
```

Launch from Windows PowerShell 5.1 or PowerShell 7.3+:

```powershell
& "$env:LOCALAPPDATA\PowerShell-Syntax-Highlighting\Start.ps1"
```

To uninstall, exit the isolated shells and run:

```powershell
& "$env:LOCALAPPDATA\PowerShell-Syntax-Highlighting\Uninstall.ps1"
```

No administrator permissions, profile changes or system module replacements are needed. The install destination must not already exist. For now, uninstall before reinstalling; automatic updates and rollback are not implemented. Do not store personal files inside the installation directory. The uninstaller removes that directory after confirmation.

## Experimental V0.5 settings and parameter highlighting

The development build reads `%LOCALAPPDATA%\PowerShell-Syntax-Highlighting.config.json` at startup. Copy `config.example.json` to that path to customize colors, the 1–300 second inventory check interval, 1–3600 second full-discovery interval and parameter validation. Missing fields use defaults; invalid settings cause a warning and revert to defaults. ConsoleColor names are supported. Settings are outside the install directory and survive uninstallation. Restart the isolated shell after editing the file.

V0.5.2 discovers imported, unshadowed compiled cmdlets from the built-in PowerShell Core, Management, Utility, Security, Diagnostics and Host modules; it no longer uses a fixed cmdlet list. Simple aliases and alias chains inherit metadata only if the target is unambiguous and eligible. Dynamic-parameter cmdlets and aliases to them, functions, native flags, qualified commands and unsupported metadata are left neutral. No additional module imports are requested by metadata discovery. Exact parameter names and aliases take precedence over prefixes; duplicate spellings of the same parameter do not cause ambiguity. Unknown names use ErrorColor, potentially ambiguous prefixes use `ambiguousParameterColor` (Yellow by default). A unique formal match takes precedence over common parameters where appropriate. This is not a full binder: parameter sets, values, splatting and qualified names are not validated. See the V0.5.5 scope policy below for compound input. Metadata can be stale until the next refresh. No command execution or filesystem access is added to the renderer. The reported coverage includes eligible aliases, not just unique cmdlets. V0.5.2 is a development candidate, not a published release.

## V0.5.3 cache refresh

The prompt first checks a UTC deadline. Before the deadline it skips discovery. On a due check it inventories already-imported commands, alias targets and module identities in the active runspace; unchanged inventories do not rebuild either C# snapshot. Changes in imported command names, PATH, PATHEXT or PSModulePath trigger full discovery. Alias retargeting and other metadata-only changes rebuild parameter metadata without a full command scan. Static cmdlet parameter rows are memoized by command name, implementing type and module path, then pruned when no longer eligible. Aliases are resolved from the current inventory, not from stale cached alias targets.

`fullRefreshSeconds` (default 120) bounds how often a full scan is attempted to detect new or removed executables and available modules that do not change the environment strings. It is checked at the next due inventory check and only when a prompt is reached; it is not a wall-clock freshness guarantee. New commands can remain stale until that check. `Update-SemanticCommandCache` requests a new full scan and discards memoized metadata. `Get-SemanticCacheStatus` reports refresh counts, fast skips, unchanged checks, cache size, last timings, reason and errors. Errors are reported in cache diagnostics; see the failure policy below.

The V0.5.4.1 interactive launcher schedules external command discovery and inspection of available module exports in a separate same-edition PowerShell process. Imported command inventory and parameter metadata remain in the interactive runspace. The worker does not publish to PSReadLine. A CLR timer enforces a 30-second process deadline even while the prompt is idle. Phase diagnostics distinguish startup, native discovery, module discovery and serialization. A newer generation cancels the superseded process; at most one child per cache state is retained. The next prompt collects results and cleans up completed workers. Normal shell exit requests termination and bounded cleanup. Abrupt termination of the parent is not a guaranteed cleanup path. Discovery keys include filesystem location only for relative search roots. During initial discovery or changed environment, known imported names stay green and unresolved names use the default token color, rather than a false error verdict. Same-key transient failures preserve the previous catalog, with retry backoff. The separate real-system-module CI diagnostic must pass; isolated integration tests do not establish full-environment performance. Wildcard or otherwise incomplete module export metadata remains a known limitation. The synchronous helper is retained for comparison and regression tests. Imported inventory and metadata can still delay the prompt. See TESTING.md for acceptance. V0.5.4.2 passed 346 local automated checks, three real-environment probes and both CI runs (PR #8, main 4804a6c).

## V0.5.5.1 conservative AST scope policy

Parameter-name validation now walks the existing parser AST for same-context pipelines, multiple statements, assignment RHS, parentheses, array/subexpressions, conditions, loops, switch and try/catch. The renderer does not reparse, invoke commands, import modules, query providers or perform I/O. It uses token offsets, so identical parameter spellings on different commands can receive different colors.

This is deliberately not a PowerShell interpreter. Nested/deferred script blocks do not inherit interactive parameter metadata. An inert scriptblock value or function body does not suppress validation in the outer scope merely because it contains a declaration, a provider assignment or a method call. A function declaration itself is still a scope barrier. A directly supplied callback may execute now: explicit scope mutations and arbitrary member calls inside it still suppress uncertain verdicts. For usability, parameterless `(Get-Date).ToString()` (with eligible unshadowed Get-Date metadata) and parameterless `$_`/`$PSItem.ToString()` in direct callbacks are narrow syntactic exceptions, not purity guarantees.

Known command names retain CommandColor in uncertain/deferred contexts; misses remain neutral instead of falsely red. Parameters without semantic verdicts keep ordinary ParameterColor. Explicit scope mutations, dynamic calls, arbitrary functions/filters and unresolved/ambiguous alias chains in compound input otherwise retain the conservative buffer-wide guard. Qualified names, splatting and stop-parsing remain unsupported for parameter validation.

Common literal-path operations (`mkdir`, `rm`, `cp`, `mv`, `cd`, and aliases resolving to eligible standard management cmdlets) no longer blanket-disable validation when the current provider is FileSystem and search roots are absolute. The scope inventory identifies the actual compiled command and compares `mkdir` with the current engine's stock definition; redefinitions remain barriers. Provider context is refreshed before the prompt gate. Dynamic paths, provider/drive-qualified paths, abbreviated or unsupported switches, pipeline-fed paths, relative search roots and location-stack pops remain conservative. The renderer does not execute or inspect files. A catalog can still become stale when filesystem contents change.

These policies are heuristics, not sound dataflow or parameter-set/value validation. Autoload, arbitrary method implementations (including ToString), nested executable blocks, user code and other runtime side effects may change resolution. Snapshot refresh may lag changes. V0.5.5.1 needs Windows runtime validation before merge; no full scope correctness or real keystroke latency claim is made.

## Build and run

Build requirements: Windows, PowerShell 7.2+ (use a supported release), Git, .NET 8 SDK and InvokeBuild. The build downloads upstream PSReadLine v2.4.5 at a pinned commit and uses its original build system. One module layout targets Windows PowerShell 5.1 and PowerShell 7.3+ for interactive launch. Network access to GitHub and NuGet feeds is required.

Run in PowerShell 7 (`pwsh`) from this repository:

```powershell
Install-Module InvokeBuild -Scope CurrentUser
```

```powershell
.\Build.ps1
```

```powershell
& "$env:LOCALAPPDATA\PSReadLine-Semantic-V05\Start.ps1"
```

The launcher starts an isolated process of the calling PowerShell edition without the usual profile and uses a minimal green-arrow prompt. For PowerShell 7, run the launcher from `pwsh` or use `pwsh.exe -NoProfile -File "%LOCALAPPDATA%\PSReadLine-Semantic-V05\Start.ps1"` in Windows Terminal. To use it as a Windows Terminal profile, set its command line to:

```text
%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoLogo -NoProfile -File "%LOCALAPPDATA%\PSReadLine-Semantic-V05\Start.ps1"
```

To restore the standard shell, change the command line back to `powershell.exe -NoLogo`. No standard module files are replaced.

## Verify

Inside the isolated shell:

```powershell
[Microsoft.PowerShell.PSConsoleReadLine].Assembly.Location
```

```powershell
[Microsoft.PowerShell.PSConsoleReadLine]::IsSemanticCommandKnown('whoami')
```

```powershell
[Microsoft.PowerShell.PSConsoleReadLine]::IsSemanticCommandKnown('zznotacommand918273')
```

Expected: `True`, then `False`. Type a valid and invalid command without pressing Enter and verify their colors. Use Ctrl+C to clear the line. `Update-SemanticCommandCache` refreshes the snapshot and returns its size.

## Design and limitations

The launcher discovers command names using `Get-Command` outside the renderer and transfers them to a C# snapshot. The renderer only performs a lookup when the parser marks a simple name as a command token. It never executes the typed text to determine its color.

This is an experimental patch, not a complete PowerShell command resolver: quoted, path-qualified, module-qualified and dynamic command expressions are not semantically validated. Recently installed programs and newly defined functions can be missed until refresh. The snapshot can also include commands that are not runnable in the current context. Interactive launch requires PowerShell 7.3+ on Core; live highlighting was verified on 7.7.0. Linux and macOS are outside this migration scope. The isolated launcher does not load the user's profile. Upstream tests are not claimed to pass.

The original v0.2 implementation was built and manually verified on Windows PowerShell 5.1; the standalone package also built successfully on Windows with an existing NuGet cache. V0.3 passed 14 automated checks locally and in CI. V0.4 passed 19 semantic checks and six installer checks per edition locally and in Windows CI. Live highlighting was confirmed on PowerShell 7.7.0; remaining interactive acceptance checks are pending. See [TESTING.md](TESTING.md) for acceptance checks.

## Automated checks and security

The Windows CI workflow builds the patched module from the pinned upstream revision and checks command-cache behavior, parser-token classification and the actual renderer color method in separate non-interactive Windows PowerShell 5.1 and PowerShell 7 processes. It does not replace manual console rendering checks. See [TESTING.md](TESTING.md).

VirusTotal: the dynamic badge tracks the latest published release (including prereleases) and the exact PSReadLine.zip SHA-256. GitHub Actions refreshes the latest available report every six hours and on release publication. Unknown hashes must be submitted manually. Click the badge for the release, hash and report link. Detection counts are not a safety certification.

## Upstream and license

Independent experimental patch for [PowerShell/PSReadLine](https://github.com/PowerShell/PSReadLine), based on v2.4.5 (`98d5610f7210924b79f553d982e10a9bd64dd52f`). Not affiliated with Microsoft or the PSReadLine maintainers. BSD-2-Clause; see LICENSE. The upstream copyright and license are retained in the built module.

### V0.5.4.2 discovery transport

The child publishes a versioned UTF-8 binary catalog rather than a large JSON document, avoiding the Windows PowerShell 5.1 JSON size limit for catalog entries. For absolute search roots it starts in a stable temporary directory and does not depend on the caller's current folder. See TESTING.md for large-catalog and malformed-file acceptance.

### V0.5.5.2 prompt context

Provider and absolute-search-root assumptions are refreshed on every launcher prompt, even between discovery deadlines. The internal cache gate still prevents unnecessary scans. Alias/function metadata and catalog refresh remain periodic; this does not provide real-time tracking of arbitrary session mutations.

### V0.5.6.1 metadata coverage (development candidate)

The metadata snapshot now distinguishes complete and partial records. A complete record retains exact-name and prefix diagnostics. In a partial record, exact declared names are recorded, but a missing or ambiguous prefix cannot prove a binder error: it keeps the normal syntax parameter color. The renderer does not execute discovery, attribute constructors, or dynamic parameter code. Partial records do not allocate prefix tables. Existing two- and four-field metadata rows remain compatible; a `command|!partial` marker takes precedence regardless of row order.

Imported dynamic cmdlets and non-stock compiled cmdlets are inspected using reflection `CustomAttributeData` for declared parameters and literal aliases, without accessing their `Parameters` property. The existing complete path for trusted static built-ins is retained (restricted by module, assembly name and engine/GAC location). This location check is a heuristic, not a sandbox or trust boundary. The edition-specific common parameter spellings are taken from a complete imported `Get-Process` record; if unavailable, function coverage remains conservative. Functions/filters are inspected via their existing AST. Simple explicit `CmdletBinding()` functions with supported literal attributes and types can be complete; ordinary functions, dynamicparam blocks, unsupported attributes, unsupported binding options and header-style signatures stay partial. Literal Mandatory, Position, ParameterSetName, pipeline flags, HelpMessage, ValidateSet and ValidateNotNull/OrEmpty are supported. Literal SupportsShouldProcess uses trusted edition-specific WhatIf/Confirm rows when available. Short built-in attribute names are treated syntactically; this is not full type or binder resolution. Imported script-module functions use the same policy. No additional module imports are requested by metadata collection. Alias chains inherit the target's completeness, while duplicate/shadowed names remain excluded. Function inventory and memo keys use process-local weakly keyed AST identities, rather than copying function source. Memo entries are pruned on removal/redefinition. Updates remain periodic, not immediate for arbitrary mutations.

`Get-SemanticCacheStatus` reports `partialParameterCommandNames`, `completeParameterCommandNames`, `memoizedCmdlets`, and `memoizedFunctions`. `parameterCommandNames` includes partial records and aliases; `metadataRows` includes completeness markers. These counts do not represent fully validated unique commands. Known dynamic provider-specific parameters are not enumerated; neither `DynamicParam` nor `GetDynamicParameters()` is called to obtain them. Third-party compiled commands remain partial until their completeness can be established safely. Available-but-unimported module metadata and wildcard-export completeness remain unresolved. No changes to the worker or IPC in this candidate. Metadata refresh remains synchronous and needs full-environment performance measurements, particularly with large imported modules.


## V0.5.7: opt-in profile integration (development)

The original isolated `Start.ps1` mode remains the default. To run the same PowerShell edition with its normal profiles and your existing prompt, history and key handlers:

```powershell
& "$env:LOCALAPPDATA\PowerShell-Syntax-Highlighting\Start.ps1" -UseProfile
```

For a development build, use `& "$root\Start.ps1" -UseProfile`. Use `-UseProfile -PreserveColors` to keep the profile's Command/Error/Parameter colors; otherwise only these three colors are applied from the PSHL settings. The ambiguous-parameter color is a PSHL-specific setting. History, prediction settings, key bindings and the prompt are not replaced in profile mode.

Core uses a temporary default session configuration that imports the exact staged PSReadLine manifest before ConsoleHost executes the usual profiles. Desktop relies on normal startup discovery with the patched module directory first in a deduplicated process-local PSModulePath. If a different assembly is loaded, activation refuses instead of using Remove-Module or forcing a CLR replacement. Profiles that explicitly import a different PSReadLine can therefore be incompatible. The parent environment is restored when the child exits. No persistent environment or profile files are modified. The input-boundary hook runs once before ReadLine, after the original last-command status has been captured, and does not wrap `prompt`.

`Enable.ps1` is an explicit attach entry point, invoked with `&`, for a ConsoleHost session in which the patched assembly is already loaded or PSReadLine has not yet been loaded. Without `-ApplyColors` it preserves all existing semantic token colors. It is idempotent while active. `Disable-SemanticHighlighting` stops the discovery worker, clears snapshots, unregisters the owned exit event, and restores only applied colors that have not subsequently been changed by the user. It leaves the loaded patched module and owned helper functions available for reactivation; restart to return to the stock DLL. It does not roll back arbitrary profile side effects.

**Do not place Start.ps1 in $PROFILE** (it starts a new process and could recurse). A plain `pwsh`/`powershell` commonly loads PSReadLine before the profile, so appending Enable.ps1 to $PROFILE is not a universal installation mechanism. Configure a separate Windows Terminal entry to use the profile-aware launcher instead, e.g. `pwsh.exe -NoProfile -File "C:\path\to\Start.ps1" -UseProfile`. The outer launcher skips its own profiles; the child uses normal profile startup.

For a direct Core terminal entry without the outer launcher, you may create a dedicated configuration file yourself with `New-PSSessionConfigurationFile -SessionType Default -ModulesToImport ([string[]]@($manifest)) -Path $config` (using the absolute installed manifest and a new path). Launch `pwsh.exe -ConfigurationFile "C:\path\to\ProfileStartup.pssc" -NoExit -Command "& 'C:\path\to\Enable.ps1' -ApplyColors"`. The configuration is yours to manage and must reference the installed files; it is not created by the installer. This direct launch and profile-specific import behavior require Windows acceptance testing. The V0.5.7 package adds Enable.ps1 and ModulePath.ps1; use matching installer and archive versions.
