# PowerShell Syntax Highlighting

[![Build and tests](https://github.com/andr4ykaa/PowerShell-Syntax-Highlighting/actions/workflows/ci.yml/badge.svg)](https://github.com/andr4ykaa/PowerShell-Syntax-Highlighting/actions/workflows/ci.yml) [![VirusTotal](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2Fandr4ykaa%2FPowerShell-Syntax-Highlighting%2Fbadges%2Fvirustotal.json)](https://github.com/andr4ykaa/PowerShell-Syntax-Highlighting/blob/badges/virustotal.md) [![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE?logo=powershell&logoColor=white)](https://learn.microsoft.com/powershell/) [![License](https://img.shields.io/badge/License-BSD--2--Clause-blue)](LICENSE) [![Release](https://img.shields.io/github/v/release/andr4ykaa/PowerShell-Syntax-Highlighting?include_prereleases)](https://github.com/andr4ykaa/PowerShell-Syntax-Highlighting/releases)

**Latest release: v0.2.0-alpha. Development branch: v0.3 (experimental).**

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
- Refreshes the command snapshot between commands (at most once per 15 seconds); manual refresh is also available.
- Isolated build and launcher: does not replace the installed PSReadLine or edit your existing profile.

## Build and run

Requirements: Windows PowerShell 5.1, Git, .NET 8 SDK and InvokeBuild. The build downloads upstream PSReadLine v2.3.6 at a pinned commit and uses its original build system. Network access to GitHub and NuGet feeds is required.

Run in Windows PowerShell 5.1 from this repository:

```powershell
Install-Module InvokeBuild -Scope CurrentUser
```

```powershell
.\Build.ps1
```

```powershell
& "$env:LOCALAPPDATA\PSReadLine-Semantic-Public\Start.ps1"
```

The launcher starts an isolated Windows PowerShell process without the usual profile and uses a minimal green-arrow prompt. To use it as a Windows Terminal profile, set its command line to:

```text
%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoLogo -NoProfile -File "%LOCALAPPDATA%\PSReadLine-Semantic-Public\Start.ps1"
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

This is an experimental patch, not a complete PowerShell command resolver: quoted, path-qualified, module-qualified and dynamic command expressions are not semantically validated. Recently installed programs and newly defined functions can be missed until refresh. The snapshot can also include commands that are not runnable in the current context. PowerShell 7 is not supported by this build. The isolated launcher does not load the user's profile. Upstream tests are not claimed to pass.

The original v0.2 implementation was built and manually verified on Windows PowerShell 5.1; the standalone package also built successfully on Windows with an existing NuGet cache. Automated and full interactive acceptance results are still pending. See [TESTING.md](TESTING.md) for acceptance checks.

## Automated checks and security

The Windows CI workflow builds the patched module from the pinned upstream revision and checks command-cache behavior and parser-token classification in a separate non-interactive process. It does not replace manual console rendering checks. See [TESTING.md](TESTING.md).

VirusTotal: the dynamic badge tracks the latest published release (including prereleases) and the exact PSReadLine.zip SHA-256. GitHub Actions refreshes the latest available report every six hours and on release publication. Unknown hashes must be submitted manually. Click the badge for the release, hash and report link. Detection counts are not a safety certification.

## Upstream and license

Independent experimental patch for [PowerShell/PSReadLine](https://github.com/PowerShell/PSReadLine), based on v2.3.6 (`d2e770f93b7a53d8660a6402eb29d1ae1c35e767`). Not affiliated with Microsoft or the PSReadLine maintainers. BSD-2-Clause; see LICENSE. The upstream copyright and license are retained in the built module.
