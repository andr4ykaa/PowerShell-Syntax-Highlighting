# KILLCRITIC Baseline

## Repository state

- Baseline commit: `8fe0cfc60c71dba9ab6c3123df1b73486f6f2cd6`
- Branch: `feature/v0.5.7-profile-integration`
- HEAD: `8fe0cfc60c71dba9ab6c3123df1b73486f6f2cd6`
- Working tree at baseline: 14 modified/tracked files, 1 staged new test file, 1 untracked script
- Staged and unstaged feature changes are not attributed to the base commit above.

Existing untracked file `Update-VirusTotalReadme.ps1` was not modified.

## Local toolchain

- OS: Microsoft Windows 10.0.26300
- PowerShell: 7.7.0 Core
- .NET SDK: 8.0.428
- InvokeBuild: 5.14.23
- Git: 2.55.0.windows.3

Windows PowerShell 5.1 was not available in this process at baseline. Linux and macOS
are outside the supported runtime scope.

## Project composition

- 22 PowerShell source/test files ending in `.ps1`, `.psm1`, or `.psd1`
- 11 test scripts
- 1 C# source file: `src/SemanticSnapshotV2.cs`
- 1 Python helper: `scripts/virustotal_badge.py`
- 2 GitHub Actions workflows
- 2 tracked/packaged ZIP artifacts plus 3 files under `artifacts/v0.4.0`

The project patches a pinned upstream PSReadLine v2.4.5 commit and stages a module
for isolated or profile-aware ConsoleHost startup.

## Build dependencies

- PowerShell 7.2+ for the build host
- Git
- .NET 8 SDK
- InvokeBuild
- Network access to GitHub and NuGet feeds
- Windows for the build and runtime suites

InvokeBuild is currently installed outside the repository and is not locked by a
repository manifest or `global.json`.

## Tracked artifacts

The repository contains:

- `artifacts/PSReadLine.zip`
- `artifacts/SHA256SUMS.txt`
- `artifacts/v0.4.0/Install.ps1`
- `artifacts/v0.4.0/PSReadLine.zip`
- `artifacts/v0.4.0/SHA256SUMS.txt`

These are distribution artifacts, not source-build outputs, and their provenance
must be checked before any release claim.

## CI workflows

`ci.yml` is Windows-only and covers build, semantic, AST, metadata, profile,
discovery, protocol, installer, and system-module diagnostics on Windows Server
2022.

`virustotal.yml` uses `ubuntu-latest` because it performs GitHub API, VirusTotal
API, SHA-256, JSON, and Git operations only. The Python helper is cross-platform
and does not exercise the Windows PSReadLine build. Ubuntu is appropriate for this
workflow; no Windows dependency is present in that job.

The badge workflow publishes to the `badges` branch and has `contents: write`
permission. The VirusTotal secret is only read by the Python process.

## Test inventory

The repository contains the following test scripts:

- `Test-Semantic.ps1`
- `Test-AstScope.ps1`
- `Test-MetadataCoverage.ps1`
- `Test-ProfileIntegration.ps1`
- `Test-Discovery.ps1`
- `Test-AsyncDiscovery.ps1`
- `Test-DiscoveryProtocol.ps1`
- `Test-Installer.ps1`
- 3 measurement scripts

Documentation reports 872 local assertions plus profile/installer additions and
separate environment probes, but static filenames and output strings must not be
treated as runtime evidence.

## Baseline findings status

- All 22 discovered PowerShell source/test files parsed with zero parser errors.
- A local build and runtime test baseline is pending.
- Windows PowerShell 5.1 runtime evidence is unavailable locally.
- The profile, worker, AST, metadata, and installer implementations contain
  significant lifecycle and performance claims that still require reproducible
  runtime evidence.

## Baseline commands

```powershell
git --no-pager status --short
git --no-pager branch --show-current
git --no-pager rev-parse HEAD
$PSVersionTable
dotnet --version
Get-Module -ListAvailable InvokeBuild
git --version
```

## Baseline runtime results

Two clean builds were executed successfully in independent TEMP directories:

- Baseline build: `pshl-killcritic-648bc555d59342a996575b9b6c234d27`
- Post-lifecycle-fix build: `pshl-killcritic-fix-8da73e2aa8ba44cfac38eeaa7d21da41`

Both builds used the pinned upstream commit `98d5610f7210924b79f553d982e10a9bd64dd52f`.

Before the lifecycle fix:

- Core 7.7.0: 98 semantic + 121 AST + 102 metadata + 38 profile + 6 discovery
  + 49 async + 12 protocol checks passed.
- Desktop 5.1.26100.10068: the same suite set passed except profile was 38/38
  before the two lifecycle assertions.
- Core and Desktop installer suites passed 10/10.

After the lifecycle fix:

- Core profile suite: 40/40.
- Desktop profile suite: 40/40.
- Core post-fix suite: 98 + 121 + 102 + 40 + 6 + 49 + 12 = 428 checks.
- Desktop post-fix suite: 98 + 121 + 102 + 40 + 6 + 49 + 12 = 428 checks.
- Core and Desktop post-fix installer suites passed 10/10.

The documented 910-check target is not currently met as a direct assertion inventory:
the seven core suites and two editions contain 434 suite assertions per edition
with launcher/fault-injection profile probes. The currently realized total is:

`434 × 2 + 10 × 2 = 888`.

## V0.5.7.5 test-count reconciliation

The original 872 target was:

- 426 assertions per edition across the seven core suites
- 10 installer assertions per edition
- `426 × 2 + 10 × 2 = 872`

The +2 profile assertions requested for V0.5.7.5 would change the profile suite
from 38 to 40 and produce `876` total:

- `428 × 2 + 20 = 876`

The repository does not contain a 910 assertion test corpus or a `-RunLauncherProbe`
mechanism in the original code. The correct inventory after implementing the
fault-injection and launcher probes is currently:

| Suite | Core | Desktop | Actual exit |
|---|---:|---:|---|
| `Test-Semantic.ps1` | 98 | 98 | 0 |
| `Test-AstScope.ps1` | 121 | 121 | 0 |
| `Test-MetadataCoverage.ps1` | 102 | 102 | 0 |
| `Test-ProfileIntegration.ps1` | 46 | 46 | 0 |
| `Test-Discovery.ps1` | 6 | 6 | 0 |
| `Test-AsyncDiscovery.ps1` | 49 | 49 | 0 |
| `Test-DiscoveryProtocol.ps1` | 12 | 12 | 0 |
| `Test-Installer.ps1` | 10 | 10 | 0 |

Core suite total: 434. Desktop suite total: 434. Installer: 20 combined.
Measured combined total: 888.

The 910 target implied 38 separate E2E assertions in addition to 872. The 914
target implied those 38 E2E assertions plus the 4 total profile assertions above.
Neither a 38-assertion E2E corpus nor 910/914 executable assertions exist. The
implemented launcher mode contributes only 2 assertions per edition.
