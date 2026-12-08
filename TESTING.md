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

Expected: 46 checks per edition (19 previous and 27 new). These cover the cache, actual parser tokens, module version and the actual GetTokenColor method, but not terminal pixels or the full upstream test suite.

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

In both isolated shells type these examples without executing them: `Get-Process -Name`, `Get-Process -Na`, `Get-Process -NoSuchParameter`, `Get-Process | Select-Object -NoSuchProperty`, `git -NoSuchParameter`. Unknown parameters of the supported cmdlets should be red, valid/prefix/native parameters should retain normal parameter color. Use Ctrl+C to clear the line. Check `[Microsoft.PowerShell.PSConsoleReadLine]::SemanticParameterCommandCount()` is nonzero. Use `Update-SemanticCommandCache` after redefining a command. Test an edited config file and restart, then restore the original config. Verify the installed helper script is present. The static metadata tests use a small allowlist and do not claim a full PowerShell binder or exhaustive rendering coverage.
